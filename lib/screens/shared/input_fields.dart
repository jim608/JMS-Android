import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/screens/shared/outlined_text_field.dart';

class IntInputField extends ConsumerWidget {
  final int? value;
  final TextEditingController? controller;
  final String? placeHolder;
  final String? suffix;
  final Function(int? value)? onSubmitted;
  final Function(int? value)? onChanged;
  const IntInputField({
    this.value,
    this.controller,
    this.suffix,
    this.placeHolder,
    this.onSubmitted,
    this.onChanged,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ConstrainedBox(
      constraints: const BoxConstraints(
        minWidth: 60,
        maxWidth: 135,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: OutlinedTextField(
          controller: controller ?? TextEditingController(text: value.toString()),
          keyboardType: const TextInputType.numberWithOptions(decimal: false, signed: false),
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          textInputAction: TextInputAction.done,
          onSubmitted: (value) => onSubmitted?.call(int.tryParse(value)),
          onChanged: (value) => onChanged?.call(int.tryParse(value)),
          textAlign: TextAlign.center,
          suffix: suffix,
          placeHolder: placeHolder,
        ),
      ),
    );
  }
}
