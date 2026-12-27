import 'dart:async';
import 'dart:convert';
import 'dart:developer';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/models/account_model.dart';
import 'package:jms/models/last_seen_notifications_model.dart';
import 'package:jms/models/settings/client_settings_model.dart';
import 'package:jms/models/settings/home_settings_model.dart';
import 'package:jms/models/settings/subtitle_settings_model.dart';
import 'package:jms/models/settings/video_player_settings.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/jms_entry_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/settings/book_viewer_settings_provider.dart';
import 'package:jms/providers/settings/client_settings_provider.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/providers/settings/photo_view_settings_provider.dart';
import 'package:jms/providers/settings/pigeon_player_settings_provider.dart';
import 'package:jms/providers/settings/subtitle_settings_provider.dart';
import 'package:jms/providers/settings/video_player_settings_provider.dart';
import 'package:jms/providers/update_notifications_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/seerr/seerr_session_store.dart';
import 'package:jms/seerr/seerr_source.dart';
import 'package:jms/util/settings_backup.dart';

final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError();
});

final sharedUtilityProvider = Provider<SharedUtility>((ref) {
  final sharedPrefs = ref.watch(sharedPreferencesProvider);

  ref.read(pigeonPlayerSettingsSyncProvider);

  return SharedUtility(ref: ref, sharedPreferences: sharedPrefs)..init();
});

class SharedUtility extends SharedHelper {
  SharedUtility({
    required Ref ref,
    required super.sharedPreferences,
  }) : _ref = ref;

  final Ref _ref;

  late final JellyService api = _ref.read(jellyApiProvider);

  void init() {
    Timer? refresh;
    final subscription = SharedKeys.instance.onKeyChanged.listen((key) {
      if (key != SharedKeys.lastSeenNotificationsKey) return;
      refresh?.cancel();
      refresh = Timer(const Duration(milliseconds: 500), () {
        if (_ref.mounted) _ref.read(notificationsProvider.notifier).state = lastSeenNotifications;
      });
    });
    _ref.onDispose(() {
      refresh?.cancel();
      unawaited(subscription.cancel());
    });
  }

  // Loading an older or damaged preference must never overwrite the original
  // bytes with a fallback. Only an explicit edit should persist a new value.
  Future<bool> loadSettings({bool appearanceSeeded = false}) async {
    try {
      // Keep native TV and macOS bookmark initialization even when the first
      // frame already loaded the saved appearance and layout.
      final client = _ref.read(clientSettingsProvider.notifier).initialize(
          appearanceSeeded ? _ref.read(clientSettingsProvider) : clientSettings);
      if (!appearanceSeeded) _ref.read(homeSettingsProvider.notifier).initialize(homeSettings);
      _ref.read(videoPlayerSettingsProvider.notifier).initialize(videoPlayerSettings);
      _ref.read(subtitleSettingsProvider.notifier).initialize(subtitleSettings);
      _ref.read(bookViewerSettingsProvider.notifier).initialize(bookViewSettings);
      _ref.read(photoViewSettingsProvider.notifier).initialize(photoViewSettings);
      _ref.read(notificationsProvider.notifier).state = lastSeenNotifications;
      await client;
      return true;
    } catch (e) {
      return false;
    }
  }
}

class SharedKeys {
  SharedKeys._();

  //Singleton
  static final SharedKeys instance = SharedKeys._();

  static const String _loginCredentialsKey = 'loginCredentialsKey';
  static const String clientSettingsKey = 'clientSettings';
  static const String _homeSettingsKey = 'homeSettings';
  static const String _videoPlayerSettingsKey = 'videoPlayerSettings';
  static const String _subtitleSettingsKey = 'subtitleSettings';
  static const String _bookViewSettingsKey = 'bookViewSettings';
  static const String _photoViewSettingsKey = 'photoViewSettings';
  static const String lastSeenNotificationsKey = 'lastSeenNotifications';

  final _keyChanged = StreamController<String>.broadcast();

  Stream<String> get onKeyChanged => _keyChanged.stream;
}

class SharedHelper {
  final Ref? ref;
  final SharedPreferences sharedPreferences;

  const SharedHelper({this.ref, required this.sharedPreferences});

  Future<bool?> addAccount(AccountModel account) => _saveAccount(account, insert: true);

  Future<void> updateAccountInfo(AccountModel account) async {
    await _saveAccount(account, insert: false);
  }

