import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/widgets/shared/jms_cinematic_style.dart';
import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/account_model.dart';
import 'package:jms/models/login_screen_model.dart';
import 'package:jms/providers/auth_provider.dart';
import 'package:jms/screens/login/login_edit_user.dart';
import 'package:jms/screens/login/login_screen_credentials.dart';
import 'package:jms/screens/login/login_user_grid.dart';
import 'package:jms/screens/shared/animated_fade_size.dart';
import 'package:jms/screens/shared/jms_logo.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/screens/shared/route_wrapper.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/deep_link_helper.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/widgets/keyboard/slide_in_keyboard.dart';
import 'package:jms/widgets/navigation_scaffold/components/adaptive_fab.dart';
import 'package:jms/widgets/navigation_scaffold/components/jms_app_bar.dart';

@RoutePage()
class LoginScreen extends ConsumerStatefulWidget {
  final String? authLink;
  const LoginScreen({@QueryParam() this.authLink, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginScreen> {
  bool editUsersMode = false;

  AuthLinkData? parsedAuthLink;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(authProvider.notifier).initModel();
      if (widget.authLink != null) {
        final data = AuthLinkData.parse(widget.authLink!);
        if (data != null) {
          initLink(data);
        } else {
          JmsSnack.show("Invalid auth link");
        }
      }
    });
  }

  Future<void> initLink(AuthLinkData value) async {
    parsedAuthLink = value;
    ref.read(authProvider.notifier).addNewUser();
  }

  @override
  Widget build(BuildContext context) {
    final cinematic = ref.watch(adaptiveCinematicInterfaceProvider) && Theme.brightnessOf(context) == Brightness.dark;
    final screen = ref.watch(authProvider.select((value) => value.screen));
    final accounts = ref.watch(authProvider.select((value) => value.accounts));
    final choosingUser = screen == LoginScreenType.users;
    return RouteWrapper(
      child: CustomKeyboardWrapper(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: cinematic
                ? const RadialGradient(
                    center: Alignment(.36, -.96),
                    radius: 1.32,
                    colors: [Color(0xFF164349), Color(0xFF112229), JmsCinematicStyle.canvasColor],
                    stops: [0, .46, 1],
                  )
                : null,
          ),
          child: Scaffold(
            backgroundColor: Colors.transparent,
            appBar: JmsAppBar(isDesktop: AdaptiveLayout.of(context).isDesktop),
            extendBodyBehindAppBar: true,
            bottomNavigationBar: choosingUser
                ? SafeArea(
                    top: false,
                    minimum: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      spacing: 16,
                      children: [
                        AdaptiveFab(
                          context: context,
                          key: const Key("new_user_button"),
                          heroTag: "new_user_button",
                          title: context.localized.jmsAddAccount,
                          child: const Icon(IconsaxPlusLinear.add_square),
                          onPressed: () => ref.read(authProvider.notifier).addNewUser(),
                        ).normal,
                        if (accounts.isNotEmpty)
                          AdaptiveFab(
                            context: context,
                            key: const Key("edit_user_button"),
                            heroTag: "edit_user_button",
                            title: editUsersMode ? context.localized.cancel : context.localized.editUser,
                            backgroundColor: editUsersMode ? Theme.of(context).colorScheme.errorContainer : null,
                            child: const Icon(IconsaxPlusLinear.edit_2),
                            onPressed: () => setState(() => editUsersMode = !editUsersMode),
                          ).normal,
                      ],
                    ),
                  )
                : null,
            body: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: cinematic && !choosingUser ? 560 : 1000),
                child: ListView(
                  shrinkWrap: true,
                  padding: MediaQuery.paddingOf(
                    context,
                  ).copyWith(bottom: choosingUser ? 0 : null).add(const EdgeInsets.all(16)),
                  children: [
                    JmsLogo(
                      title: choosingUser
                          ? (editUsersMode ? context.localized.editUser : context.localized.jmsChooseAccount)
                          : null,
                    ),
                    const SizedBox(height: 24),
                    Container(
                      decoration: cinematic && !choosingUser ? JmsCinematicStyle.surface(context, radius: 28) : null,
                      padding: cinematic && !choosingUser
                          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 20)
                          : null,
                      child: AnimatedFadeSize(
                        child: switch (screen) {
                          LoginScreenType.login ||
                          LoginScreenType.code => LoginScreenCredentials(authLinkData: parsedAuthLink),
                          _ => LoginUserGrid(
                            users: accounts,
                            onReorder: (from, to) => ref.read(authProvider.notifier).reOrderUsers(from, to),
                            editMode: editUsersMode,
                            onPressed: (user) => tapLoggedInAccount(context, user, ref),
                            onLongPress: (user) => openUserEditDialogue(context, user),
                          ),
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void openUserEditDialogue(BuildContext context, AccountModel user) {
    showDialog(
      context: context,
      builder: (context) => LoginEditUser(
        user: user,
        onTapServer: (value) {
          ref.read(authProvider.notifier).setServer(value);
          Navigator.of(context).pop();
        },
      ),
    );
  }
}
