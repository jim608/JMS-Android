import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/models/playback/playback_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/subtitle_offset.dart';
import 'package:jms/util/subtitle_sync.dart';

typedef _Source = ({PlaybackModel model, int index});

final _linesProvider = FutureProvider.autoDispose
    .family<List<SubtitleLine>, _Source>((ref, source) async {
      final account = ref.watch(userProvider);
      final model = ref.watch(playBackModel);
      final id = model?.mediaStreams?.currentVersionStream?.id;
      if (model == null ||
          !identical(model, source.model) ||
          model.reportingScope?.isCurrent != true ||
          id == null ||
          account == null ||
          account.policy?.isDisabled == true ||
          account.policy?.enableMediaPlayback == false) {
        return [];
      }
      final client = ref.read(jellyfinPrivateClientFactoryProvider)();
      var closed = false;
      void close() {
        if (!closed) client.close();
        closed = true;
      }

      ref.onDispose(close);
      try {
        return await loadSubtitleLines(
          client,
          server: Uri.parse(account.credentials.url),
          headers: account.credentials.header(ref),
          itemId: model.item.id,
          sourceId: id,
          index: source.index,
          externalCodec: model.mediaStreams?.subStreams
              .where((s) => s.index == source.index && s.isExternal)
              .firstOrNull
              ?.codec,
        ).timeout(const Duration(seconds: 12));
      } catch (_) {
        // Do not log response bodies, URLs or credentials.
        return [];
      } finally {
        close();
      }
    });

String _pointLabel(
  SubtitleOffsetController controller,
  bool secondary,
  bool zh,
) {
  final track = secondary
      ? (zh ? '副字幕' : 'Secondary')
      : (zh ? '主字幕' : 'Primary');
  if (controller.correcting(secondary: secondary)) {
    return zh ? '$track · 已校正，重選 B' : '$track · Correcting, edit B';
  }
  final point = controller.hasAnchor(secondary: secondary) ? 'B' : 'A';
  return zh ? '$track · 兩點校時 $point' : '$track · Drift point $point';
}

/// Invoked on demand and kept out of the playback startup path.
class SubtitleSyncButtons extends ConsumerWidget {
  const SubtitleSyncButtons(this.controller, {super.key});
  final SubtitleOffsetController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(playBackModel);
    if (model == null || model.reportingScope?.isCurrent != true) {
      return const SizedBox.shrink();
    }
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return ListenableBuilder(
      listenable: controller,
      builder: (context, child) => Wrap(
        spacing: 6,
        children: [
          for (final secondary in [false, true])
            if (controller.boundTrack(secondary: secondary)
                case final int index)
              for (final drift in [false, true])
                TextButton.icon(
                  icon: Icon(drift ? Icons.timeline : Icons.subtitles_outlined),
                  label: Text(
                    drift
                        ? _pointLabel(controller, secondary, zh)
                        : secondary
                        ? (zh ? '校正副字幕台詞' : 'Sync secondary line')
                        : (zh ? '依台詞校正' : 'Sync to a line'),
                  ),
                  onPressed: controller.busy
                      ? null
                      : () async {
                          final anchor = ref
                              .read(mediaPlaybackProvider)
                              .position;
                          final revision = controller.editRevision(
                            secondary: secondary,
                          );
                          final offset = secondary
                              ? controller.secondary
                              : controller.primary;
                          final source = (model: model, index: index);
                          final result = await showDialog<Duration>(
                            context: context,
                            builder: (context) => Consumer(
                              builder: (context, ref, _) {
                                final response = ref.watch(
                                  _linesProvider(source),
                                );
                                final lines =
                                    response.value ?? const <SubtitleLine>[];
                                final nearby = nearbySubtitleLines(
                                  lines,
                                  anchor,
                                  offset,
                                );
                                final stamp = (anchor.inMilliseconds / 1000)
                                    .toStringAsFixed(2);
                                return AlertDialog(
                                  title: Text(
                                    zh
                                        ? '哪句台詞從 $stamp 秒開始？'
                                        : 'Which line starts at $stamp s?',
                                  ),
                                  content: SizedBox(
                                    width: 400,
                                    child: SingleChildScrollView(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (drift)
                                            Text(
                                              zh
                                                  ? '先選第一句作為 A，播放至少 30 秒再選 B。只校正本次播放，手動調整偏移可取消。'
                                                  : 'Pick A, then choose B at least 30 seconds later. This applies to this playback only. Edit the delay to cancel.',
                                            ),
                                          if (response.isLoading)
                                            const LinearProgressIndicator()
                                          else if (lines.isEmpty)
                                            Text(
                                              zh
                                                  ? '無法讀取此字幕的台詞，仍可手動調整偏移。'
                                                  : 'No readable text for this track. Manual timing is still available.',
                                            )
                                          else if (nearby.isEmpty)
                                            Text(
                                              zh
                                                  ? '前後 60 秒內沒有台詞。'
                                                  : 'No lines within 60 seconds.',
                                            )
                                          else
                                            for (final line in nearby)
                                              ListTile(
                                                title: Text(
                                                  line.text,
                                                  maxLines: 3,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                                subtitle: Text(
                                                  '${formatSubtitleOffsetSeconds(anchor - line.start)} s',
                                                ),
                                                onTap: () => Navigator.pop(
                                                  context,
                                                  anchor - line.start,
                                                ),
                                              ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(context),
                                      child: Text(context.localized.cancel),
                                    ),
                                  ],
                                );
                              },
                            ),
                          );
                          if (!context.mounted ||
                              result == null ||
                              !identical(ref.read(playBackModel), model) ||
                              model.reportingScope?.isCurrent != true ||
                              !identical(
                                ref.read(videoPlayerProvider).subtitleOffsets,
                                controller,
                              ) ||
                              controller.editRevision(secondary: secondary) !=
                                  revision ||
                              controller.boundTrack(secondary: secondary) !=
                                  index) {
                            return;
                          }
                          if (drift) {
                            final ok = await controller.markLine(
                              anchor,
                              result,
                              secondary: secondary,
                            );
                            if (context.mounted && !ok) {
                              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                                SnackBar(
                                  content: Text(
                                    zh
                                        ? '兩點須相隔至少 30 秒，時間差異需在 6% 以內。'
                                        : 'Choose lines at least 30 seconds apart with drift within 6%.',
                                  ),
                                ),
                              );
                            }
                            return;
                          }
                          await controller.setOffset(
                            result,
                            secondary: secondary,
                          );
                        },
                ),
        ],
      ),
    );
  }
}
