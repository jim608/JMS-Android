import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/playback/playback_queue_source.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/screens/shared/media/track_list.dart';
import 'package:jms/util/item_base_model/play_item_helpers.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/shared/selectable_icon_button.dart';

Future<void> showTracksDetailsScreen({
  required BuildContext context,
  required ItemBaseModel item,
  required WidgetRef ref,
  required PlaybackQueueSource queueSource,
}) async {
  await showDialog(
    context: context,
    builder: (context) => TracksDetailsScreen(item: item, queueSource: queueSource),
  );
}

class TracksDetailsScreen extends ConsumerStatefulWidget {
  final ItemBaseModel item;
  final PlaybackQueueSource queueSource;
  const TracksDetailsScreen({super.key, required this.item, required this.queueSource});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _TracksDetailsScreenState();
}

class _TracksDetailsScreenState extends ConsumerState<TracksDetailsScreen> {
  List<AudioModel> tracks = [];
  bool isLoading = true;
  bool failed = false;
  bool startingPlayback = false;

  @override
  void initState() {
    super.initState();
    _loadTracks();
  }

  Future<void> _loadTracks() async {
    if (failed) {
      setState(() {
        isLoading = true;
        failed = false;
      });
    }
    try {
      final fetchedTracks = await widget.queueSource.fetchQueue(ref.read);
      if (!mounted) return;
      setState(() {
        tracks = fetchedTracks.whereType<AudioModel>().toList();
        isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        failed = true;
        isLoading = false;
      });
    }
  }

  Future<void> _play([AudioModel? track]) async {
    if (startingPlayback || tracks.isEmpty) return;
    startingPlayback = true;
    try {
      // A second instant mix request can return a completely different queue.
      await tracks.play(context, ref, startTrack: track, queueSource: widget.queueSource);
      if (mounted && ModalRoute.isCurrentOf(context) == true) Navigator.of(context).pop();
    } finally {
      startingPlayback = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(userProvider.select((user) => (user?.id, user?.credentials)), (_, _) {
      final route = ModalRoute.of(context);
      if (route is DialogRoute && route.isActive) route.navigator?.removeRoute(route);
    });
    final label = switch (widget.queueSource) {
      ArtistInstantMixQueueSource _ ||
      AlbumInstantMixQueueSource _ ||
      AudioInstantMixQueueSource _ => context.localized.instantMixBy(widget.item.name),
      ArtistFavoriteQueueSource _ => context.localized.favoritesOf(widget.item.name),
      _ => context.localized.latestTracksBy(widget.item.name),
    };
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 600 || size.height < 480 || MediaQuery.textScalerOf(context).scale(16) > 22;
    final theme = Theme.of(context).textTheme;
    return Dialog(
      insetPadding: compact ? const EdgeInsets.all(16) : null,
      backgroundColor: Theme.of(context).colorScheme.surface,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          spacing: compact ? 12 : 16,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(child: Text(label, style: compact ? theme.titleMedium : theme.headlineLarge)),
                Semantics(
                  label: context.localized.play(label),
                  child: SelectableIconButton(onPressed: tracks.isEmpty ? null : _play, icon: IconsaxPlusBold.play),
                ),
              ],
            ),
            if (isLoading)
              const Center(child: CircularProgressIndicator())
            else if (failed) ...[
              Text(context.localized.somethingWentWrong),
              TextButton(onPressed: _loadTracks, child: Text(context.localized.retry)),
            ] else if (tracks.isEmpty)
              Center(child: Text(context.localized.queueIsEmpty))
            else
              TrackList(tracks: tracks, showHeader: false, onTrackTap: _play, onTrackPlayTap: _play),
          ],
        ),
      ),
    );
  }
}
