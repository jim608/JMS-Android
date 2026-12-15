import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:fladder/models/account_model.dart';
import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:fladder/providers/api_provider.dart';
import 'package:fladder/providers/jms_entry_provider.dart';
import 'package:fladder/providers/seerr_api_provider.dart';
import 'package:fladder/providers/seerr_service_provider.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/seerr/seerr_connection.dart';
import 'package:fladder/seerr/seerr_diagnostic.dart';
import 'package:fladder/seerr/seerr_session_store.dart';
import 'package:fladder/util/fladder_config.dart';

final seerrJellyfinLinkFactoryProvider =
    Provider<JellyfinOpenApi Function(AccountModel, {bool anonymous})>((ref) =>
        (account, {anonymous = false}) => createJellyfinApiForAccount(
            ref,
            account.credentials.url,
            anonymous ? {} : account.credentials.header(ref),
            privateLink: true));

final seerrQuickConnectCapabilityProvider = Provider<bool>((ref) => false);

final seerrLinkProvider = StateNotifierProvider<SeerrLink, String>((ref) {
  ref.watch(userProvider.select((account) => (
        account?.credentials,
        account?.id,
        account?.seerrCredentials?.serverUrl,
        account?.seerrCredentials?.linkedServerId
      )));
  return SeerrLink(ref);
});

class SeerrLink extends StateNotifier<String> {
  SeerrLink(this.ref) : super('needs_auth');
  final Ref ref;
  Future<void>? _pending;
  bool _pendingHasPassword = false;
  bool _pendingQuickConnect = false;
  String? _quickConnectUnavailableFor;
  int? _quickConnectFallbackHttp;
  DateTime? _checked;
  bool _active = true;

  @override
  void dispose() {
    _active = false;
    super.dispose();
  }

  bool current(AccountModel account) {
    if (!_active) return false;
    final user = ref.read(userProvider);
    return user != null &&
        user.sameIdentity(account) &&
        user.credentials == account.credentials &&
        user.seerrCredentials?.serverUrl ==
            account.seerrCredentials?.serverUrl &&
        user.seerrCredentials?.linkedServerId == account.credentials.serverId;
  }

  Future<void> ensure(
      {String? username,
      String? password,
      bool manual = false,
      bool requireServerProof = false,
      bool allowQuickConnect = false,
      bool? jellyfinAuthSuccess}) {
    if (_pending != null) {
      if (!_pendingHasPassword && (password != null || (allowQuickConnect && !_pendingQuickConnect))) {
        return _pending!.then((_) async {
          if (!_active || state != 'needs_auth') return;
          await ensure(
              username: username,
              password: password,
              manual: true,
              requireServerProof: requireServerProof,
              allowQuickConnect: allowQuickConnect,
              jellyfinAuthSuccess: jellyfinAuthSuccess);
        });
      }
      return _pending!;
    }
    if (!manual &&
        _checked != null &&
        DateTime.now().difference(_checked!) < const Duration(minutes: 5) &&
        (password == null ||
            !{'needs_auth', 'session_missing', 'session_expired'}
                .contains(state))) {
      return Future.value();
    }
    _pendingHasPassword = password != null;
    _pendingQuickConnect = allowQuickConnect;
    _pending =
        _connect(username, password, requireServerProof, jellyfinAuthSuccess, allowQuickConnect)
            .whenComplete(() {
      _pending = null;
      _pendingHasPassword = false;
      _pendingQuickConnect = false;
    });
    return _pending!;
  }

