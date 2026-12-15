import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/episode_model.dart';
import 'package:fladder/models/items/season_model.dart';
import 'package:fladder/models/items/series_model.dart';
import 'package:fladder/providers/rewatch_provider.dart';
import 'package:fladder/util/item_base_model/play_item_helpers.dart';

const _accent = Color(0xffa8eaf0);
const _panel = Color(0xff1b2026);

String _text(BuildContext context, String zh, String en) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

List<EpisodeModel> _episodes(ItemBaseModel? item) => switch (item) {
  SeriesModel series => series.availableEpisodes ?? const [],
  SeasonModel season => season.episodes,
  _ => const [],
};

EpisodeModel? rewatchEpisode(WidgetRef ref, ItemBaseModel? item) {
  final seriesId = rewatchSeriesId(item);
  if (seriesId == null) return null;
  final cursor = ref.watch(rewatchProvider.select((entries) => entries[seriesId]));
  if (cursor == null) return null;
  final episode = _episodes(
    item,
  ).where((e) => e.id == cursor.episodeId && e.playAble && cursor.includes(e)).firstOrNull;
  return episode == null ? null : cursor.display(episode);
}

class RewatchBadge extends ConsumerWidget {
  const RewatchBadge({super.key, required this.item});
  final ItemBaseModel item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = rewatchSeriesId(item);
    if (id == null) return const SizedBox.shrink();
    final progress = ref.watch(rewatchProvider.select((entries) => entries[id]));
    if (progress == null || (item is EpisodeModel && progress.episodeId != item.id)) {
      return const SizedBox.shrink();
    }
    return DecoratedBox(
      decoration: BoxDecoration(color: const Color(0xd9090b0f), borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.replay_rounded, color: Colors.white, size: 15),
            const SizedBox(width: 4),
            Text(
              _text(context, '重看', 'Rewatch'),
              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

class RewatchButton extends ConsumerWidget {
  const RewatchButton({super.key, required this.item});
  final ItemBaseModel item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = rewatchSeriesId(item);
    if (id == null || id.isEmpty) return const SizedBox.shrink();
    final active = ref.watch(rewatchProvider.select((entries) => entries.containsKey(id)));
    final controller = ref.watch(rewatchProvider.notifier);
    if (!controller.enabled) return const SizedBox.shrink();
    final episodes = _episodes(item);
    if (!active && !episodes.any((e) => e.season > 0 && e.playAble && e.parentId == id)) {
      return const SizedBox.shrink();
    }
    return TextButton.icon(
      icon: Icon(active ? Icons.stop_circle_outlined : Icons.replay_rounded, size: 19),
      label: Text(active ? _text(context, '結束重看', 'End rewatch') : _text(context, '重新觀看', 'Rewatch')),
      style: TextButton.styleFrom(
        foregroundColor: active ? _accent : Colors.white,
        minimumSize: const Size(48, 48),
        backgroundColor: const Color(0x99090b0f),
      ),
      onPressed: () async {
        if (active) {
          await controller.exit(id);
          return;
        }
        final queue = rewatchEpisodes(episodes, id);
        if (queue.isEmpty) return;
        final choice = await showRewatchSheet(context, queue, seasonOnly: item is SeasonModel);
        if (choice == null || !context.mounted || !controller.mounted) return;
        await controller.start(choice.episode, wholeSeries: choice.wholeSeries);
        if (context.mounted && controller.mounted) {
          await choice.episode.play(context, ref, startPosition: Duration.zero);
        }
      },
    );
  }
}

typedef RewatchChoice = ({EpisodeModel episode, bool wholeSeries, bool onlyEpisode});

Future<RewatchChoice?> showRewatchSheet(
  BuildContext context,
  List<EpisodeModel> episodes, {
  EpisodeModel? replaying,
  bool seasonOnly = false,
}) {
  final content = RewatchSheet(episodes: episodes, replaying: replaying, seasonOnly: seasonOnly);
  if (MediaQuery.sizeOf(context).width >= 700) {
    return showDialog<RewatchChoice>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: _panel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
        child: SizedBox(width: 430, child: content),
      ),
    );
  }
  return showModalBottomSheet<RewatchChoice>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: _panel,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    builder: (context) => SafeArea(top: false, child: content),
  );
}

