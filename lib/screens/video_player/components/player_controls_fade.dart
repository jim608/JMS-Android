import 'package:material_ui/material_ui.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/localization_helper.dart';

/// Keep drag state and focus nodes mounted. Riverpod pauses the controls'
/// subscriptions while muted, then supplies the latest progress on reveal.
/// The fade itself and the separate skip prompt stay outside TickerMode.
class PlayerControlsFade extends StatelessWidget {
  const PlayerControlsFade({required this.visible, required this.child, this.duration, super.key});

  final bool visible;
  final Duration? duration;
  final Widget child;

  @override
  Widget build(BuildContext context) => ExcludeFocus(
    excluding: !visible,
    child: IgnorePointer(
      ignoring: !visible,
      child: ExcludeSemantics(
        excluding: !visible,
        child: AnimatedOpacity(
          duration: duration ?? InterfaceMotion.of(context, quick: visible),
          curve: Curves.easeOutCubic,
          opacity: visible ? 1 : 0,
          child: TickerMode(enabled: visible, child: child),
        ),
      ),
    ),
  );
}

/// Keep the center of the picture available for tap-to-reveal as soon as
/// playback resumes, even if the button is still animating away.
class PlayerResumeButton extends StatelessWidget {
  const PlayerResumeButton({required this.visible, required this.onPressed, super.key});

  final bool visible;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => ExcludeFocus(
    excluding: !visible,
    child: IgnorePointer(
      ignoring: !visible,
      child: ExcludeSemantics(
        excluding: !visible,
        child: Align(
          alignment: Alignment.center,
          child: AnimatedScale(
            curve: Curves.easeOutCubic,
            scale: visible ? 1 : 0,
            duration: InterfaceMotion.of(context, quick: true),
            child: IconButton.outlined(
              onPressed: onPressed,
              isSelected: true,
              iconSize: 65,
              tooltip: context.localized.resumeVideo,
              icon: const Icon(IconsaxPlusBold.play),
            ),
          ),
        ),
      ),
    ),
  );
}