  Future<void> _connect(String? username, String? password,
      bool requireServerProof, bool? jellyfinAuthSuccess, bool allowQuickConnect) async {
    final account = ref.read(userProvider);
    if (account == null ||
        account.seerrCredentials?.serverUrl.isNotEmpty != true ||
        account.seerrCredentials?.linkedServerId !=
            account.credentials.serverId ||
        account.credentials.serverId.isEmpty) {
      state = 'binding_required';
      return;
    }
    // A same-account refresh keeps the last verified connection unobtrusive.
    // Any failed identity check below still replaces it with the failure state.
    if (state != 'connected') state = 'connecting';
    _checked = DateTime.now();
    ref.read(seerrDiagnosticProvider.notifier).state = null;
    bool seerrAuthAttempted = false;
    int? seerrAuthHttp;
    bool? cookieReceived;
    bool? cookieStored;
    bool cookieRestored = false;
    bool cookieAttached = false;
    bool recoveryAttempted = false;
    int? identityCheckHttp;
    bool? identityMatched;
    final continuingQuickConnect = password != null &&
        _quickConnectUnavailableFor == SeerrSessionStore.key(account) &&
        _quickConnectFallbackHttp != null;
    bool quickConnectAttempted = continuingQuickConnect;
    int? quickConnectHttp =
        continuingQuickConnect ? _quickConnectFallbackHttp : null;
    bool passwordFallbackAttempted = false;
    int? jellyfinAuthHttp;
    bool? loginResponseJson;
    bool? cookieAccepted;

    void authResponse(
        int status, bool? received, bool? accepted, bool? responseJson) {
      seerrAuthHttp = status;
      jellyfinAuthHttp = status;
      cookieReceived = received;
      cookieAccepted = accepted;
      cookieStored = kIsWeb ? null : false;
      loginResponseJson = responseJson;
    }

    void report(String reason) {
      final previous = ref.read(seerrDiagnosticProvider);
      final identityFailure = previous?.stage == 'identity_check';
      final jellyfinLoginFailure = previous?.stage == 'jellyfin_login';
      final invalidIdentitySession = identityFailure &&
          {'session_missing', 'session_expired', 'identity_mismatch'}
              .contains(reason);
      final diagnostic = previous ??
          SeerrDiagnostic(
              stage: quickConnectAttempted
                  ? 'quickconnect'
                  : seerrAuthAttempted
                      ? 'jellyfin_login'
                      : 'session_restore',
              method: seerrAuthAttempted ? 'POST' : 'GET',
              path: quickConnectAttempted
                  ? '/api/v1/auth/jellyfin/quickconnect/initiate'
                  : seerrAuthAttempted
                      ? '/api/v1/auth/jellyfin'
                      : '/api/v1/auth/me',
              status: seerrAuthHttp,
              contentType:
                  seerrAuthHttp == null ? 'unknown' : 'application/json',
              redirected: false,
              jsonResponse: seerrAuthHttp != null,
              hasCookie: cookieAttached,
              reason: reason);
      ref.read(seerrDiagnosticProvider.notifier).state = diagnostic.copyWith(
          reason: reason,
          jellyfinAuthSuccess: jellyfinAuthSuccess,
          seerrAuthAttempted: seerrAuthAttempted,
          seerrAuthHttp: seerrAuthHttp ??
              (jellyfinLoginFailure || previous?.stage == 'quickconnect'
                  ? previous?.status
                  : null),
          sessionCookieReceived: cookieReceived,
          sessionCookieStored: invalidIdentitySession ? false : cookieStored,
          sessionCookieRestored: cookieRestored,
          sessionCookieAttached:
              identityFailure ? previous?.hasCookie : cookieAttached,
          identityCheckHttp:
              identityCheckHttp ?? (identityFailure ? previous?.status : null),
          identityMatched:
              identityMatched ?? (reason == 'identity_mismatch' ? false : null),
          recoveryAttempted: recoveryAttempted,
          quickConnectAttempted: quickConnectAttempted,
          quickConnectHttp: quickConnectHttp,
          passwordFallbackAttempted: passwordFallbackAttempted,
          jellyfinAuthHttp: jellyfinAuthHttp ??
              (jellyfinLoginFailure ? previous?.status : null),
          loginResponseJson: loginResponseJson ??
              (jellyfinLoginFailure ? previous?.jsonResponse : null),
          sessionCookieAccepted:
              invalidIdentitySession ? false : cookieAccepted);
    }

    void connected() {
      ref.read(seerrDiagnosticProvider.notifier).state = SeerrDiagnostic(
          stage: 'ready',
          method: 'GET',
          path: '/api/v1/auth/me',
          status: 200,
          contentType: 'application/json',
          redirected: false,
          jsonResponse: true,
          hasCookie: true,
          reason: 'authenticated',
          jellyfinAuthSuccess: jellyfinAuthSuccess,
          seerrAuthAttempted: seerrAuthAttempted,
          seerrAuthHttp: seerrAuthHttp,
          sessionCookieReceived: cookieReceived,
          sessionCookieStored: !kIsWeb,
          sessionCookieRestored: cookieRestored,
          sessionCookieAttached: true,
          identityCheckHttp: 200,
          identityMatched: true,
          recoveryAttempted: recoveryAttempted,
          quickConnectAttempted: quickConnectAttempted,
          quickConnectHttp: quickConnectHttp,
          passwordFallbackAttempted: passwordFallbackAttempted,
          jellyfinAuthHttp: jellyfinAuthHttp,
          loginResponseJson: loginResponseJson,
          sessionCookieAccepted: cookieAccepted);
      state = 'connected';
    }

    // Keep the account-scoped client observed while this async link is active.
    final apiSubscription = ref.container.listen(seerrApiProvider, (_, _) {});
    try {
      final store = ref.read(seerrSessionStoreProvider);
      final meUri = seerrRequestUri(
          account.seerrCredentials!.serverUrl, Uri.parse('/api/v1/auth/me'));
      final stored = kIsWeb
          ? kBrowserManagedCookie
          : await store.readForRequest(account, meUri);
      if (!current(account)) return;
      var service = apiSubscription.read();
      if (stored?.isNotEmpty == true) {
        cookieRestored = true;
        cookieAttached = true;
        try {
          final verifiedCookie =
              await service.checkLinkedCookie(stored!, account.id);
          if (!current(account)) return;
          await ref
              .read(userProvider.notifier)
              .setSeerrSessionCookie(verifiedCookie, persist: false);
          if (current(account)) {
            identityCheckHttp = 200;
            identityMatched = true;
            connected();
          }
          return;
        } on SeerrFailure catch (failure) {
          if (!current(account)) return;
          if (!{'session_missing', 'session_expired', 'identity_mismatch'}
              .contains(failure.code)) {
            rethrow;
          }
          recoveryAttempted = true;
          await store.write(account, null);
          if (!current(account)) return;
          await ref
              .read(userProvider.notifier)
              .setSeerrSessionCookie('', persist: false);
          service = apiSubscription.read();
        }
      }
      final capabilities = await service.linkCapabilities();
      if (!current(account)) return;
      final advertised = capabilities['jellyfinExternalHost'];
      if (advertised != null && advertised is! String) {
        throw const SeerrFailure('binding_unverified');
      }
      var proofHost = advertised as String?;
      if ((requireServerProof || allowQuickConnect) && (proofHost == null || proofHost.isEmpty)) {
        // A same-origin reverse proxy may omit the external Jellyfin host.
        // Only an accepted pair on that exact HTTPS origin can substitute.
        // Never fall back when Seerr supplied a conflicting host.
        final media = seerrBaseUri(account.credentials.url);
        final serviceUrl = account.seerrCredentials!.serverUrl;
        final entry = ref.read(jmsEntrySettingsProvider).forAccount(account);
        final paired = entry != null
            ? entry.config.seerrBaseUrl == serviceUrl
            : FladderConfig.baseUrl == account.credentials.url && FladderConfig.seerrBaseUrl == serviceUrl;
        if (!paired || media.scheme != 'https' || media.origin != meUri.origin) {
          throw const SeerrFailure('binding_unverified');
        }
        proofHost = media.toString();
      }
      if (proofHost != null && proofHost.isNotEmpty) {
        final publicUri = seerrBaseUri(proofHost);
        if (publicUri.scheme != 'https') {
          throw const SeerrFailure('binding_unverified');
        }
        final probeAccount = account.copyWith(
            credentials: account.credentials
                .copyWith(url: publicUri.toString(), token: ''));
        final probe = ref.read(seerrJellyfinLinkFactoryProvider)(probeAccount,
            anonymous: true);
        try {
          final identity = await seerrBounded(probe.systemInfoPublicGet());
          if (!current(account)) return;
          seerrCheckStatus(identity.statusCode);
          if (identity.body?.id?.replaceAll('-', '').toLowerCase() !=
              account.credentials.serverId.replaceAll('-', '').toLowerCase()) {
            throw const SeerrFailure('identity_mismatch');
          }
        } finally {
          probe.client.dispose();
        }
      }
      String? cookie;
      if (password != null) {
        if (!current(account)) return;
        if (username?.isNotEmpty != true) {
          throw const SeerrFailure('authentication_failed');
        }
        seerrAuthAttempted = true;
        passwordFallbackAttempted = continuingQuickConnect;
        _quickConnectFallbackHttp = null;
        cookie = await service.linkPassword(username!, password, account.id,
            onAuthResponse: authResponse);
      } else if ((allowQuickConnect || ref.read(seerrQuickConnectCapabilityProvider)) &&
          _quickConnectUnavailableFor != SeerrSessionStore.key(account)) {
        final jellyfin = ref.read(seerrJellyfinLinkFactoryProvider)(account);
        try {
          final server = await seerrBounded(jellyfin.systemInfoPublicGet());
          if (!current(account)) return;
          seerrCheckStatus(server.statusCode);
          if (server.body?.id?.replaceAll('-', '').toLowerCase() !=
              account.credentials.serverId.replaceAll('-', '').toLowerCase()) {
            throw const SeerrFailure('identity_mismatch');
          }
          final enabled = await seerrBounded(jellyfin.quickConnectEnabledGet());
          if (!current(account)) return;
          if (enabled.isSuccessful && enabled.body == true) {
            seerrAuthAttempted = true;
            quickConnectAttempted = true;
            final Map<String, dynamic> challenge;
            try {
              challenge = await service.startQuickLink();
            } on SeerrFailure catch (failure) {
              final diagnostic = ref.read(seerrDiagnosticProvider);
              quickConnectHttp = diagnostic?.stage == 'quickconnect'
                  ? diagnostic?.status
                  : null;
              if (failure.code != 'quickconnect_unavailable' &&
                  failure.code != 'unsupported_or_missing') {
                rethrow;
              }
              seerrAuthHttp = quickConnectHttp;
              cookieReceived = diagnostic?.sessionCookieReceived;
              cookieAccepted = false;
              cookieStored = false;
              _quickConnectUnavailableFor = SeerrSessionStore.key(account);
              _quickConnectFallbackHttp = quickConnectHttp;
              report('session_missing');
              state = 'needs_auth';
              return;
            }
            if (!current(account)) return;
            final authorized = await seerrBounded(jellyfin
                .quickConnectAuthorizePost(code: challenge['code'] as String));
            if (!current(account)) return;
            seerrCheckStatus(authorized.statusCode);
            if (authorized.body != true) {
              throw const SeerrFailure('authentication_failed');
            }
            final secret = challenge['secret'] as String;
            bool ready = false;
            for (var attempt = 0; attempt < 3; attempt++) {
              if (!current(account)) return;
              ready = await service.checkQuickLink(secret);
              if (ready) break;
              if (attempt < 2) {
                await Future<void>.delayed(const Duration(seconds: 1));
              }
            }
            if (!ready) throw const SeerrFailure('needs_auth');
            cookie = await service.finishQuickLink(secret, account.id,
                onAuthResponse: authResponse);
          }
        } finally {
          jellyfin.client.dispose();
        }
      }
      if (!current(account)) return;
      if (cookie == null) {
        report('session_missing');
        state = 'needs_auth';
        return;
      }
      cookieAttached = true;
      await ref
          .read(userProvider.notifier)
          .setSeerrSessionCookie(cookie, persist: false);
      if (current(account)) {
        identityCheckHttp = 200;
        identityMatched = true;
        connected();
      }
    } on SeerrFailure catch (failure) {
      if (current(account)) {
        if (failure.code == 'identity_mismatch') {
          await ref.read(seerrSessionStoreProvider).write(account, null);
          if (!current(account)) return;
          await ref
              .read(userProvider.notifier)
              .setSeerrSessionCookie('', persist: false);
          if (!current(account)) return;
        }
        report(failure.code);
        state = failure.code;
      }
    } catch (_) {
      if (current(account)) {
        report('service_unavailable');
        state = 'service_unavailable';
      }
    } finally {
      apiSubscription.close();
    }
  }
}
