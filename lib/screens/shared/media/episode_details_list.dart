import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:sliver_tools/sliver_tools.dart' show SliverAnimatedSwitcher;

import 'package:jms/models/items/episode_model.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/screens/shared/media/episode_posters.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/humanize_duration.dart';
import 'package:jms/util/item_base_model/item_base_model_extensions.dart';
import 'package:jms/util/localization_helper.dart';

enum EpisodeDetailsViewType {
  list(icon: IconsaxPlusBold.grid_6),
  grid(icon: IconsaxPlusBold.grid_2);

  const EpisodeDetailsViewType({required this.icon});

  String label(BuildContext context) => switch (this) {
    EpisodeDetailsViewType.list => context.localized.list,
    EpisodeDetailsViewType.grid => context.localized.grid,
  };

  final IconData icon;
}

class EpisodeDetailsList extends ConsumerWidget {
  final EpisodeDetailsViewType viewType;
  final List<EpisodeModel> episodes;
  final EdgeInsets? padding;
  const EpisodeDetailsList({required this.viewType, required this.episodes, this.padding, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (episodes.isEmpty) return const SliverToBoxAdapter();
    final scale = ref.watch(clientSettingsProvider.select((value) => value.posterSize));
    final width = AdaptiveLayout.poster(context).gridRatio * 2 * scale;
    Widget poster(EpisodeModel episode) => EpisodePoster(
      key: ValueKey(episode.id),
      episode: episode,
      showLabel: viewType == EpisodeDetailsViewType.grid,
      actions: episode.generateActions(context, ref),
      onTap: () => episode.navigateTo(context),
    );
    return SliverPadding(
      padding: padding ?? EdgeInsets.zero,
      sliver: SliverAnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 250),
        child: switch (viewType) {
          EpisodeDetailsViewType.list => SliverList.builder(
            itemCount: episodes.length,
            itemBuilder: (context, index) {
              final episode = episodes[index];
              final duration = episode.overview.runTime?.humanize;
              return LayoutBuilder(
                builder: (context, constraints) {
                  final layout = Theme.of(context).textTheme;
                  final info = Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 8,
                    children: [
                      SelectableText(
                        [episode.seasonEpisodeLabel(context.localized), if (duration != null) duration].join(' · '),
                        style: layout.titleMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                      SelectableText(episode.name, style: layout.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                      if (episode.overview.summary.isNotEmpty)
                        SelectableText(episode.overview.summary, style: layout.bodyMedium),
                    ],
                  );
                  final cover = poster(episode);
                  return Card(
                    margin: const EdgeInsets.symmetric(vertical: 8),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: constraints.maxWidth > 800
                          ? Row(
                              spacing: 16,
                              children: [
                                Expanded(child: cover),
                                Expanded(flex: 3, child: info),
                              ],
                            )
                          : Column(
                              spacing: 16,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [cover, info],
                            ),
                    ),
                  );
                },
              );
            },
          ),
          EpisodeDetailsViewType.grid => SliverLayoutBuilder(
            builder: (context, constraints) {
              final count = width > 0 && width.isFinite ? constraints.crossAxisExtent / width : 1.0;
              final columns = count >= 1 ? count.floor() : 1;
              final gap = 8 + 8 * (count % 1);
              return SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisSpacing: gap,
                  crossAxisSpacing: gap,
                  childAspectRatio: 1.67,
                ),
                itemCount: episodes.length,
                itemBuilder: (context, index) => poster(episodes[index]),
              );
            },
          ),
        },
      ),
    );
  }
}
