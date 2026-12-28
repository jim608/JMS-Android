import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/providers/settings/subtitle_settings_provider.dart';
import 'package:jms/models/settings/subtitle_settings_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/focus_provider.dart';
import 'package:jms/util/list_padding.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/widget_extensions.dart';
import 'package:jms/widgets/shared/jms_slider.dart';

Future<void> showSubtitleControls({required BuildContext context, String? label}) async {
  await showDialog(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.1),
    builder: (context) => Dialog(
      elevation: 0,
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(8),
      child: VideoSubtitleControls(label: label),
    ),
  );
}

class VideoSubtitleControls extends ConsumerStatefulWidget {
  final String? label;
  const VideoSubtitleControls({this.label, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _VideoSubtitleControlsState();
}

class _VideoSubtitleControlsState extends ConsumerState<VideoSubtitleControls> {
  late final lastSettings = ref.read(subtitleSettingsProvider);
  final controller = ScrollController();

  Key? activeKey;
  bool hideControls = false;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void setOpacity(Key? key) => setState(() => activeKey = key);

  @override
  Widget build(BuildContext context) {
    final subSettings = ref.watch(subtitleSettingsProvider);
    final provider = ref.read(subtitleSettingsProvider.notifier);
    final local = context.localized;
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 480;
    final controlsVisible = !hideControls && activeKey == null;

    Widget slider(
      Key key, {
      required IconData icon,
      required String label,
      required double value,
      required ValueChanged<double> onChanged,
      double min = 0,
      double max = 1,
      int? divisions,
      int digits = 2,
    }) {
      return Column(
        spacing: 8,
        children: [
          Row(
            spacing: 8,
            children: [
              Icon(icon),
              Flexible(
                child: Semantics(
                  label: label,
                  child: JmsSlider(
                    min: min,
                    max: max,
                    divisions: divisions,
                    value: value.clamp(min, max),
                    onChangeStart: (_) => setOpacity(key),
                    onChangeEnd: (_) => setOpacity(null),
                    onChanged: onChanged,
                  ),
                ),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 35),
                child: Text(value.toStringAsFixed(digits), textAlign: TextAlign.center),
              ),
            ],
          ),
          Text(label),
        ],
      ).withControlVisibility(context, activeKey == null ? controlsVisible : activeKey == key);
    }

    Widget palette(IconData icon, String label, Color current, ValueChanged<Color> apply, {bool canClear = false}) {
      final colors = {
        Colors.white: 'white',
        Colors.yellow: 'yellow',
        Colors.black: 'black',
        Colors.grey: 'grey',
        if (canClear) Colors.transparent: 'transparent',
      };
      Widget swatch(Color color, String name) {
        final clear = color == Colors.transparent;
        final selected = canClear && current.a == 0
            ? clear
            : !clear && current.withAlpha(255).toARGB32() == color.toARGB32();
        return MergeSemantics(
          child: Semantics(
            label: '$label ${local.jmsSubtitleControl(name)}',
            selected: selected,
            button: true,
            child: FocusButton(
              onTap: () => apply(color),
              child: Container(
                height: 48,
                width: 48,
                color: clear ? Colors.white : color,
                child: clear
                    ? const Icon(Icons.disabled_by_default_outlined, color: Colors.red)
                    : selected
                    ? Icon(Icons.check_rounded, color: color == Colors.black ? Colors.white : Colors.black)
                    : null,
              ),
            ),
          ),
        );
      }

      return Column(
        spacing: 8,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [for (final entry in colors.entries) swatch(entry.key, entry.value)],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 8,
            children: [
              Icon(icon),
              Flexible(child: Text(label)),
            ],
          ),
        ],
      ).withControlVisibility(context, controlsVisible);
    }

