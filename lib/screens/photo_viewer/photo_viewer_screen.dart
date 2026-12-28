import 'dart:async';
import 'package:flutter/foundation.dart' show listEquals;
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:auto_route/annotations.dart';
import 'package:flutter_blurhash/flutter_blurhash.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/photo_queue_source.dart';
import 'package:jms/models/items/photos_model.dart';
import 'package:jms/providers/low_resource_provider.dart';
import 'package:jms/providers/settings/photo_view_settings_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/window_title_provider.dart';
import 'package:jms/screens/photo_viewer/media_viewer/media_gesture_viewer.dart';
import 'package:jms/screens/photo_viewer/photo_viewer_controls.dart';
import 'package:jms/screens/photo_viewer/photo_viewer_info_panel.dart';
import 'package:jms/screens/photo_viewer/photo_viewer_page.dart';
import 'package:jms/screens/photo_viewer/simple_video_player.dart';
import 'package:jms/screens/shared/default_title_bar.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/themes_data.dart';
import 'package:jms/widgets/navigation_scaffold/components/jms_app_bar.dart';
import 'package:jms/widgets/shared/animated_icon.dart';
import 'package:jms/widgets/shared/hover_widget.dart';

@RoutePage()
class PhotoViewerScreen extends ConsumerStatefulWidget {
  final List<PhotoModel>? items;
  final String? selected;
  final PhotoQueueSource? photoQueueSource;
  const PhotoViewerScreen({this.items, @QueryParam("selectedId") this.selected, this.photoQueueSource, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _PhotoViewerScreenState();
}

class _PhotoViewerScreenState extends ConsumerState<PhotoViewerScreen> with WidgetsBindingObserver {
  final photos = <PhotoModel>[];
  final _indices = <String, int>{};
  final _saving = <String>{};
  final _removed = <String>{};
  final viewer = MediaViewerController();
  int currentPage = 0;
  int _album = 0;
  bool toolbarHover = false;
  int _totalPhotoCount = 0;
  int _nextFetchStartIndex = 0;
  bool _isFetchingMore = false;
  bool _isFetchDepleted = false;
  bool _failed = false;

  static const int _fetchThreshold = 5;

  WindowTitleNotifier? _windowTitleNotifier;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) async {
    switch (state) {
      case AppLifecycleState.resumed:
        SystemChrome.setSystemUIOverlayStyle(
          const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarDividerColor: Colors.transparent,
          ),
        );
      default:
        break;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _openAlbum();
    ref.listenManual(userProvider.select((user) => (user?.id, user?.credentials)), (_, _) {
      _windowTitleNotifier?.removeTitle(this);
      setState(() => _openAlbum(clear: true));
    });
  }

  @override
  void didUpdateWidget(PhotoViewerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photoQueueSource != widget.photoQueueSource || !listEquals(oldWidget.items, widget.items)) {
      _openAlbum();
    } else if (oldWidget.selected != widget.selected && widget.selected != null) {
      viewer.show(widget.selected!);
    }
  }

