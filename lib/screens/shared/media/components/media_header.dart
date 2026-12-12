import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/models/items/images_models.dart';
import 'package:fladder/providers/settings/home_settings_provider.dart';
import 'package:fladder/util/fladder_image.dart';

class MediaHeader extends ConsumerWidget {
  final String name;
  final bool cinematic;
  final ImageData? logo;
  final Function()? onTap;
  final Alignment alignment;
  final TextAlign textAlign;
  const MediaHeader({
    required this.name,
    this.cinematic = false,
    required this.logo,
    this.onTap,
    this.alignment = Alignment.bottomCenter,
    this.textAlign = TextAlign.center,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const maxSize = 700.0;
    final classic = ref.watch(classicInterfaceProvider);
    final textWidget = LayoutBuilder(
      builder: (context, constraints) => Container(
        constraints: const BoxConstraints(minHeight: 10),
        alignment: alignment,
        child: SelectableText(
          name,
          textAlign: textAlign,
          style: Theme.of(context).textTheme.headlineLarge?.copyWith(
            fontSize: cinematic
                ? (constraints.maxWidth * .112).clamp(32, 68).toDouble()
                : classic
                    ? (constraints.maxWidth * 0.11).clamp(28, 55).toDouble()
                    : (constraints.maxWidth * 0.09).clamp(28, 48).toDouble(),
            letterSpacing: cinematic ? -.8 : null,
            color: cinematic ? Colors.white : null,
            fontWeight: classic ? null : FontWeight.w700,
            height: classic ? null : 1.16,
          ),
        ),
      ),
    );

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: logo != null
            ? (MediaQuery.sizeOf(context).height * 0.275).clamp(0, maxSize)
            : double.infinity,
        maxWidth: MediaQuery.sizeOf(context).width.clamp(0, maxSize),
      ),
      child: Stack(
        children: [
          logo != null
              ? FladderImage(
                  image: logo,
                  disableBlur: true,
                  alignment: alignment,
                  frameBuilder: classic
                      ? null
                      : (context, child, frame, _) =>
                          frame == null ? textWidget : Semantics(image: true, label: name, child: child),
                  imageErrorBuilder: (context, object, stack) => textWidget,
                  placeHolder: const SizedBox(height: 0),
                  fit: BoxFit.contain,
                )
              : textWidget,
          if (onTap != null) Positioned.fill(child: GestureDetector(onTap: onTap)),
        ],
      ),
    );
  }
}
