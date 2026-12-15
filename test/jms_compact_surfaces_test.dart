import 'package:chopper/chopper.dart' show Response;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:fladder/l10n/generated/app_localizations.dart';
import 'package:fladder/localization_delegates.dart';
import 'package:fladder/models/account_model.dart';
import 'package:fladder/models/credentials_model.dart';
import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/channel_model.dart';
import 'package:fladder/models/items/channel_program.dart';
import 'package:fladder/models/items/movie_model.dart';
import 'package:fladder/models/live_tv_model.dart';
import 'package:fladder/providers/collections_provider.dart';
import 'package:fladder/providers/connectivity_provider.dart';
import 'package:fladder/providers/crash_log_provider.dart';
import 'package:fladder/providers/items/information_provider.dart';
import 'package:fladder/providers/live_tv_provider.dart';
import 'package:fladder/providers/playlist_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/screens/book_viewer/book_viewer_settings.dart';
import 'package:fladder/screens/collections/add_to_collection.dart';
import 'package:fladder/screens/control_panel/control_livetv_page.dart';
import 'package:fladder/screens/control_panel/widgets/control_panel_info_item.dart';
import 'package:fladder/screens/crash_screen/crash_screen.dart';
import 'package:fladder/screens/live_tv/live_tv_screen.dart';
import 'package:fladder/screens/metadata/info_screen.dart';
import 'package:fladder/screens/photo_viewer/photo_viewer_screen.dart';
import 'package:fladder/screens/playlists/add_to_playlists.dart';
import 'package:fladder/theme.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:fladder/util/poster_defaults.dart';
import 'package:fladder/util/themes_data.dart';
import 'package:fladder/widgets/shared/jms_cinematic_style.dart';

const previewLocale = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
final previewTheme = JmsCinematicStyle.theme(
  FladderTheme.theme(
    FladderTheme.defaultScheme(Brightness.dark),
    DynamicSchemeVariant.tonalSpot,
    locale: previewLocale,
  ),
);

class _User extends User {
  @override
  AccountModel? build() => AccountModel(
    name: 'J M',
    id: '44444444444444444444444444444444',
    incognitoMode: false,
    avatar: '',
    lastUsed: DateTime.utc(2025),
    credentials: CredentialsModel(url: 'https://fixture.example.invalid', serverId: '11111111111111111111111111111111'),
  );
}

// Keep the page widgets real without touching a server, platform log or device.
class _Crash extends CrashLogNotifier {
  @override
  void init() {}
}

class _Library extends BoxSetNotifier {
  _Library(super.ref);
  @override
  Future<void> setItems(List<ItemBaseModel> items) async {}
}

class _Playlist extends PlaylistNotifier {
  _Playlist(super.ref);
  @override
  Future<void> setItems(List<ItemBaseModel> items) async {}
}

class _Info extends InformationNotifier {
  _Info(super.ref);
  @override
  Future<Response> getItemInformation(ItemBaseModel item) async => Response(http.Response('{}', 200), null);
}

class _Tv extends LiveTv {
  @override
  LiveTvModel build() => LiveTvModel(
    startDate: DateTime.utc(2025),
    endDate: DateTime.utc(2025, 1, 1, 16),
    channels: [ChannelModel.fromBaseDto(const BaseItemDto(id: 'alpha', name: 'JMS News', number: '1'), null)],
  );
  @override
  Future<List<ChannelProgram>> fetchPrograms(ChannelModel channelProgram) async => [];
  @override
  Future<List<ChannelProgram>> fetchProgramsForChannel(ChannelModel channelProgram) async => [];
}

