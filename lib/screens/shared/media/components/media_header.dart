import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/items/images_models.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/util/jms_image.dart';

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
    final window = MediaQuery.sizeOf(context);
    final logoHeight = (window.height * .275).clamp(0.0, maxSize);
    final shortLandscape = window.height < 500 && window.width > window.height;
    final titleLimit = shortLandscape ? (window.height * .08).clamp(28.0, 40.0) : 68.0;
    final textWidget = LayoutBuilder(
      builder: (context, constraints) => Container(
        constraints: const BoxConstraints(minHeight: 10),
        alignment: alignment,
        child: SelectableText(
          name,
          textAlign: textAlign,
          style: Theme.of(context).textTheme.headlineLarge?.copyWith(
            fontSize:
                (cinematic
                        ? (constraints.maxWidth * .112).clamp(32, 68)
                        : classic
                        ? (constraints.maxWidth * 0.11).clamp(28, 55)
                        : (constraints.maxWidth * 0.09).clamp(28, 48))
                    .clamp(28, titleLimit)
                    .toDouble(),
            letterSpacing: cinematic ? -.8 : null,
            color: cinematic ? Colors.white : null,
            fontWeight: classic ? null : FontWeight.w700,
            height: classic ? null : 1.16,
          ),
        ),
      ),
    );

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: window.width.clamp(0, maxSize)),
      child: Stack(
        children: [
          logo != null
              ? JmsImage(
                  image: logo,
                  disableBlur: true,
                  alignment: alignment,
                  // Only artwork needs a fixed height. A missing logo is still
                  // a complete title and should scroll with the details page.
                  stackFit: StackFit.passthrough,
                  frameBuilder: (context, child, frame, _) {
                    if (frame == null) return textWidget;
                    return Semantics(
                      image: true,
                      label: name,
                      child: SizedBox(width: double.infinity, height: logoHeight, child: child),
                    );
                  },
                  imageErrorBuilder: (context, object, stack) => textWidget,
                  placeHolder: textWidget,
                  fit: BoxFit.contain,
                )
              : textWidget,
          if (onTap != null) Positioned.fill(child: GestureDetector(onTap: onTap)),
        ],
      ),
    );
  }
}