  Future<bool?> _saveAccount(AccountModel account, {required bool insert}) async {
    // SharedPreferences updates its in-memory list on set. Keep the read and
    // write together so a queued snapshot cannot overwrite a newer login.
    final accounts = getAccounts();
    final updated = account.copyWith(lastUsed: DateTime.now());
    var found = false;
    for (var i = 0; i < accounts.length; i++) {
      if (accounts[i].sameIdentity(account)) {
        accounts[i] = updated;
        found = true;
      }
    }
    if (!found) {
      if (!insert) return null;
      accounts.add(updated);
    }
    return saveAccounts(accounts);
  }

  Future<bool?> removeAccount(AccountModel? account) async {
    if (account == null) return null;
    if (ref != null) {
      await ref!.read(seerrSessionStoreProvider).write(account, null);
    }

    try {
      //Try to logout user
      await ref?.read(userProvider.notifier).forceLogoutUser(account);
    } catch (error) {
      log('Unable to log-out user forcing anyway ${error.runtimeType}');
    }

    //Remove from local database
    final savedAccounts = getAccounts();
    savedAccounts.removeWhere((element) {
      return element.sameIdentity(account);
    });
    return (await saveAccounts(savedAccounts));
  }

  List<AccountModel> getAccounts() {
    final entries = JmsEntrySettings(sharedPreferences);
    return _storedAccounts()
        .map((account) => entries.forAccount(account) == null
            ? migrateJmsSeerrSource(account)
            : account)
        .toList();
  }

  List<AccountModel> _storedAccounts() {
    final savedAccounts =
        sharedPreferences.getStringList(SharedKeys._loginCredentialsKey) ?? [];
    final accounts = <AccountModel>[];
    for (final entry in savedAccounts) {
      try {
        final account = AccountModel.fromJson(jsonDecode(entry));
        final credentials = account.seerrCredentials;
        accounts.add(credentials == null
            ? account
            : account.copyWith(
                seerrCredentials: credentials.copyWith(sessionCookie: '')));
      } catch (error) {
        log('Unable to read saved account: ${error.runtimeType}');
      }
    }
    return accounts;
  }

  Future<int> migrateJmsSeerrAccounts() async {
    final entries = JmsEntrySettings(sharedPreferences);
    final rawAccounts =
        sharedPreferences.getStringList(SharedKeys._loginCredentialsKey) ?? [];
    final scrubbedAccounts = <String>[];
    final savedAccounts = <String>[];
    final affected = <AccountModel>[];
    var changed = false;
    var hasPlaintextCookie = false;
    for (final entry in rawAccounts) {
      var scrubbedEntry = entry;
      var nextEntry = entry;
      try {
        final decoded = jsonDecode(entry);
        if (decoded is Map<String, dynamic>) {
          final seerr = decoded['seerrCredentials'];
          if (seerr is Map && seerr.containsKey('sessionCookie')) {
            seerr.remove('sessionCookie');
            scrubbedEntry = jsonEncode(decoded);
            nextEntry = scrubbedEntry;
            changed = true;
            hasPlaintextCookie = true;
          }
          try {
            final account = AccountModel.fromJson(decoded);
            if (entries.forAccount(account) == null &&
                needsJmsSeerrSourceMigration(account)) {
              affected.add(account);
              nextEntry = jsonEncode(migrateJmsSeerrSource(account));
              changed = true;
            }
          } catch (_) {}
        }
      } catch (_) {}
      scrubbedAccounts.add(scrubbedEntry);
      savedAccounts.add(nextEntry);
    }
    if (!changed) return 0;
    if (hasPlaintextCookie &&
        await sharedPreferences.setStringList(
                SharedKeys._loginCredentialsKey, scrubbedAccounts) !=
            true) {
      throw StateError('Unable to scrub legacy Seerr session');
    }
    if (affected.isEmpty) return 0;
    final store = SeerrSessionStore();
    for (final account in affected) {
      if (account.seerrCredentials != null) await store.write(account, null);
    }
    if (await sharedPreferences.setStringList(
            SharedKeys._loginCredentialsKey, savedAccounts) !=
        true) {
      throw StateError('Unable to save Seerr source migration');
    }
    return affected.length;
  }

