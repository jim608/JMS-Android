import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/providers/syncplay_media_provider.dart';
import 'package:jms/providers/syncplay_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/services/syncplay/syncplay_models.dart';

bool _zh(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'zh';

Future<String?> showSyncPlayMediaPicker(BuildContext context) =>
    showDialog<String>(context: context, builder: (_) => const _MediaPicker());

class SyncPlayHostControls extends ConsumerStatefulWidget {
  const SyncPlayHostControls({super.key});
  @override
  ConsumerState<SyncPlayHostControls> createState() =>
      _SyncPlayHostControlsState();
}

class _SyncPlayHostControlsState extends ConsumerState<SyncPlayHostControls> {
  bool _choosing = false;
  bool _notConfirmed = false;

  Future<void> _change(SyncPlayQueue queue, [String? next]) async {
    if (_choosing) return;
    setState(() {
      _choosing = true;
      _notConfirmed = false;
    });
    try {
      final id = next ?? await showSyncPlayMediaPicker(context);
      if (!mounted || id == null || id == queue.current?.mediaId) return;
      final applied = await ref
          .read(syncPlayProvider.notifier)
          .replaceRoomItem(id, expectedQueue: queue);
      if (mounted && !applied) setState(() => _notConfirmed = true);
    } finally {
      if (mounted) setState(() => _choosing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(syncPlayProvider);
    final notifier = ref.read(syncPlayProvider.notifier);
    final queue = state.room.queue;
    final current = queue?.current;
    if (!notifier.isRoomHost || queue == null || current == null) {
      return const SizedBox.shrink();
    }
    final zh = _zh(context);
    final enabled = !_choosing && notifier.canChangeRoomItem;
    final item = ref.watch(playBackModel.select((model) => model?.item));
    final episode =
        item is EpisodeModel &&
            item.id == current.mediaId &&
            item.parentId?.isNotEmpty == true
        ? (seriesId: item.parentId!, episodeId: current.mediaId)
        : null;
    final next = episode == null
        ? null
        : ref.watch(syncPlayNextEpisodeProvider(episode));
    final candidate = next?.asData?.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 24),
        Text(
          zh ? '房主選片' : 'Host controls',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            FilledButton.tonalIcon(
              key: const Key('syncplay-change-media'),
              onPressed: enabled ? () => _change(queue) : null,
              icon: const Icon(Icons.video_library_outlined),
              label: Text(zh ? '換片' : 'Change video'),
            ),
            if (candidate != null)
              OutlinedButton.icon(
                key: const Key('syncplay-next-episode'),
                onPressed: enabled ? () => _change(queue, candidate.id) : null,
                icon: const Icon(Icons.skip_next_rounded),
                label: Text(zh ? '下一集' : 'Next episode'),
              ),
            if (next?.hasError == true && episode != null)
              TextButton.icon(
                onPressed: () =>
                    ref.invalidate(syncPlayNextEpisodeProvider(episode)),
                icon: const Icon(Icons.refresh),
                label: Text(zh ? '重新取得下一集' : 'Retry next episode'),
              ),
          ],
        ),
        if (candidate != null)
          Text(
            [
              candidate.detail,
              candidate.title,
            ].where((s) => s.isNotEmpty).join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (_notConfirmed)
          Text(
            zh
                ? '未確認換片，請查看房間播放狀態。'
                : 'Video change unconfirmed. Check room playback.',
          ),
      ],
    );
  }
}

class _MediaPicker extends ConsumerStatefulWidget {
  const _MediaPicker();
  @override
  ConsumerState<_MediaPicker> createState() => _MediaPickerState();
}

class _MediaPickerState extends ConsumerState<_MediaPicker> {
  Timer? _debounce;
  final _query = TextEditingController();
  String _term = '';
  SyncPlayMedia? _series;
  int _offset = 0;
  int _searchOffset = 0;
  bool _revoked = false;

