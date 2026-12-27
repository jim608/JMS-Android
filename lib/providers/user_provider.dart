import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:jms/jellyfin/enum_models.dart';
import 'package:jms/jellyfin/jellyfin_open_api.enums.swagger.dart' as enums;
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/seerr/seerr_session_store.dart';
import 'package:jms/seerr/seerr_source.dart';
import 'package:jms/models/api_result.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/item_shared_models.dart';
import 'package:jms/models/library_filters_model.dart';
import 'package:jms/models/seerr_credentials_model.dart';
import 'package:jms/models/settings/home_settings_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/image_provider.dart';
import 'package:jms/providers/incognito_mode_provider.dart';
import 'package:jms/providers/jms_entry_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/util/debouncer.dart';

part 'user_provider.g.dart';

@riverpod
bool showSyncButtonProvider(Ref ref) {
  final userCanSync =
      ref.watch(userProvider.select((value) => value?.canDownload ?? false));
  final hasSyncedItems =
      ref.watch(syncProvider.select((value) => value.items.isNotEmpty));
  return userCanSync || hasSyncedItems;
}

@Riverpod(keepAlive: true)
class User extends _$User {
  late final JellyService api = ref.read(jellyApiProvider);

  set userState(AccountModel? account) {
    final entry = account == null
        ? null
        : JmsEntrySettings(ref.read(sharedPreferencesProvider))
            .forAccount(account);
    final migrated = account == null
        ? null
        : entry != null
            ? account
            : migrateJmsSeerrSource(account);
    _replaceAccount(migrated?.copyWith(lastUsed: DateTime.now()));
    if (migrated != null) {
      ref.read(sharedUtilityProvider).updateAccountInfo(migrated);
    }
  }

  Future<Response<bool>> quickConnect(String pin) async =>
      api.quickConnect(pin);

  /// Server policy is runtime-only and must never revive another login.
  bool updateRuntimePolicyForAccount(AccountModel account, UserPolicy policy) {
    if (state?.id != account.id || state?.credentials != account.credentials) {
      return false;
    }
    state = state?.copyWith(policy: policy);
    return true;
  }

  int _session = 0;
  int _configurationRevision = 0;
  Future<Response<AccountModel>?>? _profile;
  Completer<Response<dynamic>>? _configCompleter;
  int _settingsRevision = 0;
  bool _savingSettings = false;
  final debouncer = Debouncer(const Duration(seconds: 1));

  void _retireSession() {
    _session++;
    _profile = null;
    _savingSettings = false;
    debouncer.cancel();
    _configCompleter?.completeError(StateError('User settings account changed'));
    _configCompleter = null;
  }

  void _replaceAccount(AccountModel? account) {
    if (state?.id != account?.id || state?.credentials != account?.credentials) _retireSession();
    state = account;
  }

  bool _current(int session) => ref.mounted && session == _session;

  Future<Response<AccountModel>?> updateInformation() {
    final account = state;
    if (account == null) return Future.value();
    final session = _session;
    return _profile ??= _refreshProfile(account, session).whenComplete(() {
      if (_current(session)) _profile = null;
    });
  }

