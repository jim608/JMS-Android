import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/models/account_model.dart';
import 'package:jms/providers/arguments_provider.dart';
import 'package:jms/providers/auth_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/shared/jms_logo.dart';
import 'package:jms/screens/shared/route_wrapper.dart';
import 'package:jms/services/local_network_permission.dart';

@RoutePage()
class SplashScreen extends ConsumerStatefulWidget {
  final Function(bool loggedIn)? loggedIn;
  const SplashScreen({this.loggedIn, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((value) async {
      await Future.delayed(const Duration(milliseconds: 500));
      final shared = ref.read(sharedUtilityProvider);
      try {
        await shared.migrateJmsSeerrAccounts();
      } catch (error) {
        debugPrint('Seerr source migration will retry: ${error.runtimeType}');
      }
      final AccountModel? lastUsedAccount = shared.getActiveAccount();
      ref.read(userProvider.notifier).updateUser(lastUsedAccount);

      if (context.mounted) {
        if (lastUsedAccount == null || ref.read(argumentsStateProvider).newWindow == true) {
          callBackOrNavigate(false);
        } else {
          !await ensureLocalNetworkPermissions(
            [lastUsedAccount.credentials.url],
            context,
          );

          switch (lastUsedAccount.authMethod) {
            case Authentication.autoLogin:
              if (!mounted) return;
              unawaited(ref.read(authProvider.notifier).restoreSeerrSession(lastUsedAccount));
              callBackOrNavigate(true);
              break;
            case Authentication.biometrics:
            case Authentication.none:
            case Authentication.passcode:
            case Authentication.pattern:
              callBackOrNavigate(false);
              break;
          }
        }
      }
    });
  }

  void callBackOrNavigate(bool loggedIn) {
    if (widget.loggedIn == null) {
      if (loggedIn) {
        context.router.replace(const DashboardRoute());
      } else {
        context.router.replace(LoginRoute());
      }
    } else {
      widget.loggedIn?.call(loggedIn);
      context.router.maybePop(loggedIn);
    }
  }

  @override
  Widget build(BuildContext context) {
    return const RouteWrapper(
      child: Scaffold(
        body: Center(
          child: FractionallySizedBox(
            heightFactor: 0.4,
            child: JmsLogo(),
          ),
        ),
      ),
    );
  }
}