    return AnimatedContainer(
      width: compact ? size.width : size.width * 0.85,
      duration: InterfaceMotion.of(context),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: controlsVisible
            ? Theme.of(context).colorScheme.surfaceContainer.withValues(alpha: 0.8)
            : Colors.transparent,
      ),
      child: Padding(
        padding: EdgeInsets.all(compact ? 12 : 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.label?.isNotEmpty == true)
              Row(
                children: [
                  Expanded(
                    child: Tooltip(
                      message: widget.label!,
                      child: Text(
                        widget.label!,
                        maxLines: size.height < 420 ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(IconsaxPlusBold.close_circle),
                  ),
                ],
              ).withControlVisibility(context, controlsVisible),
            IconButton.filledTonal(
              tooltip: local.jmsSubtitleControl(hideControls ? 'show' : 'hide'),
              isSelected: !hideControls,
              onPressed: () => setState(() => hideControls = !hideControls),
              icon: Icon(hideControls ? Icons.visibility_rounded : Icons.visibility_off_rounded),
            ),
            Flexible(
              child: IgnorePointer(
                ignoring: !controlsVisible,
                child: ExcludeFocus(
                  excluding: hideControls,
                  child: ExcludeSemantics(
                    excluding: hideControls,
                    child: Scrollbar(
                      thumbVisibility: controlsVisible,
                      controller: controller,
                      child: SingleChildScrollView(
                        controller: controller,
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 12),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (!kIsWeb &&
                                  ref.watch(videoPlayerSettingsProvider).wantedPlayer == PlayerOptions.libMPV)
                                DropdownButtonFormField<SubtitleEncoding>(
                                  key: ValueKey(subSettings.externalEncoding),
                                  isExpanded: true,
                                  initialValue: subSettings.externalEncoding,
                                  decoration: InputDecoration(
                                    labelText: local.jmsSubtitleEncoding,
                                    helperText: local.jmsSubtitleEncodingHelp,
                                    helperMaxLines: 12,
                                  ),
                                  items: SubtitleEncoding.values
                                      .map(
                                        (encoding) => DropdownMenuItem(
                                          value: encoding,
                                          child: Text(encoding.codepage, overflow: TextOverflow.ellipsis),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (encoding) {
                                    if (encoding != null) provider.setExternalEncoding(encoding);
                                  },
                                ).withControlVisibility(context, controlsVisible),
                              Wrap(
                                alignment: WrapAlignment.spaceEvenly,
                                spacing: 12,
                                runSpacing: 8,
                                children: [
                                  ElevatedButton(
                                    onPressed: subSettings != lastSettings
                                        ? () => provider.resetSettings(value: lastSettings)
                                        : null,
                                    child: Text(local.clearChanges),
                                  ),
                                  ElevatedButton(
                                    autofocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
                                    onPressed: () => provider.resetSettings(),
                                    child: Text(local.useDefaults),
                                  ),
                                ],
                              ).withControlVisibility(context, controlsVisible),
                              LayoutBuilder(
                                builder: (context, constraints) => SegmentedButton<FontWeight>(
                                  direction: constraints.maxWidth < 22 * MediaQuery.textScalerOf(context).scale(14)
                                      ? Axis.vertical
                                      : Axis.horizontal,
                                  showSelectedIcon: false,
                                  segments: [
                                    ButtonSegment(
                                      label: Text(local.light, style: const TextStyle(fontWeight: FontWeight.w100)),
                                      value: FontWeight.w100,
                                    ),
                                    ButtonSegment(
                                      label: Text(local.normal, style: const TextStyle(fontWeight: FontWeight.w500)),
                                      value: FontWeight.normal,
                                    ),
                                    ButtonSegment(
                                      label: Text(local.bold, style: const TextStyle(fontWeight: FontWeight.w900)),
                                      value: FontWeight.bold,
                                    ),
                                  ],
                                  selected: {subSettings.fontWeight},
                                  onSelectionChanged: (p0) {
                                    provider.setFontWeight(p0.first);
                                  },
                                ),
                              ).withControlVisibility(context, controlsVisible),
                              slider(
                                const Key('fontSize'),
                                icon: Icons.format_size_rounded,
                                label: local.fontSize,
                                value: subSettings.fontSize,
                                min: 8,
                                max: 160,
                                digits: 0,
                                onChanged: (value) => provider.setFontSize(value.ceilToDouble()),
                              ),
                              slider(
                                const Key('verticalOffset'),
                                icon: Icons.height_rounded,
                                label: local.heightOffset,
                                value: subSettings.verticalOffset,
                                divisions: 80,
                                onChanged: provider.setVerticalOffset,
                              ),
                              palette(
                                Icons.color_lens_rounded,
                                local.fontColor,
                                subSettings.color,
                                provider.setSubColor,
                              ),
                              palette(
                                Icons.border_color_rounded,
                                local.outlineColor,
                                subSettings.outlineColor,
                                (color) => provider.setOutlineColor(
                                  color == Colors.transparent ? color : color.withValues(alpha: .85),
                                ),
                                canClear: true,
                              ),
                              slider(
                                const Key('outlineSize'),
                                icon: Icons.border_style,
                                label: local.outlineSize,
                                value: subSettings.outlineSize,
                                min: 1,
                                max: 25,
                                divisions: 24,
                                onChanged: provider.setOutlineThickness,
                              ),
                              slider(
                                const Key('backGroundOpacity'),
                                icon: Icons.square_rounded,
                                label: local.backgroundOpacity,
                                value: subSettings.backGroundColor.a,
                                divisions: 20,
                                onChanged: provider.setBackGroundOpacity,
                              ),
                              palette(
                                Icons.border_color_rounded,
                                local.backgroundColor,
                                subSettings.backGroundColor,
                                provider.setBackgroundColor,
                              ),
                              slider(
                                const Key('shadowSlider'),
                                icon: Icons.blur_circular_rounded,
                                label: local.shadow,
                                value: subSettings.shadow,
                                divisions: 20,
                                onChanged: provider.setShadowIntensity,
                              ),
                            ].addPadding(const EdgeInsets.symmetric(vertical: 12)).addInBetween(const Divider()),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