  Future<Response<AccountModel>?> _refreshProfile(AccountModel account, int session) async {
    final revision = _settingsRevision;
    final editPending = _savingSettings;
    final configuration = _configurationRevision;
    try {
      final response = await api.usersMeGet();
      final user = response.body;
      if (!_current(session) || !response.isSuccessful || user == null) return null;
      final id = user.id;
      String normalize(String value) => value.replaceAll('-', '').toLowerCase();
      if (id == null || id.isEmpty || normalize(id) != normalize(account.id)) return null;

      Future<T?> optional<T>(Future<Response<T>> Function() read, {bool useDecodedDefaults = false}) async {
        try {
          final result = await read();
          return result.isSuccessful || useDecodedDefaults ? result.body : null;
        } catch (_) {
          return null;
        }
      }

      bool edited() => editPending || revision != _settingsRevision;
      final (quickConnect, server, custom) = await (
        optional(api.quickConnectEnabled),
        optional(api.systemConfigurationGet),
        // The preferences reader also decodes saved defaults for missing namespaces.
        edited() ? Future<UserSettings?>.value() : optional(api.getCustomConfig, useDecodedDefaults: true),
      ).wait;
      if (!_current(session)) return null;
      final current = state;
      if (current == null) return null;
      final settings = edited() ? null : custom;
      final config = configuration == _configurationRevision ? user.configuration : current.userConfiguration;
      userState = current.copyWith(
        name: user.name ?? current.name,
        policy: user.policy,
        avatar: ref.read(imageUtilityProvider).getUserImageUrl(id),
        serverConfiguration: server ?? current.serverConfiguration,
        userConfiguration: config ?? current.userConfiguration,
        quickConnectState: quickConnect ?? current.quickConnectState,
        latestItemsExcludes: config?.latestItemsExcludes ?? current.latestItemsExcludes,
        userSettings: settings ?? current.userSettings,
        libraryFilters: settings?.libraryFilters ?? current.libraryFilters,
        hasConfiguredPassword: user.hasConfiguredPassword ?? current.hasConfiguredPassword,
        hasPassword: user.hasPassword ?? current.hasPassword,
      );
      return response.copyWith(body: state);
    } catch (_) {
      return null;
    }
  }

  Future<void> _applyConfiguration(Future<UserConfiguration?> change) async {
    final session = _session;
    final revision = ++_configurationRevision;
    UserConfiguration? result;
    try {
      result = await change;
    } catch (_) {
      return;
    }
    if (result != null && _current(session) && revision == _configurationRevision) {
      userState = state?.copyWith(userConfiguration: result);
    }
  }

  void setRememberAudioSelections() => unawaited(_applyConfiguration(api.updateRememberAudioSelections()));
  void setRememberSubtitleSelections() => unawaited(_applyConfiguration(api.updateRememberSubtitleSelections()));

  void updateSubtitleLanguagePreference(String? language) {
    final current = state?.userConfiguration;
    if (current == null) return;
    final normalized = language?.trim().toLowerCase();
    final updated = current.copyWithWrapped(
      subtitleLanguagePreference: Wrapped<String?>.value(normalized?.isNotEmpty == true ? normalized : null),
    );
    unawaited(_applyConfiguration(api.updateUserConfiguration(updated)));
  }

  void updateSubtitleMode(enums.SubtitlePlaybackMode? mode) {
    final current = state?.userConfiguration;
    if (current != null) {
      unawaited(_applyConfiguration(api.updateUserConfiguration(current.copyWith(subtitleMode: mode))));
    }
  }

  void setBackwardSpeed(int value) =>
      _saveSettings(state?.userSettings?.copyWith(skipBackDuration: Duration(seconds: value)));

  void setForwardSpeed(int value) =>
      _saveSettings(state?.userSettings?.copyWith(skipForwardDuration: Duration(seconds: value)));

  void _saveSettings(UserSettings? settings) {
    if (settings == null || state == null) return;
    final session = _session;
    if (!identical(state?.userSettings, settings)) state = state?.copyWith(userSettings: settings);
    if (_current(session)) {
      unawaited(updateCustomConfig(settings).then<void>((_) {}, onError: (Object _, StackTrace _) {}));
    }
  }

  Future<Response<dynamic>> updateCustomConfig(UserSettings settings) async {
    final user = state;
    if (user == null) throw StateError('No account for user settings');
    final session = _session;
    final revision = ++_settingsRevision;
    _savingSettings = true;
    final request = _configCompleter ??= Completer<Response<dynamic>>();
    debouncer.run(() async {
      _configCompleter = null;
      try {
        if (!_current(session)) throw StateError('User settings account changed');
        request.complete(await api.setCustomConfig(settings));
      } catch (e, st) {
        request.completeError(e, st);
      } finally {
        if (_current(session) && revision == _settingsRevision) _savingSettings = false;
      }
    });
    if (!identical(user.userSettings, settings)) state = user.copyWith(userSettings: settings);
    return request.future;
  }

