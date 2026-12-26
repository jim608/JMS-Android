import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/bootstrap/startup_settings.dart';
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_restore());
    });
  }

  Future<void> _restore() async {
    final ready = StartupSettings.of(context);
    if (ready != null) await ready;
    if (!mounted) return;
    final shared = ref.read(sharedUtilityProvider);
    try {
      await shared.migrateJmsSeerrAccounts();
    } catch (error) {
      debugPrint('Seerr source migration will retry: ${error.runtimeType}');
    }
    if (!mounted) return;
    final saved = shared.getActiveAccount();
    ref.read(userProvider.notifier).updateUser(saved);
    if (saved == null || ref.read(argumentsStateProvider).newWindow) {
      callBackOrNavigate(false);
      return;
    }

    await ensureLocalNetworkPermissions([saved.credentials.url], context);
    if (!mounted) return;
    // A permission prompt may outlive the session which requested it.
    final active = ref.read(userProvider);
    if (saved.authMethod != Authentication.autoLogin ||
        active == null ||
        active.authMethod != Authentication.autoLogin ||
        !active.sameIdentity(saved) ||
        active.credentials.url != saved.credentials.url ||
        active.credentials.token != saved.credentials.token) {
      callBackOrNavigate(false);
      return;
    }
    unawaited(ref.read(authProvider.notifier).restoreSeerrSession(saved));
    callBackOrNavigate(true);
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
      if (mounted) context.router.maybePop(loggedIn);
    }
  }

  @override
  Widget build(BuildContext context) {
    return const RouteWrapper(
      child: Scaffold(
        body: Center(child: FractionallySizedBox(heightFactor: 0.4, child: JmsLogo())),
      ),
    );
  }
}