  AccountModel? getActiveAccount() {
    try {
      final accounts = getAccounts();
      AccountModel recentUsedAccount = accounts.reduce((lastLoggedIn, element) {
        return (element.lastUsed.compareTo(lastLoggedIn.lastUsed)) > 0
            ? element
            : lastLoggedIn;
      });

      if (recentUsedAccount.authMethod == Authentication.autoLogin) {
        return recentUsedAccount;
      }
      return null;
    } catch (e) {
      log(e.toString());
      return null;
    }
  }

  Future<bool?> saveAccounts(List<AccountModel> accounts) async =>
      sharedPreferences.setStringList(SharedKeys._loginCredentialsKey,
          accounts.map((e) => jsonEncode(e)).toList());

  T _read<T>(String key, T Function(String) decode, T Function() fallback) {
    try {
      final source = sharedPreferences.getString(key);
      if (source != null && source.isNotEmpty) return decode(source);
    } catch (_) {
      // Never log the contents of an unreadable preference.
    }
    return fallback();
  }

  T _section<T>(String name, String legacyKey, T Function(Map<String, dynamic>) decode, T Function() fallback) {
    try {
      final section = SettingsBundleStore(sharedPreferences).section(name);
      if (section != null) return decode(section);
    } catch (_) {
      return fallback();
    }
    return _read(legacyKey, (raw) => decode(jsonDecode(raw) as Map<String, dynamic>), fallback);
  }

  ClientSettingsModel get clientSettings => _section(
      'client', SharedKeys.clientSettingsKey, ClientSettingsModel.fromJson, ClientSettingsModel.defaultModel);

  Future<bool> saveClientSettings(ClientSettingsModel settings) =>
      SettingsBundleStore(sharedPreferences).writeSection(
          'client', settings.toJson(), SharedKeys.clientSettingsKey);

  set clientSettings(ClientSettingsModel settings) =>
      unawaited(saveClientSettings(settings));

  HomeSettingsModel get homeSettings => _read(SharedKeys._homeSettingsKey,
      (raw) => HomeSettingsModel.fromJson(jsonDecode(raw)), HomeSettingsModel.defaultModel);

  set homeSettings(HomeSettingsModel settings) => sharedPreferences.setString(
      SharedKeys._homeSettingsKey, jsonEncode(settings.toJson()));

  BookViewerSettingsModel get bookViewSettings =>
      _read(SharedKeys._bookViewSettingsKey, BookViewerSettingsModel.fromJson, BookViewerSettingsModel.new);

  set bookViewSettings(BookViewerSettingsModel settings) {
    sharedPreferences.setString(
        SharedKeys._bookViewSettingsKey, settings.toJson());
  }

  LastSeenNotificationsModel get lastSeenNotifications => _read(SharedKeys.lastSeenNotificationsKey,
      (raw) => LastSeenNotificationsModel.fromJson(jsonDecode(raw)), () => const LastSeenNotificationsModel());

  Future<void> setLastSeenNotifications(
      LastSeenNotificationsModel serverLastSeen) async {
    await sharedPreferences.setString(SharedKeys.lastSeenNotificationsKey,
        jsonEncode(serverLastSeen.toJson()));
    SharedKeys.instance._keyChanged.add(SharedKeys.lastSeenNotificationsKey);
  }

  SubtitleSettingsModel get subtitleSettings =>
      _read(SharedKeys._subtitleSettingsKey, SubtitleSettingsModel.fromJson, () => const SubtitleSettingsModel());

  set subtitleSettings(SubtitleSettingsModel settings) {
    sharedPreferences.setString(
        SharedKeys._subtitleSettingsKey, settings.toJson());
  }

  VideoPlayerSettingsModel get videoPlayerSettings => _section(
      'player', SharedKeys._videoPlayerSettingsKey, VideoPlayerSettingsModel.fromJson, VideoPlayerSettingsModel.new);

  set videoPlayerSettings(VideoPlayerSettingsModel settings) {
    unawaited(SettingsBundleStore(sharedPreferences).writeSection(
        'player', settings.toJson(), SharedKeys._videoPlayerSettingsKey));
  }

  PhotoViewSettingsModel get photoViewSettings =>
      _read(SharedKeys._photoViewSettingsKey, PhotoViewSettingsModel.fromJson, PhotoViewSettingsModel.new);

  set photoViewSettings(PhotoViewSettingsModel settings) {
    sharedPreferences.setString(
        SharedKeys._photoViewSettingsKey, settings.toJson());
  }
}
