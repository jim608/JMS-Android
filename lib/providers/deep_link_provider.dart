import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show DialogRoute;

import 'package:jms/models/account_model.dart';
import 'package:jms/providers/account_reset.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/connectivity_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/screens/login/lock_screen.dart';
import 'package:jms/screens/login/login_screen_credentials.dart';
import 'package:jms/screens/shared/deep_link_account_dialog.dart';
import 'package:jms/screens/shared/jms_notification_overlay.dart';
import 'package:jms/util/deep_link_helper.dart';
import 'package:jms/util/jms_test_profile_policy.dart';
import 'package:jms/util/localization_helper.dart';

final deepLinkProvider = NotifierProvider<DeepLinkNotifier, DeepLinkTarget?>(DeepLinkNotifier.new);

class DeepLinkNotifier extends Notifier<DeepLinkTarget?> {
  static const _accessTimeout = Duration(seconds: 6);
  static const _blockingRoutes = {SplashRoute.name, LoginRoute.name, LockRoute.name};

  StackRouter? _router;
  WidgetRef? _widgetRef;
  DialogRoute<AccountModel>? _chooser;
  bool _opening = false;
  int _revision = 0;
  (Uri, DateTime)? _lastLink;

  @override
  DeepLinkTarget? build() {
    ref.onAccountReset(_retire);
    ref.listen(userProvider.select((user) => (user?.id, user?.credentials)), (_, _) => _retire());
    ref.listen(lockScreenActiveProvider, (_, _) => _retire());
    return null;
  }

  void _retire() {
    _revision++;
    final chooser = _chooser;
    _chooser = null;
    if (chooser != null) {
      scheduleMicrotask(() {
        if (chooser.isActive) chooser.navigator?.removeRoute(chooser);
      });
    }
    _openPending();
  }

  void attach(StackRouter router, WidgetRef widgetRef) {
    _router?.removeListener(_openPending);
    _router = router..addListener(_openPending);
    _widgetRef = widgetRef;
    _retire();
  }

  void detach(StackRouter router) {
    if (_router != router) return;
    router.removeListener(_openPending);
    _router = null;
    _widgetRef = null;
    _retire();
  }

  void handleLink(String? link) {
    if (link == null || link.trim().isEmpty) return;
    handle(Uri.tryParse(link.trim()));
  }

  void handle(Uri? uri) {
    if (!ref.mounted || JmsTestProfilePolicy.enabled) return;
    final now = DateTime.now();
    final last = _lastLink;
    if (uri != null && last != null && last.$1 == uri && now.difference(last.$2) < const Duration(seconds: 2)) return;
    final target = DeepLinkTarget.parse(uri);
    if (target == null) return;
    if (uri != null) _lastLink = (uri, now);
    state = target;
    _openPending();
  }

  bool _canOpen(DeepLinkTarget target) {
    final router = _router;
    if (router == null || _widgetRef == null || router.stack.isEmpty) return false;
    if (router.current.name == SplashRoute.name) return false;
    if (!target.requiresUser) return true;
    if (ref.read(userProvider) == null || ref.read(lockScreenActiveProvider)) return false;
    return !_blockingRoutes.contains(router.current.name);
  }

  void _openPending() {
    if (!ref.mounted || _opening) return;
    final target = state;
    if (target == null || !_canOpen(target)) return;
    final revision = _revision;
    _opening = true;
    state = null;
    Future.microtask(() => _open(target, revision)).whenComplete(() {
      _opening = false;
      _openPending();
    });
  }

  Future<void> _open(DeepLinkTarget target, int revision) async {
    bool current() => ref.mounted && revision == _revision && _canOpen(target);
    if (!current()) return;
    final router = _router!;
    if (!target.requiresUser) {
      await router.replaceAll([target.route]);
      return;
    }

    final user = ref.read(userProvider)!;
    final saved = ref.read(sharedUtilityProvider).getAccounts();
    final owned = target.userId != null;
    if (owned) {
      // A notification names a specific owner. Its item ID is not a share
      // and can refer to unrelated media on another Jellyfin server.
      bool matches(AccountModel account) =>
          account.id == target.userId && account.credentials.serverId == target.serverId;
      final owners = saved.where(matches).toList();
      if (owners.length > 1 || !matches(user) && owners.isEmpty) {
        _notFound(router);
        return;
      }
      if (!matches(user)) {
        await _switchAccount(target, user, owners, current);
        return;
      }
    }

    final itemId = target.itemId;
    final canOpen = itemId == null || ref.read(offlineStateProvider) || await _currentUserCanOpen(itemId);
    if (!current()) return;
    if (canOpen) {
      await router.push(target.route);
      return;
    }
    if (owned) {
      _notFound(router);
      return;
    }

    final candidates = saved
        .where((account) => !account.sameIdentity(user))
        .sortedBy<num>((account) => account.credentials.serverId == user.credentials.serverId ? 0 : 1);
    final access = await Future.wait(candidates.map((account) => _accountCanOpen(account, itemId)));
    if (!current()) return;
    final available = ref.read(sharedUtilityProvider).getAccounts();
    final accountsWithAccess = [
      for (final (index, account) in candidates.indexed)
        if (access[index] && _stillSaved(available, account)) account,
    ];
    if (accountsWithAccess.isEmpty) {
      _notFound(router);
      return;
    }
    await _switchAccount(target, user, accountsWithAccess, current);
  }

  void _notFound(StackRouter router) {
    final context = router.navigatorKey.currentContext;
    if (context != null && context.mounted) {
      JmsSnack.show(context.localized.deepLinkItemNotFound, context: context);
    }
  }

  bool _stillSaved(List<AccountModel> accounts, AccountModel selected) {
    final saved = accounts.where(selected.sameIdentity).singleOrNull;
    return saved != null &&
        saved.credentials == selected.credentials &&
        saved.authMethod == selected.authMethod &&
        saved.localPin == selected.localPin;
  }

  Future<void> _switchAccount(
    DeepLinkTarget target,
    AccountModel user,
    List<AccountModel> accounts,
    bool Function() current,
  ) async {
    final router = _router!;
    final context = router.navigatorKey.currentContext;
    if (context == null || !context.mounted) return;

    final selected = await showDeepLinkAccountDialog(
      context,
      currentUser: user,
      accounts: accounts,
      linkedAccount: target.userId != null,
      onRoute: (route) => _chooser = route,
    );
    _chooser = null;
    if (selected == null || !current() || !context.mounted) return;
    int? session() {
      if (!ref.mounted || _router != router || ref.read(lockScreenActiveProvider)) return null;
      return _stillSaved(ref.read(sharedUtilityProvider).getAccounts(), selected) ? _revision : null;
    }

    await tapLoggedInAccount(context, selected, _widgetRef!, redirect: target.route, session: session);
  }

  Future<bool> _currentUserCanOpen(String itemId) async {
    try {
      final response = await ref
          .read(jellyApiProvider)
          .usersUserIdItemsItemIdGet(itemId: itemId)
          .timeout(_accessTimeout);
      return response.isSuccessful && response.body != null;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _accountCanOpen(AccountModel account, String itemId) async {
    final api = createJellyfinApiForAccount(
      ref,
      account.credentials.url,
      account.credentials.header(ref),
      privateLink: true,
    );
    try {
      final response = await api.itemsItemIdGet(userId: account.id, itemId: itemId).timeout(_accessTimeout);
      return response.isSuccessful && response.body != null;
    } catch (_) {
      return false;
    } finally {
      api.client.dispose();
    }
  }
}