  Future<ApiResult> refreshMetaData(
    String itemId, {
    MetadataRefresh? metadataRefreshMode,
    bool? replaceAllMetadata,
    bool? replaceTrickplayImages,
  }) async {
    return api
        .itemsItemIdRefreshPost(
          itemId: itemId,
          metadataRefreshMode: switch (metadataRefreshMode) {
            MetadataRefresh.defaultRefresh => MetadataRefresh.defaultRefresh,
            _ => MetadataRefresh.fullRefresh,
          },
          imageRefreshMode: switch (metadataRefreshMode) {
            MetadataRefresh.defaultRefresh => MetadataRefresh.defaultRefresh,
            _ => MetadataRefresh.fullRefresh,
          },
          replaceAllMetadata: switch (metadataRefreshMode) {
            MetadataRefresh.fullRefresh => true,
            _ => false,
          },
          replaceAllImages: switch (metadataRefreshMode) {
            MetadataRefresh.fullRefresh => replaceAllMetadata,
            MetadataRefresh.validation => replaceAllMetadata,
            _ => false,
          },
          replaceTrickplayImages: switch (metadataRefreshMode) {
            MetadataRefresh.fullRefresh => replaceTrickplayImages,
            MetadataRefresh.validation => replaceTrickplayImages,
            _ => false,
          },
        )
        .apiResult;
  }

  Future<Response<UserData>?> setAsFavorite(
      bool favorite, String itemId) async {
    final response = await (favorite
        ? api.usersUserIdFavoriteItemsItemIdPost(itemId: itemId)
        : api.usersUserIdFavoriteItemsItemIdDelete(itemId: itemId));
    return Response(response.base, UserData.fromDto(response.body));
  }

  Future<Response<UserData>?> markAsPlayed(bool enable, String itemId) async {
    final response = await (enable
        ? api.usersUserIdPlayedItemsItemIdPost(
            itemId: itemId,
            datePlayed: DateTime.now(),
          )
        : api.usersUserIdPlayedItemsItemIdDelete(
            itemId: itemId,
          ));
    return Response(response.base, UserData.fromDto(response.body));
  }

  void clear() => userState = null;
  void updateUser(AccountModel? user) => userState = user;
  void loginUser(AccountModel? user) => _replaceAccount(user);
  void setAuthMethod(Authentication method) =>
      userState = state?.copyWith(authMethod: method);

  Future<void> setSeerrServerUrl(String? value,
      {bool serverProvided = false}) async {
    final user = state;
    if (user == null) return;
    if (!serverProvided) {
      await JmsEntrySettings(ref.read(sharedPreferencesProvider))
          .markManualSeerr(user);
      if (state == null || !state!.sameIdentity(user) || state!.credentials.url != user.credentials.url) return;
    }
    final previous = user.seerrCredentials ?? const SeerrCredentialsModel();
    final nextUrl = (normalizeConfiguredSeerrSource(value) ?? '')
        .replaceAll(RegExp(r'/+$'), '');
    final changed =
        previous.serverUrl.replaceAll(RegExp(r'/+$'), '') != nextUrl;
    if (changed) {
      await ref.read(seerrSessionStoreProvider).write(user, null);
      final current = state;
      if (current == null ||
          !current.sameIdentity(user) ||
          current.credentials.url != user.credentials.url ||
          current.seerrCredentials?.serverUrl !=
              user.seerrCredentials?.serverUrl) {
        return;
      }
    }
    final updated = previous.copyWith(
        serverUrl: nextUrl,
        linkedServerId: changed ? '' : previous.linkedServerId,
        apiKey: changed ? '' : previous.apiKey,
        sessionCookie: changed ? '' : previous.sessionCookie,
        customHeaders: changed ? {} : previous.customHeaders);
    userState = user.copyWith(seerrCredentials: updated);
  }

  Future<void> logoutSeerr() async {
    final user = state;
    if (user == null) return;
    await ref.read(seerrSessionStoreProvider).write(user, null);
    if (state?.sameIdentity(user) != true ||
        state?.seerrCredentials?.serverUrl !=
            user.seerrCredentials?.serverUrl) {
      return;
    }
    final updated =
        (state!.seerrCredentials ?? const SeerrCredentialsModel()).copyWith(
      sessionCookie: "",
    );
    userState = state!.copyWith(seerrCredentials: updated);
  }

