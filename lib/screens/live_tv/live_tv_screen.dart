import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/live_tv_model.dart';
import 'package:jms/providers/live_tv_provider.dart';
import 'package:jms/screens/live_tv/live_tv_guide.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/item_base_model/play_item_helpers.dart';
import 'package:jms/util/jms_smooth_scroll.dart';
import 'package:jms/util/localization_helper.dart';

@RoutePage()
class LiveTvScreen extends ConsumerStatefulWidget {
  final String viewId;
  const LiveTvScreen({@QueryParam() this.viewId = "", super.key});

  @override
  ConsumerState<LiveTvScreen> createState() => _LiveTvScreenState();
}

class _LiveTvScreenState extends ConsumerState<LiveTvScreen> {
  final ScrollController _horizontalScrollController = JmsSmoothScrollController();

  @override
  void dispose() {
    _horizontalScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(liveTvProvider);

    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(8.0).add(AdaptiveLayout.adaptivePadding(context)),
        child: Padding(
          padding: MediaQuery.paddingOf(context),
          child: Column(
            spacing: 16,
            children: [
              Row(
                spacing: 6,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const BackButton(),
                  Expanded(
                    child: Text(
                      context.localized.liveTV,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 48),
                ],
              ),
              if (state.status != LiveTvStatus.loading)
                Wrap(
                  spacing: 6,
                  children: [
                    if (state.channels.isNotEmpty)
                      FilledButton(
                        onPressed: () {
                          if (!_horizontalScrollController.hasClients) return;
                          if (MediaQuery.disableAnimationsOf(context)) {
                            _horizontalScrollController.jumpTo(0);
                          } else {
                            _horizontalScrollController.animateTo(
                              0,
                              duration: const Duration(milliseconds: 300),
                              curve: Curves.easeInOut,
                            );
                          }
                        },
                        child: Text(context.localized.now),
                      ),
                    ElevatedButton(
                      onPressed: () => ref.read(liveTvProvider.notifier).fetchDashboard(),
                      child: Text(
                        state.status == LiveTvStatus.failed ? context.localized.retry : context.localized.refresh,
                      ),
                    ),
                  ],
                ),
              if (state.status == LiveTvStatus.failed)
                Text(context.localized.somethingWentWrong, maxLines: 2, overflow: TextOverflow.ellipsis),
              if (state.channels.isEmpty)
                Expanded(
                  child: Center(
                    child: switch (state.status) {
                      LiveTvStatus.loading => const CircularProgressIndicator(),
                      LiveTvStatus.ready => Text(context.localized.noItemsToShow),
                      LiveTvStatus.failed => const SizedBox.shrink(),
                    },
                  ),
                )
              else
                Expanded(
                  child: LiveTvGuide(
                    horizontalScrollController: _horizontalScrollController,
                    onProgramSelected: (program, channel) =>
                        confirmLiveChannel(ref, program, channel, () => channel.play(context, ref)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