void main() {
  for (final (size, scale, lang) in [(const Size(320, 568), 1.6, 'en'), (const Size(844, 390), 1.0, 'zh')]) {
    for (final page in [
      'crash',
      'collection',
      'playlist',
      'book',
      'information',
      'live',
      'photo',
      'guideSettings',
      'serverInfo',
    ]) {
      testWidgets('$page-$size-$lang', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          const MethodChannel('dev.fluttercommunity.plus/connectivity'),
          (_) async => ['wifi'],
        );
        messenger.setMockMethodCallHandler(
          const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
          (_) async => null,
        );
        await tester.runAsync(() async {
          final fonts = FontLoader('NotoSansTC');
          for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
            fonts.addFont(rootBundle.load('assets/fonts/notosanstc/NotoSansTC-$w.ttf'));
          }
          await fonts.load();
        });
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final item = MovieModel.fromBaseDto(
          const BaseItemDto(id: 'mobile-layout-fixture', name: '霧港夜行 · Extended Cut — very long title'),
          null,
        );
        final items = [item, item];
        final scene = switch (page) {
          'crash' => const CrashScreen(),
          'guideSettings' => const ControlLiveTvPage(),
          'serverInfo' => const ControlPanelInfoItem(
            icon: Icon(Icons.storage),
            label: 'Total storage available',
            info: '128.55 GB / 256 GB',
          ),
          'collection' => AddToCollection(items: items),
          'playlist' => AddToPlaylist(items: items),
          'book' => const BookViewerSettingsScreen(),
          'information' => ItemInfoScreen(item: item),
          'live' => const LiveTvScreen(),
          _ => const PhotoViewerScreen(items: []),
        };

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              offlineStateProvider.overrideWithValue(false),
              userProvider.overrideWith(() => _User()),
              sharedPreferencesProvider.overrideWithValue(preferences),
              sharedUtilityProvider.overrideWith((ref) => SharedUtility(ref: ref, sharedPreferences: preferences)),
              crashLogProvider.overrideWith((ref) => _Crash()),
              liveTvProvider.overrideWith(() => _Tv()),
              informationProvider(item.id).overrideWith((ref) => _Info(ref)),
              collectionsProvider.overrideWith((ref) => _Library(ref)),
              playlistProvider.overrideWith((ref) => _Playlist(ref)),
            ],
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: previewTheme,
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: FladderLocalizations.localizationsDelegates,
              locale: lang == 'zh' ? previewLocale : const Locale('en'),
              builder: (context, child) => AdaptiveLayout(
                data: AdaptiveLayoutModel(
                  viewSize: size.width < 600 ? ViewSize.phone : ViewSize.tablet,
                  layoutMode: LayoutMode.single,
                  inputDevice: InputDevice.touch,
                  controllerMode: false,
                  platform: TargetPlatform.android,
                  isDesktop: false,
                  posterDefaults: const PosterDefaults(size: 280, ratio: .55),
                  controller: const {},
                  sideBarWidth: 0,
                  topBarHeight: 0,
                  statusBarHeight: 0,
                ),
                child: ThemesData(light: previewTheme, dark: previewTheme, child: child!),
              ),
              home: Scaffold(body: scene),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull);
        final context = tester.element(find.byWidget(scene));
        final local = AppLocalizations.of(context);
        switch (page) {
          case 'crash':
            expect(find.byType(CloseButton).hitTestable(), findsOneWidget);
          case 'collection':
          case 'playlist':
            expect(find.byType(EditableText).hitTestable(), findsOneWidget);
          case 'photo':
            expect(find.text(local.noItemsToShow), findsOneWidget);
          case 'book':
            await tester.drag(find.byType(ListView).first, const Offset(0, -900));
            await tester.pumpAndSettle();
            expect(find.byType(Switch).last.hitTestable(), findsOneWidget);
          case 'serverInfo':
            expect(find.text('Total storage available').hitTestable(), findsOneWidget);
            expect(find.text('128.55 GB / 256 GB').hitTestable(), findsOneWidget);
          case 'guideSettings':
            await tester.ensureVisible(find.text(local.addProvider));
            await tester.pumpAndSettle();
            expect(find.text(local.addProvider).hitTestable(), findsOneWidget);
          case 'live':
            expect(find.text(local.refresh).hitTestable(), findsOneWidget);
          case 'information':
            expect(find.text(item.name), findsWidgets);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
      }, variant: const TargetPlatformVariant({TargetPlatform.android}));
    }
  }
}