  void setSeerrApiKey(String? value) {
    final user = state;
    if (user == null) return;
    final updated =
        (user.seerrCredentials ?? const SeerrCredentialsModel()).copyWith(
      apiKey: value?.trim() ?? "",
    );
    userState = user.copyWith(seerrCredentials: updated);
  }

  Future<void> setSeerrSessionCookie(String? value,
      {bool persist = true}) async {
    final user = state;
    if (user == null) return;
    if (persist) await ref.read(seerrSessionStoreProvider).write(user, value);
    final current = state;
    if (current == null ||
        !current.sameIdentity(user) ||
        current.seerrCredentials?.serverUrl !=
            user.seerrCredentials?.serverUrl) {
      return;
    }
    final updated =
        (current.seerrCredentials ?? const SeerrCredentialsModel()).copyWith(
      sessionCookie: value?.trim() ?? "",
    );
    userState = current.copyWith(seerrCredentials: updated);
  }

  Future<void> bindSeerrAccount(String source) async {
    final user = state;
    if (user == null || user.credentials.serverId.isEmpty) return;
    final settings = JmsEntrySettings(ref.read(sharedPreferencesProvider));
    final provided = settings.isServerProvided(user) &&
        settings.forAccount(user)?.config.seerrBaseUrl == source;
    final previous = user.seerrCredentials;
    final updated = user.copyWith(
        seerrCredentials: SeerrCredentialsModel(
            serverUrl: source,
            apiKey: previous?.serverUrl == source ? previous!.apiKey : '',
            sessionCookie: previous?.serverUrl == source &&
                    previous?.apiKey.isEmpty == true
                ? previous!.sessionCookie
                : '',
            customHeaders: previous?.serverUrl == source
                ? previous!.customHeaders
                : const {},
            linkedServerId: user.credentials.serverId),
        seerrRequestsEnabled: true);
    userState = updated;
    if (provided) await settings.markAutomaticSeerr(updated, source);
  }

  void setSeerrCustomHeaders(Map<String, String> headers) {
    final user = state;
    if (user == null) return;
    final updated =
        (user.seerrCredentials ?? const SeerrCredentialsModel()).copyWith(
      customHeaders: headers,
    );
    userState = user.copyWith(seerrCredentials: updated);
  }

  void clearSeerrCustomHeaders() {
    final user = state;
    if (user == null) return;
    final updated =
        (user.seerrCredentials ?? const SeerrCredentialsModel()).copyWith(
      customHeaders: {},
    );
    userState = user.copyWith(seerrCredentials: updated);
  }

  void addSearchQuery(String value) {
    final user = state;
    final query = value.trim();
    if (user == null || query.isEmpty || (user.incognitoMode ?? ref.read(incognitoModeProvider))) return;
    final history = user.searchQueryHistory;
    if (history.isNotEmpty && history.last == query) return;
    userState = user.copyWith(searchQueryHistory: [...history.where((item) => item != query), query]);
  }

  void removeSearchQuery(String value) {
    final user = state;
    if (user == null || !user.searchQueryHistory.contains(value)) return;
    userState = user.copyWith(searchQueryHistory: user.searchQueryHistory.where((item) => item != value).toList());
  }

  void clearSearchQuery() {
    if (state?.searchQueryHistory.isNotEmpty == true) userState = state!.copyWith(searchQueryHistory: const []);
  }

  Future<void> logoutUser() async {
    final session = _session;
    await ref.read(videoPlayerProvider).stop();
    if (!_current(session) || state == null) return;
    userState = null;
  }

  Future<void> forceLogoutUser(AccountModel account) async {
    userState = account;
    final session = _session;
    await api.sessionsLogoutPost();
    if (_current(session)) userState = null;
  }

  @override
  AccountModel? build() {
    ref.onDispose(_retireSession);
    return null;
  }

