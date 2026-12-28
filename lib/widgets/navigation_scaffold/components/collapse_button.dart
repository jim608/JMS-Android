import 'package:material_ui/material_ui.dart';

import 'package:jms/util/interface_motion.dart';

class CollapseButton extends StatefulWidget {
  final Widget? label;
  final Widget icon;
  final bool keepVisible;
  final Function() onPressed;
  const CollapseButton({
    required this.label,
    required this.icon,
    this.keepVisible = false,
    required this.onPressed,
    super.key,
  });

  @override
  State<CollapseButton> createState() => _CollapseButtonState();
}

class _CollapseButtonState extends State<CollapseButton> {
  bool hovering = false;
  bool focused = false;
  @override
  Widget build(BuildContext context) {
    final highlighted = hovering || focused;
    final duration = InterfaceMotion.of(context, quick: true);
    return SizedBox(
      height: 40,
      child: InkWell(
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        hoverColor: Colors.transparent,
        onTap: widget.onPressed,
        onHover: (value) => setState(() => hovering = value),
        onFocusChange: (value) => setState(() => focused = value),
        child: AnimatedOpacity(
          duration: duration,
          opacity: highlighted ? 1 : 0.5,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (widget.label != null) widget.label!,
              if (widget.keepVisible)
                widget.icon
              else
                AnimatedOpacity(
                  duration: duration,
                  opacity: highlighted ? 1.0 : 0.0,
                  child: AnimatedSlide(
                    duration: duration,
                    curve: InterfaceMotion.curve,
                    offset: highlighted ? Offset.zero : const Offset(-0.25, 0),
                    child: widget.icon,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
