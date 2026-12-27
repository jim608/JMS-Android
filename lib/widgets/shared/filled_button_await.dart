import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:jms/widgets/shared/async_button_state.dart';

class FilledButtonAwait extends StatefulWidget {
  final FutureOr<dynamic> Function()? onPressed;
  final ButtonStyle? style;
  final Widget child;

  final bool _tonal;

  const FilledButtonAwait({required this.onPressed, this.style, required this.child, super.key}) : _tonal = false;

  const FilledButtonAwait.tonal({required this.onPressed, this.style, required this.child, super.key}) : _tonal = true;

  @override
  State<FilledButtonAwait> createState() => FilledButtonAwaitState();
}

class FilledButtonAwaitState extends State<FilledButtonAwait> with AsyncButtonState {
  @override
  Widget build(BuildContext context) {
    final button = widget._tonal ? FilledButton.tonal : FilledButton.new;
    return button(
      style: widget.style,
      onPressed: action(widget.onPressed),
      child: content(widget.child, widget.style?.foregroundColor?.resolve({WidgetState.hovered})),
    );
  }
}