  void _writeSavedFilters({List<LibraryFiltersModel>? local, List<LibraryFiltersModel>? server}) {
    final user = state;
    if (user == null) return;
    final settings = server == null ? user.userSettings : (user.userSettings ?? UserSettings()).copyWith(libraryFilters: server);
    userState = user.copyWith(libraryFilters: local ?? user.libraryFilters, userSettings: settings);
    if (server != null) _saveSettings(settings);
  }

  void removeFilter(LibraryFiltersModel model) {
    final user = state;
    if (user == null) return;
    final server = user.userSettings?.libraryFilters;
    _writeSavedFilters(
      local: user.libraryFilters.where((filter) => filter.id != model.id).toList(),
      server: server?.any((filter) => filter.id == model.id) == true
          ? server!.where((filter) => filter.id != model.id).toList()
          : null,
    );
  }

  void saveFilter(LibraryFiltersModel model) {
    final user = state;
    if (user == null) return;
    final server = user.userSettings?.libraryFilters;
    final isLocal = user.libraryFilters.any((filter) => filter.id == model.id) || server == null;
    final target = [...(isLocal ? user.libraryFilters : server)];
    final index = target.indexWhere((filter) => filter.id == model.id);
    if (index == -1) {
      target.add(model);
    } else {
      target[index] = model;
    }
    _writeSavedFilters(local: isLocal ? target : null, server: isLocal ? null : target);
  }

  void hideFilterFromSideBar(LibraryFiltersModel model) {
    saveFilter(model.copyWith(showInSideBar: false, sortKeys: {...model.placements, FilterSortKey.sideBar: false}));
  }

  void setFilterOnHome(String id, {required bool showOnHome}) {
    final filter = state?.savedLibraryFilters.firstWhereOrNull((filter) => filter.id == id);
    if (filter == null || (filter.placements[FilterSortKey.dashboard] == true) == showOnHome) return;
    saveFilter(filter.copyWith(showOnHome: showOnHome, sortKeys: {...filter.placements, FilterSortKey.dashboard: showOnHome}));
  }

  void deleteAllFilters() => _writeSavedFilters(
        local: [],
        server: state?.userSettings?.libraryFilters.isNotEmpty == true ? [] : null,
      );

  String? createDownloadUrl(ItemBaseModel item) => Uri.encodeFull(
      "${state?.credentials.url}/Items/${item.id}/Download?api_key=${state?.credentials.token}");

  Future<void> createNewUser(
    String userName,
    String password, {
    required bool enableAllFolders,
    required List<String> enabledFolders,
  }) async {
    final newUser = (await api.createNewUser(
      CreateUserByName(name: userName, password: password),
    ))
        .body;
    if (newUser == null) return;
    await api.setUserPolicy(
      id: newUser.id ?? "",
      policy: newUser.policy?.copyWith(
        enableAllFolders: enableAllFolders,
        enabledFolders: enabledFolders,
      ),
    );
  }

  void toggleIncognitoMode() {
    final currentMode = state?.incognitoMode;
    userState =
        state?.copyWith(incognitoMode: currentMode == true ? null : true);
  }

  void updateFilterSortOrder(FilterSortKey key, List<String> newOrder) {
    final currentSortOrder = state?.userSettings?.filterSortOrder ?? {};
    final updatedSortOrder = Map<FilterSortKey, List<String>>.from(currentSortOrder);
    updatedSortOrder[key] = newOrder;

    _saveSettings(state?.userSettings?.copyWith(filterSortOrder: updatedSortOrder));
  }

  void setDashboardSorting(List<DashboardSorting> items) {
    final settings = state?.userSettings;
    final current = settings?.dashboardSorting ?? {};
    _saveSettings(settings?.copyWith(pDashboardSorting: {for (final item in items) item: current[item] ?? true}));
  }

  void setDashboardEnabled(List<DashboardSorting> enabledItems) {
    final settings = state?.userSettings;
    _saveSettings(
      settings?.copyWith(
        pDashboardSorting: {for (final key in settings.dashboardSorting.keys) key: enabledItems.contains(key)},
      ),
    );
  }
}
