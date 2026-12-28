import 'dart:async';
import 'dart:developer';

import 'package:material_ui/material_ui.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:jms/models/account_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/auth_provider.dart';
import 'package:jms/providers/jms_entry_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/login/lock_screen.dart';
import 'package:jms/screens/login/login_code_dialog.dart';
import 'package:jms/screens/login/login_user_grid.dart';
import 'package:jms/screens/login/widgets/advanced_login_options_dialog.dart';
import 'package:jms/screens/login/widgets/connect_link_dialog.dart';
import 'package:jms/screens/login/widgets/discover_servers_widget.dart';
import 'package:jms/screens/shared/animated_fade_size.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/screens/shared/outlined_text_field.dart';
import 'package:jms/screens/shared/passcode_input.dart';
import 'package:jms/screens/settings/widgets/jms_entry_config_tile.dart';
import 'package:jms/screens/seerr/seerr_support_text.dart';
import 'package:jms/services/local_network_permission.dart';
import 'package:jms/util/auth_service.dart';
import 'package:jms/util/deep_link_helper.dart';
import 'package:jms/util/interface_motion.dart';
import 'package:jms/util/jms_config.dart';
import 'package:jms/seerr/seerr_source.dart';
import 'package:jms/util/localization_helper.dart';

class LoginScreenCredentials extends ConsumerStatefulWidget {
  final AuthLinkData? authLinkData;
  const LoginScreenCredentials({
    this.authLinkData,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() =>
      _LoginScreenCredentialsState();
}

class _LoginScreenCredentialsState
    extends ConsumerState<LoginScreenCredentials> {
  TextEditingController serverTextController = TextEditingController(text: '');
  TextEditingController usernameController = TextEditingController();
  TextEditingController passwordController = TextEditingController();
  final FocusNode focusNode = FocusNode();

  bool loggingIn = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!ref.read(jmsHostedWebProvider) && widget.authLinkData != null) {
        loginUsingAuthLink(widget.authLinkData!);
      }
    });
  }

  Future<void> loginUsingAuthLink(AuthLinkData link) async {
    final pendingLink = link;
    serverTextController.text = pendingLink.serverUrl;
    usernameController.text = pendingLink.userName;
    passwordController.text = pendingLink.password ?? "";
    ref.read(authProvider.notifier).setServer(pendingLink.serverUrl);
    try {
      if (passwordController.text.isNotEmpty) {
        setState(() {
          loggingIn = true;
        });
        await loginUsingCredentials();
      } else {
        focusNode.requestFocus();
      }
    } catch (e) {
      log("Error during auto-login with auth link: ${e.runtimeType}");
      JmsSnack.show(context.localized.error);
    } finally {
      setState(() {
        loggingIn = false;
      });
    }
  }

  @override
  void dispose() {
    serverTextController.dispose();
    usernameController.dispose();
    passwordController.dispose();
    focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hostedWeb = ref.watch(jmsHostedWebProvider);
    final linkedSource = normalizeConfiguredSeerrSource(
            ref.watch(authProvider.select((value) => value.tempSeerrUrl))) ??
        normalizeConfiguredSeerrSource(JmsConfig.seerrBaseUrl) ??
        normalizeConfiguredSeerrSource(jmsSeerrSource);
    final linkedUri = Uri.tryParse(linkedSource ?? '');
    final existingUsers =
        ref.watch(authProvider.select((value) => value.accounts));
    final otherCredentials = existingUsers.map((e) => e.credentials).toList();
    final serverCredentials =
        ref.watch(authProvider.select((value) => value.serverLoginModel));
    final users = serverCredentials?.accounts ?? [];
    final provider = ref.read(authProvider.notifier);
    final loading = ref.watch(authProvider.select((value) => value.loading));
    final hasBaseUrl =
        ref.watch(authProvider.select((value) => value.hasBaseUrl));
    final urlError =
        ref.watch(authProvider.select((value) => value.errorMessage));
    final hasQuickConnect = ref.watch(authProvider
        .select((value) => value.serverLoginModel?.hasQuickConnect ?? false));

    ref.listen(
      authProvider.select((value) => value.serverLoginModel),
      (previous, next) {
        if (next?.tempCredentials.url.isNotEmpty == true) {
          serverTextController.text =
              provider.entryInput ?? next?.tempCredentials.url ?? "";
        }
      },
    );

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      spacing: 16,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.start,
          spacing: 8,
          children: [
            if (!hostedWeb || existingUsers.isNotEmpty)
              SizedBox.square(
                dimension: kMinInteractiveDimension,
                child: IconButton.filledTonal(
                  onPressed: () => provider.goUserSelect(),
                  icon: const Icon(
                    IconsaxPlusLinear.arrow_left_2,
                  ),
                ),
              ),
            if (!hostedWeb && !hasBaseUrl)
              Expanded(
                child: OutlinedTextField(
                  controller: serverTextController,
                  onSubmitted: (value) => provider.setServer(value),
                  autoFillHints: const [AutofillHints.url],
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  textInputAction: TextInputAction.go,
                  label: context.localized.server,
                ),
              ),
            SizedBox.square(
              dimension: kMinInteractiveDimension,
              child: Tooltip(
                message: context.localized.retrievePublicListOfUsers,
                waitDuration: const Duration(seconds: 1),
                child: IconButton.filled(
                  onPressed: loading
                      ? null
                      : () => provider.setServer(serverTextController.text),
                  icon: const Icon(
                    IconsaxPlusLinear.refresh,
                  ),
                ),
              ),
            ),
          ],
        ),
        if (provider.entryResolution?.isSuccess == false || urlError != null)
          Semantics(
            liveRegion: true,
            child: Text(
              hostedWeb
                  ? seerrText(context,
                      "Unable to load this website's services or connect to the server. Retry or contact the administrator.",
                      '無法讀取此網站的服務設定或連線到伺服器，請重試或聯絡管理員。')
                  : provider.entryResolution?.isSuccess == false
                  ? jmsEntryErrorText(context, provider.entryResolution?.error)
                  : urlError!,
              key: const Key('jms-entry-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (provider.pendingEntryChange != null)
          FilledButton(
            key: const Key('jms-entry-confirm-change'),
            onPressed: loading
                ? null
                : () async {
                    final pending = provider.pendingEntryChange;
                    if (pending != null &&
                        await confirmJmsEntryServices(context, pending.config!,
                            newJellyfin: true)) {
                      await provider.confirmEntryChange(expected: pending);
                    }
                  },
            child:
                Text(seerrText(context, 'Review service changes', '查看並確認服務變更')),
          ),
        if ((hostedWeb || provider.entryInput != null) &&
            provider.pendingEntryChange == null &&
            (provider.entryResolution?.isSuccess == false || urlError != null))
          Wrap(spacing: 8, children: [
            TextButton(
                key: const Key('jms-entry-retry'),
                onPressed: loading
                    ? null
                    : () => provider.setServer(serverTextController.text),
                child: Text(seerrText(context, 'Retry', '重試'))),
            if (!hostedWeb)
              TextButton(
                key: const Key('jms-entry-direct'),
                onPressed: loading
                    ? null
                    : () => provider.setServer(serverTextController.text,
                        forceDirect: true),
                child: Text(seerrText(
                    context, 'Connect directly to Jellyfin', '直接連線 Jellyfin'))),
          ]),
        if (provider.entryResolution?.fromCache == true)
          Text(seerrText(
              context,
              'Using the last valid entry configuration. You can retry the entry.',
              '入口暫時無法讀取，已使用上次有效設定；可重新讀取。')),
        if (hostedWeb && loading && serverCredentials == null)
          const CircularProgressIndicator(),
        if (serverCredentials == null && !hostedWeb)
          Column(
            mainAxisSize: MainAxisSize.max,
            children: [
              DiscoverServersWidget(
                serverCredentials: otherCredentials,
                onPressed: (info) => provider.setServer(info.address),
              ),
              FilledButton(
                onPressed: () {
                  showConnectLinkDialog(
                    context,
                    (link) => loginUsingAuthLink(link),
                  );
                },
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(child: Text(context.localized.connectWithAuthLink, textAlign: TextAlign.center)),
                    const SizedBox(width: 8),
                    const Icon(IconsaxPlusBold.link_square),
                  ],
                ),
              ),
            ],
          )
        else if (serverCredentials != null) ...[
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            spacing: 16,
            children: [
              if (loading || users.isNotEmpty)
                AnimatedFadeSize(
                  duration: InterfaceMotion.of(context),
                  child: loading
                      ? MediaQuery.disableAnimationsOf(context)
                          ? const Icon(Icons.hourglass_empty)
                          : const CircularProgressIndicator(strokeCap: StrokeCap.round)
                      : LoginUserGrid(
                          users: users,
                          onPressed: (value) {
                            usernameController.text = value.name;
                            passwordController.text = "";
                            focusNode.requestFocus();
                            setState(() {});
                          },
                        ),
                ),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  Flexible(
                    child: AutofillGroup(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 8,
                        children: [
                          Flexible(
                            child: OutlinedTextField(
                              controller: usernameController,
                              autoFillHints: const [AutofillHints.username],
                              textInputAction: TextInputAction.next,
                              autocorrect: false,
                              onChanged: (value) => setState(() {}),
                              label: context.localized.userName,
                            ),
                          ),
                          Flexible(
                            child: OutlinedTextField(
                              controller: passwordController,
                              autoFillHints: const [AutofillHints.password],
                              keyboardType: TextInputType.visiblePassword,
                              focusNode: focusNode,
                              autocorrect: false,
                              textInputAction: TextInputAction.send,
                              onSubmitted: (value) =>
                                  enterCredentialsTryLogin?.call(),
                              onChanged: (value) => setState(() {}),
                              label: context.localized.password,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Divider(
                    indent: 32,
                    endIndent: 32,
                  ),
                  if (linkedUri?.hasAuthority == true)
                    Text(
                      Localizations.localeOf(context).languageCode == 'zh'
                          ? '此登入同時連接 Jellyfin 媒體庫與點片服務（${linkedUri!.host}）。僅在確認服務綁定後驗證本人，不保存密碼。'
                          : 'This login also connects the request service (${linkedUri!.host}). Your identity is verified after checking the server binding. Your password is not saved.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        child: FilledButton(
                          onPressed: enterCredentialsTryLogin,
                          child: loggingIn
                              ? SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .inversePrimary,
                                      strokeCap: StrokeCap.round),
                                )
                              : Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(child: Text(context.localized.login, textAlign: TextAlign.center)),
                                    const SizedBox(width: 8),
                                    const Icon(IconsaxPlusBold.send_1),
                                  ],
                                ),
                        ),
                      ),
                      if (!hostedWeb && JmsConfig.seerrBaseUrl?.isNotEmpty != true)
                        IconButton.filledTonal(
                          onPressed: () async {
                            final tempSeerrUrl = ref.read(authProvider
                                .select((value) => value.tempSeerrUrl));
                            final result = await showAdvancedLoginOptionsDialog(
                              context,
                              initialSeerrUrl: tempSeerrUrl,
                            );
                            if (result != null) {
                              ref
                                  .read(authProvider.notifier)
                                  .setTempSeerrUrl(result);
                            }
                          },
                          icon: const Icon(IconsaxPlusLinear.setting_3),
                        ),
                    ],
                  ),
                  if (hasQuickConnect)
                    FilledButton(
                      onPressed: () async {
                        final result = await ref
                            .read(jellyApiProvider)
                            .quickConnectInitiate();
                        if (result.body != null) {
                          await openLoginCodeDialog(
                            context,
                            quickConnectInfo: result.body!,
                            onAuthenticated: (context, secret) async {
                              context.pop();
                              if (secret.isNotEmpty) {
                                await loginUsingSecret(secret);
                              }
                            },
                          );
                        } else {
                          JmsSnack.show(
                              context.localized.quickConnectPostFailed,
                              context: context);
                        }
                      },
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(child: Text(context.localized.quickConnectLoginUsingCode, textAlign: TextAlign.center)),
                          const SizedBox(width: 8),
                          const Icon(IconsaxPlusBold.scan_barcode),
                        ],
                      ),
                    ),
                ],
              ),
              if (serverCredentials.serverMessage?.isEmpty == false) ...[
                const Divider(),
                SelectableText(
                  serverCredentials.serverMessage ?? "",
                  style: Theme.of(context).textTheme.bodyLarge,
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Future<void> Function()? get enterCredentialsTryLogin =>
      emptyFields() ? null : () => loginUsingCredentials();

  Future<void> loginUsingCredentials() async {
    setState(() {
      loggingIn = true;
    });

    final response = await ref.read(authProvider.notifier).authenticateByName(
          usernameController.text,
          passwordController.text,
        );
    if (!mounted) return;

    if (response?.isSuccessful == false) {
      JmsSnack.show(
          "(${response?.base.statusCode}) ${response?.base.reasonPhrase ?? context.localized.somethingWentWrongPasswordCheck}",
          context: context);
      setState(() {
        loggingIn = false;
      });
      return;
    }

    if (response?.body == null) {
      JmsSnack.show(context.localized.unableToConnectHost, context: context);
      setState(() {
        loggingIn = false;
      });
      return;
    }

    passwordController.clear();
    await loggedInGoToHome(context, ref);
  }

  Future<void> loginUsingSecret(String secret) async {
    setState(() {
      loggingIn = true;
    });
    final response = await JmsSnack.showResponse(
      ref.read(authProvider.notifier).authenticateUsingSecret(secret),
    );
    if (!mounted) return;
    if (response.isSuccess && context.mounted) {
      loggedInGoToHome(context, ref);
    }
    setState(() {
      loggingIn = false;
    });
  }

  bool emptyFields() => usernameController.text.isEmpty;
}

Future<void> loggedInGoToHome(BuildContext context, WidgetRef ref) async {
  ref.read(lockScreenActiveProvider.notifier).update((state) => false);
  if (context.mounted) await context.router.replaceAll([const DashboardRoute()]);
}

Future<void> tapLoggedInAccount(
  BuildContext context,
  AccountModel user,
  WidgetRef ref, {
  PageRouteInfo? redirect,
  int? Function()? session,
}) async {
  // A deep link remains valid only while the selected account still exists
  // and no other login, logout or lock occurred during the current step.
  bool valid(int? revision) => context.mounted && (session == null || revision != null && session() == revision);
  final original = session?.call();
  if (!valid(original)) return;
  final verified = switch (user.authMethod) {
    Authentication.autoLogin || Authentication.none => true,
    Authentication.biometrics => await AuthService.authenticateUser(context, user),
    Authentication.passcode || Authentication.pattern => await verifyLocalCode(context, user),
  };
  if (!verified || !valid(original)) return;

  // Save and recheck before clearing a still-usable login. The selected
  // account may have disappeared while the preference store was busy.
  final previous = ref.read(userProvider);
  final updated = user.copyWith(lastUsed: DateTime.now());
  await ref.read(sharedUtilityProvider).updateAccountInfo(updated);
  if (!valid(original)) return;
  final beforeSwitch = ref.read(userProvider);
  if (beforeSwitch?.id != previous?.id || beforeSwitch?.credentials != previous?.credentials) return;

  // switchUser retires the previous identity synchronously.
  final clearing = ref.read(authProvider.notifier).switchUser();
  final cleared = session?.call();
  await clearing;
  if (!valid(cleared) || ref.read(userProvider) != null) return;
  ref.read(userProvider.notifier).updateUser(updated);
  final active = session?.call();
  if (!valid(active)) return;
  await ensureLocalNetworkPermissions([user.credentials.url], context);
  bool owner() {
    if (!valid(active)) return false;
    final current = ref.read(userProvider);
    return current?.id == user.id && current?.credentials == user.credentials;
  }

  if (!owner()) return;
  unawaited(ref.read(authProvider.notifier).restoreSeerrSession(user));
  await loggedInGoToHome(context, ref);
  if (redirect != null && owner() && !ref.read(lockScreenActiveProvider)) {
    await context.router.push(redirect);
  }
}