  void _openAlbum({bool clear = false}) {
    final album = ++_album;
    photos.clear();
    _indices.clear();
    _saving.clear();
    _removed.clear();
    _failed = false;
    _isFetchingMore = false;
    _isFetchDepleted = clear;
    if (clear) return;
    _append(widget.items ?? const []);
    _totalPhotoCount = photos.length;
    _nextFetchStartIndex = widget.photoQueueSource?.initialOffset(widget.items?.length ?? 0) ?? 0;
    currentPage = _indices[widget.selected] ?? 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || album != _album) return;
      _windowTitleNotifier = ref.read(windowTitleProvider.notifier);
      unawaited(_fetchMorePhotos());
    });
  }

  void _append(List<PhotoModel> items) {
    for (final item in items) {
      if (_indices.containsKey(item.id) || _removed.contains(item.id)) continue;
      _indices[item.id] = photos.length;
      photos.add(item);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _windowTitleNotifier?.removeTitle(this);
    super.dispose();
  }

  Future<void> removePhoto(ItemBaseModel photo) async {
    if (!mounted) return;
    final index = _indices[photo.id];
    if (index == null) return;
    if (photos.length == 1) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        photos.removeAt(index);
        _removed.add(photo.id);
        _indices.remove(photo.id);
        for (var i = index; i < photos.length; i++) {
          _indices[photos[i].id] = i;
        }
        _totalPhotoCount--;
        if (index < currentPage || currentPage == photos.length) currentPage--;
      });
    }
  }

  void _onPhotoChanged(PhotoModel photo) {
    final index = _indices[photo.id];
    if (index == null) return;
    if (currentPage != index) setState(() => currentPage = index);
    cacheNeighbors(index, 3);
    if (photos.length - index <= _fetchThreshold) {
      unawaited(_fetchMorePhotos());
    }
    _windowTitleNotifier?.updateTitle(this, "${context.localized.mediaTypePhoto(1)} - ${photo.title}");
  }

  @override
  Widget build(BuildContext context) {
    final usesPointer = AdaptiveLayout.inputDeviceOf(context) != InputDevice.touch;
    final theaterMode = ref.watch(photoViewSettingsProvider.select((value) => value.theaterMode));
    final currentPhoto = photos.elementAtOrNull(currentPage);
    final imageHash = currentPhoto?.images?.primary?.hash;
    return Theme(
      data: ThemesData.of(context).dark,
      child: PopScope(
        onPopInvokedWithResult: (didPop, result) => SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge),
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: photos.isEmpty
              ? JmsAppBar(automaticallyImplyLeading: true, isDesktop: AdaptiveLayout.of(context).isDesktop)
              : null,
          body: photos.isEmpty
              ? Center(
                  child: _isFetchingMore
                      ? const CircularProgressIndicator()
                      : _failed
                      ? FilledButton.icon(
                          onPressed: _fetchMorePhotos,
                          icon: const Icon(Icons.refresh),
                          label: Text(context.localized.retry),
                        )
                      : Text(context.localized.noItemsToShow),
                )
              : Stack(
                  children: [
                    AnimatedSwitcher(
                      duration: InterfaceMotion.of(context),
                      child: theaterMode && imageHash != null
                          ? Opacity(
                              key: Key(currentPhoto!.id),
                              opacity: 0.7,
                              child: SizedBox.expand(
                                child: Image(fit: BoxFit.cover, image: BlurHashImage(imageHash)),
                              ),
                            )
                          : const SizedBox.expand(),
                    ),
                    MediaGestureViewer<PhotoModel>(
                      key: ValueKey(_album),
                      items: photos,
                      itemKey: (photo) => photo.id,
                      initialItem: photos[currentPage],
                      controller: viewer,
                      usesPointer: usesPointer,
                      sideInfo: AdaptiveLayout.viewSizeOf(context) != ViewSize.phone,
                      background: Colors.transparent,
                      onItemChanged: _onPhotoChanged,
                      pageBuilder: _page,
                      overlayBuilder: _overlay,
                      infoBuilder: _info,
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _page(BuildContext context, PhotoModel photo, MediaPage page) {
    return GestureDetector(
      onLongPress: () {
        if (photo.userData.isFavourite == true) {
          HapticFeedback.lightImpact();
        } else {
          markAsFavourite(photo, value: true);
          HapticFeedback.heavyImpact();
        }
      },
      child: switch (photo.internalType) {
        FladderItemType.video =>
          page.active
              ? SimpleVideoPlayer(onTapped: page.onTap, showOverlay: page.overlayVisible, video: photo)
              : Image(fit: BoxFit.contain, image: photoImageProvider(photo.thumbnail?.primary?.path)),
        _ => PhotoViewerPage(photo: photo, page: page),
      },
    );
  }

  Widget _info(BuildContext context, PhotoModel photo, MediaInfoPlacement placement) {
    final album = _album;
    final panel = PhotoViewerInfoPanel(
      photo: photo,
      asSheet: placement == MediaInfoPlacement.sheet,
      onClose: viewer.toggleInfo,
      onRemove: (item) {
        if (album == _album) removePhoto(item);
      },
    );
    if (placement == MediaInfoPlacement.sheet) return panel;
    return SafeArea(
      left: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(0, AdaptiveLayout.of(context).isDesktop ? 45 : 12, 12, 12),
        child: panel,
      ),
    );
  }

  Widget _overlay(BuildContext context, PhotoModel currentPhoto, MediaOverlay overlay) {
    return Stack(
      children: [
        IgnorePointer(
          ignoring: !overlay.visible,
          child: AnimatedOpacity(
            duration: InterfaceMotion.of(context),
            opacity: overlay.visible ? 1 : 0,
            child: ExcludeFocus(
              excluding: !overlay.visible,
              child: TickerMode(
                enabled: overlay.visible,
                child: PhotoViewerControls(
                  padding: MediaQuery.viewPaddingOf(context),
                  currentIndex: overlay.index,
                  itemCount: overlay.count,
                  loadingMoreItems: _isFetchingMore,
                  totalPhotoCount: _totalPhotoCount,
                  onNext: viewer.next,
                  onPrevious: viewer.previous,
                  onAdvance: viewer.advance,
                  photo: currentPhoto,
                  toggleOverlay: (value) => viewer.showOverlay(visible: value ?? !overlay.visible),
                  openOptions: viewer.toggleInfo,
                  onFavourite: markAsFavourite,
                ),
              ),
            ),
          ),
        ),
        if (_failed && overlay.visible)
          PositionedDirectional(
            end: 12,
            top: MediaQuery.viewPaddingOf(context).top + 100,
            child: IconButton.filledTonal(
              onPressed: _fetchMorePhotos,
              tooltip: context.localized.retry,
              icon: const Icon(Icons.refresh),
            ),
          ),
        if (AdaptiveLayout.of(context).isDesktop && !overlay.infoOpen) ...{
          Align(
            alignment: Alignment.centerRight,
            child: HoverWidget(
              child: (visible) => AnimatedOpacity(
                duration: InterfaceMotion.of(context),
                opacity: visible ? 1 : 0,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Container(
                    alignment: Alignment.centerRight,
                    width: 50,
                    height: MediaQuery.sizeOf(context).height * 0.5,
                    child: IconButton.filledTonal(
                      style: IconButton.styleFrom(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: viewer.next,
                      icon: const Icon(IconsaxPlusBold.arrow_right_1),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: HoverWidget(
              child: (visible) => AnimatedOpacity(
                duration: InterfaceMotion.of(context),
                opacity: visible ? 1 : 0,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Container(
                    alignment: Alignment.centerLeft,
                    width: 50,
                    height: MediaQuery.sizeOf(context).height * 0.5,
                    child: IconButton.filledTonal(
                      style: IconButton.styleFrom(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: viewer.previous,
                      icon: const Icon(IconsaxPlusBold.arrow_left),
                    ),
                  ),
                ),
              ),
            ),
          ),
        },
        if (AdaptiveLayout.of(context).isDesktop)
          AnimatedOpacity(
            duration: InterfaceMotion.of(context),
            opacity: overlay.visible || toolbarHover ? 1 : 0,
            child: Align(
              alignment: Alignment.topCenter,
              widthFactor: 1,
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black.withValues(alpha: 0.5), Colors.black.withValues(alpha: 0)],
                  ),
                ),
                height: 45,
                child: MouseRegion(
                  onEnter: (event) => setState(() => toolbarHover = true),
                  onExit: (event) => setState(() => toolbarHover = false),
                  child: const Column(children: [DefaultTitleBar(brightness: Brightness.dark)]),
                ),
              ),
            ),
          ),
        IgnorePointer(
          child: Align(
            child: AnimatedOpacity(
              duration: InterfaceMotion.of(context),
              opacity: overlay.visible || overlay.infoOpen ? 0 : 1,
              child: AnimatedVisibilityIcon(
                key: Key(currentPhoto.id),
                isFilled: currentPhoto.userData.isFavourite,
                filledIcon: IconsaxPlusBold.heart,
                outlinedIcon: IconsaxPlusLinear.heart,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> markAsFavourite(PhotoModel photo, {bool? value}) async {
    final id = photo.id;
    final desired = value ?? !photo.userData.isFavourite;
    final album = _album;
    if (!_saving.add(id)) return;
    try {
      final response = await ref.read(userProvider.notifier).setAsFavorite(desired, id);
      if (!mounted || album != _album || response?.isSuccessful != true) return;
      final index = _indices[id];
      if (index == null) return;
      final current = photos[index];
      setState(() => photos[index] = current.copyWith(userData: current.userData.copyWith(isFavourite: desired)));
    } catch (_) {
      // Keep the last confirmed status on a dropped connection.
    } finally {
      if (album == _album) _saving.remove(id);
    }
  }

  Future<void> _fetchMorePhotos() async {
    final source = widget.photoQueueSource;
    if (_isFetchingMore || _isFetchDepleted || source == null) return;
    final album = _album;
    bool current() => mounted && album == _album;
    setState(() {
      _isFetchingMore = true;
      _failed = false;
    });
    try {
      final before = photos.length;
      int? scanLimit;
      while (true) {
        final result = await source.fetchPhotos(<T>(provider) {
          if (!current()) throw StateError('Album closed');
          return ref.read(provider);
        }, startIndex: _nextFetchStartIndex);
        if (!current()) return;
        _append(result.items);
        _nextFetchStartIndex += result.items.length;
        _isFetchDepleted = result.items.isEmpty || _nextFetchStartIndex >= result.totalCount;
        final remaining = result.totalCount - _nextFetchStartIndex;
        _totalPhotoCount = _isFetchDepleted
            ? photos.length
            : result.totalCount.clamp(photos.length, photos.length + remaining);
        // A page may contain only images already in the grid. At the end
        // there would be no page change left to trigger another request.
        if (_isFetchDepleted || photos.length != before || photos.length - currentPage > _fetchThreshold) break;
        scanLimit ??= result.totalCount;
        if (_nextFetchStartIndex >= scanLimit) throw StateError('Album did not advance');
      }
    } catch (_) {
      if (current()) _failed = true;
    } finally {
      if (current()) setState(() => _isFetchingMore = false);
    }
  }

  void cacheNeighbors(int index, int range) {
    final fullRange = AdaptiveLayout.of(context).isDesktop && !ref.read(lowResourceModeProvider) ? 2 : 0;
    final paths = <String?>{};
    for (var i = math.max(0, index - range); i <= math.min(photos.length - 1, index + range); i++) {
      paths.add(photos[i].thumbnail?.primary?.path);
      if ((i - index).abs() <= fullRange) paths.add(photos[i].images?.primary?.path);
    }
    for (final path in paths.nonNulls) {
      if (path.isNotEmpty) unawaited(precacheImage(photoImageProvider(path), context));
    }
  }
}
