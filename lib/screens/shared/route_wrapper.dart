import 'package:material_ui/material_ui.dart';

import 'package:jms/models/settings/client_settings_model.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/screens/shared/global_hotkeys.dart';

class RouteWrapper extends StatelessWidget {
  final Widget child;
  const RouteWrapper({
    required this.child,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return NotificationManagerInitializer(
      child: GlobalHotkeys(
        child: child,
        enabledHotkeys: {
          GlobalHotKeys.closeWindow,
          GlobalHotKeys.exit,
        },
      ),
    );
  }
}
