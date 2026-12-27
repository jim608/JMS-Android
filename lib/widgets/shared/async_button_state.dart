import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/screens/shared/animated_fade_size.dart';
import 'package:jms/util/interface_motion.dart';

/// Disable both gestures immediately, even before Flutter paints the busy state.
mixin AsyncButtonState<T extends StatefulWidget> on State<T> {
  bool loading = false;

  VoidCallback? action(FutureOr<dynamic> Function()? callback) {
    if (loading || callback == null) return null;
    return () async {
      if (!mounted || loading) return;
      setState(() => loading = true);
      try {
        await callback();
      } catch (_) {
        if (!mounted || ModalRoute.isCurrentOf(context) == false) return;
        final text = Localizations.of<AppLocalizations>(context, AppLocalizations)?.somethingWentWrong;
        if (text != null) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));
      } finally {
        if (mounted) setState(() => loading = false);
      }
    };
  }

  Widget content(Widget ready, Color? color) {
    return AnimatedFadeSize(
      duration: InterfaceMotion.transition,
      child: !loading
          ? ready
          : Semantics(
              liveRegion: true,
              label: Localizations.of<AppLocalizations>(context, AppLocalizations)?.loading,
              child: Opacity(
                opacity: .75,
                child: SizedBox.square(
                  dimension: 24,
                  child: MediaQuery.disableAnimationsOf(context)
                      ? Icon(Icons.hourglass_top, color: color)
                      : CircularProgressIndicator(strokeCap: StrokeCap.round, color: color),
                ),
              ),
            ),
    );
  }
}
