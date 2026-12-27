import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/items/chapters_model.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/providers/segment_skip_provider.dart';
import 'package:jms/providers/syncplay_provider.dart';
import 'package:jms/screens/video_player/components/video_player_chapters.dart';
import 'package:jms/util/localization_helper.dart';

final chapterTimelineProvider = Provider.autoDispose.family<ChapterTimeline, Duration>(
  (ref, duration) => ChapterTimeline(
    ref.watch(playBackModel.select((model) => model?.chapters)) ?? const [],
    duration: duration,
  ),
);

/// Chapter navigation stays separate from the previous/next episode transport.
class ChapterNavigationControls extends ConsumerWidget {
  const ChapterNavigationControls({this.controllerMode = false, this.menuBuilder, this.showArrows = true, super.key});

  final Widget Function(VoidCallback? open)? menuBuilder;
  final bool showArrows;

  final bool controllerMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final duration = ref.watch(mediaPlaybackProvider.select((value) => value.duration));
    final timeline = ref.watch(chapterTimelineProvider(duration));
    final navigation = ref.watch(mediaPlaybackProvider.select((value) => timeline.at(value.position)));
    final sync = ref.watch(syncPlayProvider);
    final player = ref.watch(videoPlayerProvider);
    final canSeek = segmentSkipCanSeek(
      sync.room,
      wrapperActive: player.syncPlayActive,
      busy: sync.busy || sync.preparingPlayback || sync.recoveryActive || sync.leavePending,
    );
    if (menuBuilder != null) {
      final open = canSeek && navigation.chapters.isNotEmpty
          ? () => showPlayerChapterDialogue(
              context,
              chapters: navigation.chapters,
              currentPosition: ref.read(mediaPlaybackProvider).position,
              onChapterTapped: (chapter) => player.seek(chapter.startPosition),
            )
          : null;
      if (!showArrows || navigation.chapters.isEmpty) return menuBuilder!(open);
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: const ValueKey('previous-chapter'),
            onPressed: canSeek && navigation.previous != null
                ? ref.read(videoPlayerSettingsProvider.notifier).prevChapter
                : null,
            icon: const Icon(Icons.first_page_rounded),
            tooltip: context.localized.prevChapter,
          ),
          menuBuilder!(open),
          IconButton(
            key: const ValueKey('next-chapter'),
            onPressed: canSeek && navigation.next != null
                ? ref.read(videoPlayerSettingsProvider.notifier).nextChapter
                : null,
            icon: const Icon(Icons.last_page_rounded),
            tooltip: context.localized.nextChapter,
          ),
        ],
      );
    }
    return ChapterNavigationButtons(
      navigation: navigation,
      controllerMode: controllerMode,
      enabled: canSeek,
      onPrevious: ref.read(videoPlayerSettingsProvider.notifier).prevChapter,
      onNext: ref.read(videoPlayerSettingsProvider.notifier).nextChapter,
    );
  }
}

/// Presentation accepts callbacks so accessibility and layout need no renderer.
class ChapterNavigationButtons extends StatelessWidget {
  const ChapterNavigationButtons({
    required this.navigation,
    required this.onPrevious,
    required this.onNext,
    this.controllerMode = false,
    this.enabled = true,
    super.key,
  });

  final ChapterNavigation navigation;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final bool controllerMode;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (navigation.chapters.isEmpty) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            TextButton.icon(
              key: const ValueKey('previous-chapter'),
              onPressed: enabled && navigation.previous != null ? onPrevious : null,
              icon: const Icon(Icons.first_page_rounded),
              label: Text(context.localized.prevChapter),
            ),
            TextButton.icon(
              key: const ValueKey('next-chapter'),
              onPressed: enabled && navigation.next != null ? onNext : null,
              icon: const Icon(Icons.last_page_rounded),
              label: Text(context.localized.nextChapter),
            ),
          ],
        ),
        if (controllerMode)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: Text(
              context.localized.chapterControllerHint,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ),
      ],
    );
  }
}
