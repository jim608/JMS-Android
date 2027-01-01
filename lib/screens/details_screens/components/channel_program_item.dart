import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:intl/intl.dart';

import 'package:jms/models/items/channel_program.dart';
import 'package:jms/screens/details_screens/components/overview_header.dart';
import 'package:jms/theme.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/jms_image.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/shared/ensure_visible.dart';
import 'package:jms/widgets/shared/item_actions.dart';
import 'package:jms/widgets/shared/modal_bottom_sheet.dart';

class ChannelProgramItem extends StatefulWidget {
  final ChannelProgram program;

  const ChannelProgramItem({required this.program, super.key});

  @override
  State<ChannelProgramItem> createState() => _ChannelProgramItemState();
}

class _ChannelProgramItemState extends State<ChannelProgramItem> {
  bool _expanded = false;

  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scheduleRefresh();
  }

  @override
  void didUpdateWidget(ChannelProgramItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.program.startDate != widget.program.startDate || oldWidget.program.endDate != widget.program.endDate) {
      _scheduleRefresh();
    }
  }

  void _scheduleRefresh() {
    _timer?.cancel();
    if (!TickerMode.valuesOf(context).enabled) return;
    final program = widget.program;
    final delay = programRefreshDelay(program.startDate, program.endDate, DateTime.now());
    if (delay == null) return;
    _timer = Timer(delay, () {
      if (!mounted) return;
      setState(() {});
      _scheduleRefresh();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _toggle() {
    if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad) {
      showBottomSheetPill(
        context: context,
        content: (context, scrollController) => ListView(
          shrinkWrap: true,
          controller: scrollController,
          children: [
            ItemActionButton(
              icon: const Icon(IconsaxPlusBold.record_circle),
              label: const Text("Record"),
              action: () {},
            ),
          ].listTileItems(context, useIcons: true),
        ),
      );
    } else {
      setState(() => _expanded = !_expanded);
    }
  }

  @override
  Widget build(BuildContext context) {
    final program = widget.program;
    final timeRemainingInPercentage = getTimeRemainingInPercentage(
      program.startDate,
      program.endDate,
    );

    final isActive = timeRemainingInPercentage > 0.0 && timeRemainingInPercentage < 1.0;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        children: [
          FocusButton(
            onTap: _toggle,
            onFocusChanged: (focus) {
              if (focus) {
                context.ensureVisible();
              }
              if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad && focus) {
                setState(() {
                  _expanded = true;
                });
              } else if (!focus && _expanded) {
                setState(() {
                  _expanded = false;
                });
              }
            },
            borderRadius: BorderRadius.circular(8),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: Theme.of(context).colorScheme.surfaceContainerLow,
              ),
              child: Column(
                children: [
                  Stack(
                    children: [
                      if (isActive)
                        Positioned.fill(
                          child: FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: timeRemainingInPercentage,
                            child: Container(
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.primaryContainer.withAlpha(175),
                                borderRadius: JmsTheme.defaultPosterDecoration.borderRadius,
                              ),
                              foregroundDecoration: JmsTheme.defaultPosterDecoration,
                            ),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.all(8.0),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    program.name,
                                    style: Theme.of(context).textTheme.bodyLarge,
                                  ),
                                ),
                                Text(
                                  "${DateFormat.Hm().format(program.startDate.toLocal())} - ${DateFormat.Hm().format(program.endDate.toLocal())}",
                                  style: Theme.of(context).textTheme.bodySmall,
                                )
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(program.subLabel(context.localized)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  InterfaceMotion.resize(
                    duration: InterfaceMotion.of(context),
                    curve: Curves.easeInOut,
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: _expanded ? const BoxConstraints() : const BoxConstraints(maxHeight: 0),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        child: IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            spacing: 12,
                            children: [
                              if (program.images?.primary != null)
                                SizedBox(
                                  width: 100,
                                  child: Container(
                                    decoration: JmsTheme.defaultPosterDecoration,
                                    clipBehavior: Clip.hardEdge,
                                    child: AspectRatio(
                                      aspectRatio: 0.75,
                                      child: JmsImage(
                                        image: program.images?.primary,
                                        fit: BoxFit.cover,
                                      ),
                                    ),
                                  ),
                                ),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      program.overview ?? '',
                                      style: Theme.of(context).textTheme.bodyMedium,
                                      maxLines: 10,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    SimpleLabel(
                                      label: Text(program.officialRating),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// The progress fill is only visible after the first whole second.
Duration? programRefreshDelay(DateTime start, DateTime end, DateTime now) {
  final first = start.add(const Duration(seconds: 1));
  if (!end.isAfter(first) || !now.isBefore(end)) return null;
  if (now.isBefore(first)) return first.difference(now);
  const interval = Duration(minutes: 1);
  final remaining = end.difference(now);
  return remaining < interval ? remaining : interval;
}

double getTimeRemainingInPercentage(DateTime start, DateTime end) {
  final now = DateTime.now().toUtc();
  if (now.isBefore(start.toUtc())) {
    return 0.0;
  } else if (now.isAfter(end.toUtc())) {
    return 1.0;
  } else {
    final totalDuration = end.toUtc().difference(start.toUtc()).inSeconds;
    if (totalDuration <= 0) return 1.0;
    final elapsedDuration = now.difference(start.toUtc()).inSeconds;
    return elapsedDuration / totalDuration;
  }
}
