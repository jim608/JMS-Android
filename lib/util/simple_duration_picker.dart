import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:jms/screens/shared/outlined_text_field.dart';
import 'package:jms/util/localization_helper.dart';

String timePickerString(BuildContext context, Duration? duration) {
  if (duration == null) return context.localized.never;
  if (duration.inSeconds <= 0) return context.localized.immediately;

  final days = duration.inDays;
  final hours = duration.inHours % 24;
  final minutes = duration.inMinutes % 60;
  final seconds = duration.inSeconds % 60;

  final dayString = "$days ${context.localized.days(days)}";
  final hourString = "$hours ${context.localized.hours(hours)}";
  final minutesString = "$minutes ${context.localized.minutes(minutes)}";
  final secondsString = "$seconds ${context.localized.seconds(seconds)}";

  final parts = <String>[];
  if (days > 0) parts.add(dayString);
  if (hours > 0) parts.add(hourString);
  if (minutes > 0) parts.add(minutesString);
  if (seconds > 0) parts.add(secondsString);

  if (parts.isEmpty) return context.localized.immediately;
  if (parts.length == 1) return parts.first;

  return parts.reduce((a, b) => context.localized.timeAndAnnotation(a, b));
}

Future<Duration?> showSimpleDurationPicker({
  required BuildContext context,
  required Duration initialValue,
  bool showNever = true,
}) {
  return showDialog<Duration>(
    context: context,
    builder: (context) => Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            Semantics(
              header: true,
              namesRoute: true,
              child: Text(context.localized.selectTime, style: Theme.of(context).textTheme.headlineSmall),
            ),
            SimpleDurationPicker(
              initialValue: initialValue,
              onChanged: (value) => Navigator.of(context).pop(value),
              showNever: showNever,
            ),
          ],
        ),
      ),
    ),
  );
}

class SimpleDurationPicker extends StatefulWidget {
  final Duration initialValue;
  final ValueChanged<Duration?> onChanged;
  final bool showNever;
  const SimpleDurationPicker({required this.initialValue, required this.onChanged, required this.showNever, super.key});

  @override
  State<SimpleDurationPicker> createState() => _SimpleDurationPickerState();
}

class _SimpleDurationPickerState extends State<SimpleDurationPicker> {
  late final _minutes = TextEditingController(text: widget.initialValue.inMinutes.toString().padLeft(2, '0'));
  late final _seconds = TextEditingController(text: (widget.initialValue.inSeconds % 60).toString().padLeft(2, '0'));

  @override
  void dispose() {
    _minutes.dispose();
    _seconds.dispose();
    super.dispose();
  }

  Duration get _duration =>
      Duration(minutes: int.tryParse(_minutes.text) ?? 0, seconds: int.tryParse(_seconds.text) ?? 0);

  void _normalizeSeconds(String value) {
    if ((int.tryParse(value) ?? 0) < 60) return;
    final duration = _duration;
    _minutes.text = duration.inMinutes.toString().padLeft(2, '0');
    _seconds.text = (duration.inSeconds % 60).toString().padLeft(2, '0');
  }

  Widget _field(TextEditingController controller, String label, {ValueChanged<String>? onSubmitted}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        OutlinedTextField(
          controller: controller,
          style: Theme.of(context).textTheme.displaySmall,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          borderWidth: 0,
          textInputAction: onSubmitted == null ? TextInputAction.next : TextInputAction.done,
          onSubmitted: onSubmitted,
          textAlign: TextAlign.center,
        ),
        Text(label, style: Theme.of(context).textTheme.labelLarge),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.localized;
    return SizedBox(
      width: 344,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 20,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final textHeight = MediaQuery.textScalerOf(context).scale(36);
              final split = constraints.maxWidth < 2 * (textHeight * 2 + 24) + 48;
              final width = split ? constraints.maxWidth : (constraints.maxWidth - 48) / 2;
              return Wrap(
                runSpacing: 12,
                children: [
                  SizedBox(width: width, child: _field(_minutes, strings.minutes(0))),
                  SizedBox(
                    width: split ? 0 : 48,
                    child: split
                        ? null
                        : Text(':', textAlign: TextAlign.center, style: Theme.of(context).textTheme.displaySmall),
                  ),
                  SizedBox(
                    width: width,
                    child: _field(_seconds, strings.seconds(0), onSubmitted: _normalizeSeconds),
                  ),
                ],
              );
            },
          ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              if (widget.showNever)
                TextButton(onPressed: () => widget.onChanged(Duration.zero), child: Text(strings.never)),
              TextButton(onPressed: () => widget.onChanged(null), child: Text(strings.cancel)),
              FilledButton(onPressed: () => widget.onChanged(_duration), child: Text(strings.set)),
            ],
          ),
        ],
      ),
    );
  }
}
