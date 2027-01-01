import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/providers/update_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/shared/flat_button.dart';
import 'package:jms/screens/shared/user_icon.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/theme_extensions.dart';

class SettingsUserIcon extends ConsumerWidget {
  const SettingsUserIcon({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cinematic = ref.watch(adaptiveCinematicInterfaceProvider);
    final size = cinematic ? 16.0 : 24.0;
    final radius = cinematic ? 100.0 : 8.0;
    final user = ref.watch(userProvider);
    final hasNewUpdate = ref.watch(hasNewUpdateProvider);
    return Semantics(
      container: true,
      button: true,
      label: context.localized.settings,
      child: Tooltip(
        excludeFromSemantics: true,
        message: context.localized.settings,
        waitDuration: const Duration(seconds: 1),
        child: FlatButton(
          borderRadiusGeometry: cinematic ? BorderRadius.circular(radius) : null,
          onLongPress: () => context.router.push(const LockRoute()),
          onTap: () {
            if (AdaptiveLayout.layoutModeOf(context) == LayoutMode.single) {
              context.router.push(const SettingsRoute());
            } else {
              context.router.push(const ClientSettingsRoute());
            }
          },
          child: Stack(
            alignment: Alignment.bottomRight,
            children: [
              ExcludeSemantics(child: UserIcon(user: user, cornerRadius: radius)),
              if (hasNewUpdate)
                Transform.translate(
                  offset: Offset(size / 4, size / 4),
                  child: Container(
                    width: size,
                    height: size,
                    decoration: BoxDecoration(
                      color: context.colors.surface,
                      shape: BoxShape.circle,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: FittedBox(
                        child: Icon(
                          IconsaxPlusBold.information,
                          color: context.colors.primary,
                        ),
                      ),
                    ),
                  ),
                )
            ],
          ),
        ),
      ),
    );
  }
}