class RewatchSheet extends StatefulWidget {
  const RewatchSheet({super.key, required this.episodes, this.replaying, this.seasonOnly = false});
  final List<EpisodeModel> episodes;
  final EpisodeModel? replaying;
  final bool seasonOnly;

  @override
  State<RewatchSheet> createState() => _RewatchSheetState();
}

class _RewatchSheetState extends State<RewatchSheet> {
  bool _series = false;
  late int _season = widget.replaying?.season ?? widget.episodes.first.season;

  @override
  Widget build(BuildContext context) {
    String t(String zh, String en) => _text(context, zh, en);
    final manual = widget.replaying == null;
    final seasons = widget.episodes.map((e) => e.season).toSet();
    final first =
        widget.replaying ??
        (_series ? widget.episodes.first : widget.episodes.firstWhere((e) => e.season == _season));
    final name = first.title;
    void finish({bool single = false}) {
      Navigator.of(context).pop<RewatchChoice>((episode: first, wholeSeries: _series, onlyEpisode: single));
    }

    Widget option(bool series, IconData icon, String label) {
      final selected = series == _series;
      final color = selected ? _accent : Colors.white;
      return ListTile(
        autofocus: !series,
        selected: selected,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
        selectedTileColor: const Color(0xff303b41),
        leading: Icon(icon, color: color),
        title: Text(
          label,
          style: TextStyle(fontSize: 17, color: color, fontWeight: FontWeight.w600),
        ),
        trailing: selected ? const Icon(Icons.check_rounded, color: _accent) : null,
        onTap: () => setState(() => _series = series),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 16, 22, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  t('重新觀看', 'Rewatch'),
                  style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton.filledTonal(
                onPressed: () => Navigator.of(context).pop(),
                tooltip: t('關閉', 'Close'),
                icon: const Icon(Icons.close_rounded, size: 21),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            manual
                ? t(
                    '從《$name》第 ${first.season} 季第 ${first.episode} 集開始重看。',
                    'Start $name from season ${first.season}, episode ${first.episode}.',
                  )
                : t(
                    '你已看完《$name》第 $_season 季。要從第 ${first.episode} 集開始重看嗎？',
                    'You finished season $_season of $name. Rewatch from episode ${first.episode}?',
                  ),
            style: const TextStyle(color: Color(0xffdde3e9), fontSize: 16, height: 1.45),
          ),
          const SizedBox(height: 18),
          Material(
            color: const Color(0xff23282e),
            borderRadius: BorderRadius.circular(18),
            child: Column(
              children: [
                option(
                  false,
                  Icons.replay_rounded,
                  manual ? t('重看第 $_season 季', 'Rewatch season $_season') : t('重看本季', 'Rewatch this season'),
                ),
                if (manual && seasons.length > 1 && !_series)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    child: DropdownButton<int>(
                      value: _season,
                      isExpanded: true,
                      dropdownColor: _panel,
                      style: const TextStyle(color: Colors.white, fontSize: 16),
                      items: [
                        for (final season in seasons)
                          DropdownMenuItem(value: season, child: Text(t('第 $season 季', 'Season $season'))),
                      ],
                      onChanged: (value) => setState(() => _season = value ?? _season),
                    ),
                  ),
                if (!widget.seasonOnly)
                  option(true, Icons.video_library_outlined, t('重看整部影集', 'Rewatch entire series')),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            t(
              '「接著看」會依照這台裝置上的重看進度更新，原本的觀看紀錄會保留。',
              'Next Up follows your rewatch progress on this device. Your watch history stays intact.',
            ),
            style: const TextStyle(color: Color(0xffbfc7cf), height: 1.45),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: const Color(0xff090b0f),
              minimumSize: const Size.fromHeight(54),
              shape: const StadiumBorder(),
            ),
            onPressed: finish,
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(
              t('開始重看', 'Start rewatch'),
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
            ),
          ),
          if (!manual)
            TextButton(
              onPressed: () => finish(single: true),
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(50),
              ),
              child: Text(t('只播放這一集', 'Play this episode only')),
            ),
        ],
      ),
    );
  }
}
