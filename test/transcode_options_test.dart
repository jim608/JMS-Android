import 'dart:io';

import 'package:background_downloader/background_downloader.dart' show DownloadTask;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' show BaseItemDto;
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/models/syncing/sync_settings_model.dart';
import 'package:jms/models/syncing/transcode_download_model.dart';
import 'package:jms/models/syncing/transcode_music_download_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/screens/settings/settings_list_tile.dart';
import 'package:jms/screens/settings/widgets/transcode_music_settings_popup.dart';
import 'package:jms/screens/settings/widgets/transcode_settings_popup.dart';
import 'package:jms/screens/syncing/widgets/sync_file_button.dart';
import 'package:jms/screens/syncing/widgets/sync_options_button.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/widgets/shared/item_actions.dart';

class _Downloads extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _Downloads() : super(SyncSettingsModel());
  final calls = <(String, TranscodeDownloadModel?, TranscodeMusicDownloadModel?)>[];
  @override
  Future<void> syncSyncedItem(
    SyncedItem syncedItem, {
    TranscodeDownloadModel? transcodeModel,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    calls.add((syncedItem.id, transcodeModel, musicTranscodeModel));
  }

  @override
  Future<void> queueDownloads(
    Iterable<SyncedItem> items, {
    TranscodeDownloadModel? transcodeModel,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    for (final item in items) {
      await syncSyncedItem(item, transcodeModel: transcodeModel, musicTranscodeModel: musicTranscodeModel);
    }
  }

  final deleted = <String>[];
  @override
  Future<SyncedItem> deleteFullSyncFiles(SyncedItem syncedItem, DownloadTask? task) async {
    deleted.add(syncedItem.id);
    return syncedItem;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Session extends User {
  @override
  AccountModel build() => account('a');
  AccountModel account(String server) => AccountModel(
    id: 'one',
    name: 'Person',
    avatar: '',
    lastUsed: DateTime.utc(2026),
    credentials: CredentialsModel(serverId: server, token: server),
  );
  void switchServer([String server = 'b']) => state = account(server);
}

Widget _host(Widget child, {double scale = 1, InputDevice input = InputDevice.touch}) => MaterialApp(
  locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
  localizationsDelegates: JmsLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  builder: (context, child) => AdaptiveLayout(
    data: AdaptiveLayoutModel(
      viewSize: ViewSize.phone,
      layoutMode: LayoutMode.single,
      inputDevice: input,
      platform: TargetPlatform.android,
      isDesktop: false,
      posterDefaults: const PosterDefaults(size: 240, ratio: .55),
      controller: const {},
      sideBarWidth: 0,
      topBarHeight: 0,
      statusBarHeight: 0,
    ),
    child: MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
  ),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  for (final music in [true, false]) {
    testWidgets('$music transcode fields scroll at double text scale and apply once only on Set', (tester) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final values = <Object>[];
      int cancels = 0;
      for (final size in [const Size(320, 568), const Size(568, 320)]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          ProviderScope(
            child: _host(
              Builder(
                builder: (context) => TextButton(
                  onPressed: () => music
                      ? showTranscodeMusicSettingsPopup(
                          context: context,
                          current: const TranscodeMusicDownloadModel(),
                          onChanged: values.add,
                          onClosed: () {
                            cancels++;
                          },
                        )
                      : showTranscodeSettingsPopup(
                          context: context,
                          current: TranscodeDownloadModel.fromDefaults(),
                          onChanged: values.add,
                          onClosed: () {
                            cancels++;
                          },
                        ),
                  child: const Text('open'),
                ),
              ),
              scale: 2,
            ),
          ),
        );
        Future<AppLocalizations> open() async {
          await tester.tap(find.text('open'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byType(SettingsListTileEnum), findsNWidgets(music ? 3 : 5));
          return AppLocalizations.of(tester.element(find.byType(Switch)));
        }

        final local = await open();
        await tester.ensureVisible(find.text(local.enabled));
        await tester.tapAt(tester.getCenter(find.text(local.enabled)));
        await tester.pumpAndSettle();
        final before = values.length;
        await tester.ensureVisible(find.text(local.containerLabel));
        await tester.pumpAndSettle();
        expect(find.text(local.containerLabel).hitTestable(), findsOneWidget);
        await tester.ensureVisible(find.text(local.cancel));
        await tester.tap(find.text(local.cancel));
        await tester.pumpAndSettle();
        expect(values, hasLength(before));
        await open();
        expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
        await tester.ensureVisible(find.text(local.enabled));
        await tester.tapAt(tester.getCenter(find.text(local.enabled)));
        await tester.pumpAndSettle();
        final select = find.text(music ? 'mp3' : 'mp4');
        await tester.ensureVisible(select);
        await tester.pumpAndSettle();
        await tester.tapAt(tester.getCenter(select));
        await tester.pumpAndSettle();
        final changed = find.text(music ? 'flac' : 'webm');
        await tester.ensureVisible(changed);
        await tester.tap(changed);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text(local.set));
        await tester.tap(find.text(local.set));
        await tester.pumpAndSettle();
        expect(values, hasLength(before + 1));
        expect(
          music
              ? (values.last as TranscodeMusicDownloadModel).container
              : (values.last as TranscodeDownloadModel).container,
          music ? MusicContainer.flac : VideoContainer.webm,
        );
        expect(
          music
              ? (values.last as TranscodeMusicDownloadModel).enabled
              : (values.last as TranscodeDownloadModel).enabled,
          isTrue,
        );
      }
      expect(cancels, 2);
    });

    testWidgets('$music dismissal or switching server while choosing format cannot schedule a download', (
      tester,
    ) async {
      final jobs = _Downloads();
      final container = ProviderContainer.test(
        overrides: [syncProvider.overrideWith((ref) => jobs), userProvider.overrideWith(_Session.new)],
      );
      final item = SyncedItem(
        id: 'test',
        userId: 'one',
        itemModel: music
            ? AudioModel.fromBaseDto(const BaseItemDto(id: 'test', name: 'Music'), null)
            : MovieModel.fromBaseDto(const BaseItemDto(id: 'test', name: 'Film'), null),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: _host(SyncFileButton(syncedItem: item)),
        ),
      );
      Future<AppLocalizations> open() async {
        await tester.longPress(find.byType(IconButton));
        // The in-flight control below the dialog is deliberately still busy.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        return AppLocalizations.of(tester.element(find.byType(Switch)));
      }

      await open();
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(jobs.calls, isEmpty);
      await open();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(jobs.calls, isEmpty);
      final local = await open();
      await tester.tap(find.text(local.set));
      await tester.pumpAndSettle();
      expect(jobs.calls, hasLength(1));
      expect(jobs.calls.single.$2?.enabled, music ? null : true);
      expect(jobs.calls.single.$3?.enabled, music ? true : null);
      await open();
      final session = container.read(userProvider.notifier) as _Session;
      session.switchServer();
      await tester.pump();
      if (find.byType(Dialog).evaluate().isNotEmpty) await tester.tap(find.text(local.set));
      await tester.pumpAndSettle();
      expect(jobs.calls, hasLength(1));
      await open();
      session.switchServer('a');
      session.switchServer('b');
      await tester.pump();
      if (find.byType(Dialog).evaluate().isNotEmpty) await tester.tap(find.text(local.set));
      await tester.pumpAndSettle();
      expect(jobs.calls, hasLength(1));
      await open();
      container.read(serverUrlProvider.notifier).state = 'https://server.invalid';
      await tester.pump();
      if (find.byType(Dialog).evaluate().isNotEmpty) await tester.tap(find.text(local.set));
      await tester.pumpAndSettle();
      expect(jobs.calls, hasLength(1));
    });
  }

  testWidgets('batch sync checks current user, filters unrelated items and checks again on confirm', (tester) async {
    final jobs = _Downloads();
    final container = ProviderContainer.test(
      overrides: [syncProvider.overrideWith((ref) => jobs), userProvider.overrideWith(_Session.new)],
    );
    final root = SyncedItem(
      id: 'group',
      userId: 'one',
      itemModel: MovieModel.fromBaseDto(const BaseItemDto(id: 'test', name: 'Film'), null),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: _host(
          SyncOptionsButton(
            syncedItem: root,
            children: [
              root.copyWith(id: 'part'),
              root.copyWith(id: 'other', userId: 'two'),
            ],
          ),
        ),
      ),
    );
    final local = AppLocalizations.of(tester.element(find.byType(SyncOptionsButton)));
    Future<void> open() async {
      await tester.tap(find.byType(SyncOptionsButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text(local.syncAllFiles));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
    }

    await open();
    (container.read(userProvider.notifier) as _Session).switchServer();
    await tester.pump();
    await tester.tap(find.text(local.sync));
    await tester.pumpAndSettle();
    expect(jobs.calls, isEmpty);
    await open();
    await tester.tap(find.text(local.sync));
    await tester.pumpAndSettle();
    expect(jobs.calls.map((e) => e.$1), ['part']);
  });

  testWidgets('a stale batch delete cannot reach disk and the new menu targets the right user only', (tester) async {
    final dir = Directory.systemTemp.createTempSync('sync-options');
    final file = File('${dir.path}/fake-media')..writeAsStringSync('data');
    addTearDown(() {
      file.deleteSync();
      dir.deleteSync();
    });
    final jobs = _Downloads();
    final container = ProviderContainer.test(
      overrides: [syncProvider.overrideWith((ref) => jobs), userProvider.overrideWith(_Session.new)],
    );
    final root = SyncedItem(id: 'parent', userId: 'one');
    final item = SyncedItem(id: 'owned', userId: 'one', path: dir.path, videoFileName: 'fake-media', fileSize: 4);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: _host(
          SyncOptionsButton(
            syncedItem: root,
            children: [
              item,
              item.copyWith(id: 'other', userId: 'two'),
            ],
          ),
        ),
      ),
    );
    final local = AppLocalizations.of(tester.element(find.byType(SyncOptionsButton)));
    for (final stale in [true, false]) {
      await tester.tap(find.byType(SyncOptionsButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text(local.syncDeleteAll));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      if (stale) (container.read(userProvider.notifier) as _Session).switchServer();
      await tester.pump();
      await tester.tap(find.text(local.delete));
      await tester.pumpAndSettle();
      expect(jobs.deleted, stale ? <String>[] : ['owned']);
    }
  });

  testWidgets('a settings row builds its choices once for touch or remote input', (tester) async {
    for (final input in [InputDevice.touch, InputDevice.dPad]) {
      int visits = 0;
      await tester.pumpWidget(
        ProviderScope(
          child: _host(
            SettingsListTileEnum(
              label: const Text('Quality'),
              current: '1080',
              itemBuilder: (context) {
                visits++;
                return [ItemActionButton(label: const Text('480')), ItemActionButton(label: const Text('1080'))];
              },
            ),
            input: input,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(visits, 1);
    }
  });

  testWidgets('remote Enter opens choices from a focused row and Escape leaves the draft untouched', (tester) async {
    final changes = <Object>[];
    await tester.pumpWidget(
      ProviderScope(
        child: _host(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showTranscodeSettingsPopup(
                context: context,
                current: TranscodeDownloadModel.fromDefaults(),
                onChanged: changes.add,
              ),
              child: const Text('open'),
            ),
          ),
          input: InputDevice.dPad,
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    SettingsListTileEnum? selected() =>
        FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<SettingsListTileEnum>();
    for (int i = 0; i < 5 && selected() == null; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    expect(selected(), isNotNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(ListView), findsWidgets);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(ListView), findsNothing);
    expect(find.byType(Switch), findsOneWidget);
    expect(changes, isEmpty);
  });
}
