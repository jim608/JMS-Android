import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_widget_from_html/flutter_widget_from_html.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/screens/shared/flat_button.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/shared/ensure_visible.dart';

class ExpandingText extends ConsumerStatefulWidget {
  final String text;
  final bool showTitle;
  final Function(bool onFocus)? onFocusChange;
  final bool disableBottomButton;
  const ExpandingText({
    required this.text,
    this.showTitle = true,
    this.disableBottomButton = false,
    this.onFocusChange,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _ExpandingTextState();
}

class _ExpandingTextState extends ConsumerState<ExpandingText> {
  bool expanded = false;

  void toggleState() {
    setState(() {
      expanded = !expanded;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDpad = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;

    final useFlatButton = isDpad || widget.disableBottomButton;
    const maxLength = 200;
    final characters = widget.text.characters;
    final canExpand = characters.length > maxLength + 20;
    final description = !expanded && canExpand
        ? '${characters.take(maxLength)}…'
        : widget.text;
    return FlatButton(
      onTap: canExpand && useFlatButton
          ? toggleState
          : isDpad
              ? () {}
              : null,
      onFocusChange: widget.onFocusChange ??
          (value) {
            if (value) {
              context.ensureVisible();
            }
          },
      child: InterfaceMotion.resize(
        duration: InterfaceMotion.of(context),
        curve: InterfaceMotion.curve,
        alignment: Alignment.topCenter,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.showTitle)
              Text(
                context.localized.overview,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            HtmlWidget(
              description,
              textStyle: Theme.of(context).textTheme.bodyLarge,
            ),
            if (canExpand && !useFlatButton)
              Transform.translate(
                offset: const Offset(-10, 0),
                child: TextButton.icon(
                  onPressed: toggleState,
                  icon: Icon(expanded ? IconsaxPlusLinear.arrow_up_1 : IconsaxPlusLinear.arrow_down),
                  label: Text(expanded ? context.localized.showLess : context.localized.showMore),
                  iconAlignment: IconAlignment.end,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