  void _search(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      setState(() {
        _term = value.trim();
        _offset = 0;
      });
    });
  }

  void _back() {
    if (_series == null) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _series = null;
        _offset = _searchOffset;
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final zh = _zh(context);
    ref.listen(userProvider, (a, b) {
      if (_revoked || (a?.id == b?.id && a?.credentials == b?.credentials)) {
        return;
      }
      _revoked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          Navigator.pop(context);
        }
      });
      setState(() {});
    });
    if (_revoked) return const SizedBox.shrink();
    final series = _series;
    final search = (query: _term, seriesId: series?.id, offset: _offset);
    final provider = syncPlaySearchProvider(search);
    final results = ref.watch(provider);
    final compact =
        MediaQuery.sizeOf(context).height -
            MediaQuery.viewInsetsOf(context).bottom <
        360;
    return PopScope(
      canPop: series == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _series != null) _back();
      },
      child: Dialog(
        insetPadding: EdgeInsets.symmetric(
          horizontal: 16,
          vertical: compact ? 4 : 24,
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 510,
          height: 550,
          child: Column(
            children: [
              Row(
                children: [
                  IconButton(
                    onPressed: _back,
                    tooltip: series == null
                        ? MaterialLocalizations.of(context).closeButtonTooltip
                        : MaterialLocalizations.of(context).backButtonTooltip,
                    icon: Icon(series == null ? Icons.close : Icons.arrow_back),
                  ),
                  Expanded(
                    child: series != null
                        ? Text(
                            series.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium,
                          )
                        : TextField(
                            controller: _query,
                            onChanged: _search,
                            onSubmitted: (_) =>
                                FocusScope.of(context).unfocus(),
                            textInputAction: TextInputAction.search,
                            decoration: InputDecoration(
                              border: InputBorder.none,
                              isDense: true,
                              hintText: zh
                                  ? '搜尋電影、影集或單集'
                                  : 'Search movies, shows or episodes',
                            ),
                          ),
                  ),
                  const SizedBox(width: 12),
                ],
              ),
              const Divider(height: 1),
              Expanded(
                child: results.when(
                  skipLoadingOnReload: false,
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (_, _) => Center(
                    child: TextButton.icon(
                      onPressed: () => ref.invalidate(provider),
                      icon: const Icon(Icons.refresh),
                      label: Text(zh ? '讀取失敗，重試' : 'Could not load. Retry'),
                    ),
                  ),
                  data: (page) => ListView(
                    key: ValueKey(search),
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    children: [
                      if (page.items.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(18),
                          child: Text(
                            zh ? '找不到可播放的影片' : 'No playable videos found',
                          ),
                        ),
                      if (_offset > 0)
                        TextButton(
                          onPressed: () => setState(
                            () => _offset -= SyncPlayCatalog.pageSize,
                          ),
                          child: Text(zh ? '上一頁' : 'Previous page'),
                        ),
                      for (final media in page.items)
                        ListTile(
                          key: ValueKey(media.id),
                          leading: Icon(switch (media.kind) {
                            SyncPlayMediaKind.movie => Icons.movie_outlined,
                            SyncPlayMediaKind.episode =>
                              Icons.play_circle_outline,
                            SyncPlayMediaKind.series =>
                              Icons.video_library_outlined,
                          }),
                          title: Text(
                            media.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: media.detail.isEmpty
                              ? null
                              : Text(
                                  media.detail,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                          trailing: media.kind == SyncPlayMediaKind.series
                              ? const Icon(Icons.chevron_right)
                              : null,
                          onTap: () {
                            if (_revoked) return;
                            _debounce?.cancel();
                            if (media.kind != SyncPlayMediaKind.series) {
                              Navigator.pop(context, media.id);
                              return;
                            }
                            setState(() {
                              _series = media;
                              _searchOffset = _offset;
                              _offset = 0;
                            });
                          },
                        ),
                      if (page.hasMore)
                        TextButton(
                          onPressed: () => setState(
                            () => _offset += SyncPlayCatalog.pageSize,
                          ),
                          child: Text(zh ? '下一頁' : 'Next page'),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
