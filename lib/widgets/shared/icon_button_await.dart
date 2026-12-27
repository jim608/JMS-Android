import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:jms/widgets/shared/async_button_state.dart';

class IconButtonAwait extends StatefulWidget {
  final FutureOr<dynamic> Function() onPressed;
  final FutureOr<dynamic> Function()? onLongPress;
  final Color? color;
  final Widget icon;

  const IconButtonAwait({required this.onPressed, this.onLongPress, required this.icon, this.color, super.key});

  @override
  State<IconButtonAwait> createState() => IconButtonAwaitState();
}

class IconButtonAwaitState extends State<IconButtonAwait> with AsyncButtonState {
  @override
  Widget build(BuildContext context) {
    return IconButton(
      color: widget.color,
      onPressed: action(widget.onPressed),
      onLongPress: action(widget.onLongPress),
      icon: content(widget.icon, Theme.of(context).colorScheme.primary),
    );
  }
}
