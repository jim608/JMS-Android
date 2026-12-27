import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/bootstrap/app_bootstrap.dart';
import 'package:jms/bootstrap/platform/platform_app_wrapper.dart';
import 'package:jms/bootstrap/startup_settings.dart';
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/util/locale_resolver.dart';
import 'package:jms/util/jms_smooth_scroll.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/providers/android_diagnostics_bridge.dart';
import 'package:jms/providers/arguments_provider.dart';
import 'package:jms/providers/crash_log_provider.dart';
import 'package:jms/providers/deep_link_provider.dart';
import 'package:jms/providers/diagnostics_provider.dart';
import 'package:jms/providers/jms_entry_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/update_provider.dart';
import 'package:jms/routes/auto_router.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/application_info.dart';
import 'package:jms/util/deep_link_helper.dart';
import 'package:jms/util/diagnostic_navigation.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/popup_back_gesture.dart';
import 'package:jms/widgets/media_query_scaler.dart';
import 'package:jms/widgets/pip_lifecycle_controller.dart';
import 'package:jms/widgets/shared/adaptive_color.dart';
import 'package:jms/widgets/shared/controller_navigation.dart';

void main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  final bootstrap = await bootstrapApplication(args);

  runApp(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        diagnosticSinkProvider.overrideWith((ref) => ref.watch(diagnosticsProvider.notifier)),
        ...startupPreferences(bootstrap.sharedPreferences),
        applicationInfoProvider
            .overrideWith((ref) => bootstrap.applicationInfo),
        crashLogProvider.overrideWith((ref) => bootstrap.crashProvider),
        argumentsStateProvider.overrideWith((ref) => bootstrap.argumentsModel),
        syncProvider.overrideWith(
            (ref) => SyncNotifier(ref, bootstrap.applicationDirectory)),
      ],
      child: AdaptiveLayoutBuilder(
        child: (context) => const Main(),
      ),
    ),
  );
}

class Main extends ConsumerWidget {
  const Main({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Keep the diagnostics service alive without rebuilding the router on each settings change.
    ref.watch(diagnosticsProvider.notifier);
    ref.watch(jmsEntrySettingsProvider);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      ref.watch(androidDiagnosticsBridgeProvider);
    }
    if (!kIsWeb) ref.watch(updateProvider.select((value) => value.ready));
    return PlatformAppWrapper(
      builder: (context, autoRouter) {
        return _JmsApp(
          autoRouter: autoRouter,
        );
      },
    );
  }
}

class _JmsApp extends ConsumerWidget {
  const _JmsApp({
    required this.autoRouter,
  });

  final AutoRouter autoRouter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode =
        ref.watch(clientSettingsProvider.select((value) => value.themeMode));
    final amoledBlack =
        ref.watch(clientSettingsProvider.select((value) => value.amoledBlack));
    final mouseDrag = ref.watch(
        clientSettingsProvider.select((value) => value.mouseDragSupport));
    final locale = ref.watch(clientSettingsProvider.select((value) => value.selectedLocale));
    final leanBack = ref.watch(argumentsStateProvider.select((value) => value.leanBackMode));
    const scrollBehaviour = MaterialScrollBehavior();

    return AdaptiveColor(
      child: (darkTheme, lightTheme) {
        final language = locale ?? WidgetsBinding.instance.platformDispatcher.locale;
        return MaterialApp.router(
          title: "JMS",
          theme: lightTheme,
          scrollBehavior: scrollBehaviour.copyWith(
            dragDevices: {
              ...scrollBehaviour.dragDevices,
              mouseDrag ? PointerDeviceKind.mouse : null,
            }.nonNulls.toSet(),
          ),
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: language,
          localeResolutionCallback: resolveSupportedLocale,
          builder: (context, child) => Listener(
            onPointerSignal: (event) => JmsWheelInputObserver.observe(
              event,
              enabled: !MediaQuery.disableAnimationsOf(context),
            ),
            child: MediaQueryScaler(
              child: LocalizationContextWrapper(
                child: ControllerNavigation(
                  onBack: () {
                    autoRouter.maybePopTop();
                  },
                  child: PipLifecycleController(child: child ?? Container()),
                ),
                currentLocale: language,
              ),
              enable: leanBack,
            ),
          ),
          debugShowCheckedModeBanner: false,
          darkTheme: !amoledBlack
              ? darkTheme
              : darkTheme.copyWith(
                  scaffoldBackgroundColor: Colors.black,
                  cardColor: Colors.black,
                  canvasColor: Colors.black,
                  colorScheme: darkTheme.colorScheme.copyWith(
                    surface: Colors.black,
                    surfaceContainerHighest: Colors.black,
                    surfaceContainerLow: Colors.black,
                  ),
                ),
          themeMode: themeMode,
          routerConfig: autoRouter.config(
            deepLinkBuilder: (link) => deepLinkBuilder(
              link.uri,
              initial: link.initial,
              onScoped: ref.read(argumentsStateProvider).newWindow ? null : ref.read(deepLinkProvider.notifier).handle,
            ),
            navigatorObservers: () => [
              DiagnosticNavigationObserver(ref.read(diagnosticsProvider)),
              PopupBackGestureObserver(),
              ControllerFocusObserver(
                  enabled: () => context.mounted &&
                      context.getInheritedWidgetOfExactType<AdaptiveLayout>()?.data.controllerMode == true),
            ],
          ),
        );
      },
    );
  }
}
