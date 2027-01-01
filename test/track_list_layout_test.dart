import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/models/syncing/sync_settings_model.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/screens/shared/media/track_list.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/poster_defaults.dart';

class _Viewer extends User {
  @override
  AccountModel? build() => null;
}

class _Downloads extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _Downloads() : super(SyncSettingsModel());

  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => null;
  @override
  Stream<SyncedItem?> watchItem(String id) => Stream.value(null);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _title = '長曲名與副標題';
const _artist = '演出者名稱';

Future<void> _show(WidgetTester tester, double width, double scale) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 800);
  addTearDown(tester.view.reset);
  const locale = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
  final isPhone = width < 600;
  final songs = [
    for (final name in [_title, 'Another'])
      AudioModel.fromBaseDto(
        dto.BaseItemDto(
          id: name,
          name: name,
          type: dto.BaseItemKind.audio,
          artistItems: const [dto.NameGuidPair(id: 'artist', name: _artist)],
          album: '專輯名稱',
          albumId: 'album',
          runTimeTicks: 1850000000,
        ),
        null,
      ),
  ];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        userProvider.overrideWith(_Viewer.new),
        syncProvider.overrideWith((_) => _Downloads()),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: const [locale],
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: AdaptiveLayout(
              data: AdaptiveLayoutModel(
                viewSize: isPhone ? ViewSize.phone : ViewSize.desktop,
                layoutMode: LayoutMode.single,
                inputDevice: isPhone ? InputDevice.touch : InputDevice.pointer,
                isDesktop: !isPhone,
                platform: isPhone ? TargetPlatform.android : TargetPlatform.windows,
                posterDefaults: const PosterDefaults(size: 240, ratio: .55),
                controller: const {},
                sideBarWidth: 0,
                topBarHeight: 0,
                statusBarHeight: 0,
              ),
              child: Scaffold(
                body: SingleChildScrollView(
                  child: TrackList(tracks: songs, showSyncStatus: true, padding: const EdgeInsets.all(16)),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('music headers use the selected language and keep sorting working', (tester) async {
    await _show(tester, 1280, 1);
    for (final word in ['名稱', '專輯', '播放次數', '時間']) {
      expect(find.text(word), findsOneWidget);
    }
    expect(tester.getTopLeft(find.text(_title)).dy, lessThan(tester.getTopLeft(find.text('Another')).dy));
    await tester.tap(find.text('名稱'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Another')).dy, lessThan(tester.getTopLeft(find.text(_title)).dy));
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 390.0, 600.0, 768.0]) {
    testWidgets('track names remain readable next to sync status at double text size and width $width', (tester) async {
      await _show(tester, width, 2);
      final title = tester.getRect(find.text(_title));
      expect(title.width, greaterThanOrEqualTo(110));
      expect(title.bottom, lessThanOrEqualTo(tester.getTopLeft(find.text(_artist).first).dy));
      expect(find.textContaining('03:05'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });
  }
}
