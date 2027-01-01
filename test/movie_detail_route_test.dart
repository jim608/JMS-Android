import 'package:auto_route/auto_route.dart';
import 'package:chopper/chopper.dart';
import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/models/syncing/sync_settings_model.dart';
import 'package:jms/providers/connectivity_provider.dart' as network;
import 'package:jms/providers/items/movies_details_provider.dart';
import 'package:jms/providers/settings/home_settings_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/routes/auto_router.gr.dart';
import 'package:jms/routes/nested_details_screen.dart';
import 'package:jms/screens/details_screens/components/overview_header.dart';
import 'package:jms/screens/shared/detail_load_state.dart';
import 'package:jms/screens/shared/media/components/media_play_button.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/widgets/shared/enum_selection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

enum _Load { cached, firstOpen, retry }

class _Connection extends network.ConnectivityStatus {
  @override
  network.ConnectionState build() => network.ConnectionState.wifi;

  @override
  Future<void> checkConnectivity({bool immediate = false}) async {}
}

class _FixtureMovieDetails extends MovieDetails {
  _FixtureMovieDetails(this.movie, this.load);

  final MovieModel movie;
  final _Load load;
  int calls = 0;

  @override
  MovieModel? build(String arg) => load == _Load.cached ? movie : null;

  @override
  Future<Response?> fetchDetails(ItemBaseModel item) async {
    calls++;
    if (load == _Load.retry && calls == 1) throw StateError('fixture failure');
    state ??= movie;
    return null;
  }
}

class _NoDownloads extends StateNotifier<SyncSettingsModel>
    implements SyncNotifier {
  _NoDownloads() : super(SyncSettingsModel());

  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => null;

  @override
  Stream<SyncedItem?> watchItem(String id) => Stream.value(null);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final classic in [false, true]) {
    final variants = ValueVariant<_Load>(_Load.values.toSet());
    testWidgets(
      'phone opens a movie with playback controls, classic=$classic',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 780);
        addTearDown(tester.view.reset);
        final movie =
            MovieModel.fromBaseDto(
              const BaseItemDto(
                id: 'movie',
                name: '海邊電影院',
                type: BaseItemKind.movie,
                overview: '電影簡介',
              ),
              null,
            ).copyWith(
              mediaStreams: MediaStreamsModel(
                versionStreams: [
                  VersionStreamModel(
                    name: '修復版',
                    index: 0,
                    defaultAudioStreamIndex: 1,
                    defaultSubStreamIndex: -1,
                    videoStreams: [],
                    audioStreams: [
                      AudioStreamModel.no(index: 1, displayTitle: '國語'),
                    ],
                    subStreams: [],
                  ),
                ],
              ),
            );
        final details = _FixtureMovieDetails(movie, variants.currentValue!);
        final router = RootStackRouter.build(
          routes: [
            NamedRouteDef(
              name: 'TestHome',
              path: '/',
              builder: (context, _) => Scaffold(
                body: TextButton(
                  onPressed: () =>
                      DetailsRoute(id: movie.id, item: movie).push(context),
                  child: const Text('Open movie'),
                ),
              ),
            ),
            NamedRouteDef(
              name: DetailsRoute.name,
              path: '/details',
              builder: (_, route) {
                final args = route.argsAs<DetailsRouteArgs>();
                return DetailsScreen(id: args.id, item: args.item);
              },
            ),
          ],
        );
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          router.dispose();
        });
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              movieDetailsProvider(
                movie.id,
              ).overrideWith(() => details),
              network.connectivityStatusProvider.overrideWith(_Connection.new),
              classicInterfaceProvider.overrideWithValue(classic),
              syncProvider.overrideWith((_) => _NoDownloads()),
            ],
            child: MaterialApp.router(
              theme: ThemeData.dark(),
              locale: const Locale.fromSubtags(
                languageCode: 'zh',
                scriptCode: 'Hant',
              ),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates:
                  JmsLocalizations.localizationsDelegates,
              routerConfig: router.config(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(padding: const EdgeInsets.only(top: 28, bottom: 20)),
                child: AdaptiveLayout(
                  data: const AdaptiveLayoutModel(
                    viewSize: ViewSize.phone,
                    layoutMode: LayoutMode.single,
                    inputDevice: InputDevice.touch,
                    platform: TargetPlatform.android,
                    isDesktop: false,
                    posterDefaults: PosterDefaults(size: 240, ratio: .55),
                    controller: {},
                    sideBarWidth: 0,
                    topBarHeight: 0,
                    statusBarHeight: 28,
                  ),
                  child: child!,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open movie'));
        if (details.load != _Load.cached) {
          // Pull-to-refresh starts after the first frames of the route.
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 16));
          final status = find.byType(DetailLoadState);
          expect(details.calls, 0);
          expect(tester.widget<DetailLoadState>(status).loading, isTrue);
          expect(find.byIcon(Icons.error_outline), findsNothing);
          if (details.load == _Load.retry) {
            await tester.pumpAndSettle();
            expect(details.calls, 1);
            expect(tester.widget<DetailLoadState>(status).loading, isFalse);
            expect(find.textContaining('fixture failure'), findsNothing);
            await tester.tap(find.byIcon(Icons.refresh));
          }
        }
        await tester.pumpAndSettle();
        expect(details.calls, details.load == _Load.retry ? 2 : 1);
        expect(find.byType(DetailLoadState), findsNothing);

        expect(tester.takeException(), isNull);
        expect(find.text('海邊電影院').hitTestable(), findsOneWidget);
        expect(find.byType(MediaPlayButton).hitTestable(), findsOneWidget);
        final header = find.byType(OverviewHeader);
        final labels = AppLocalizations.of(tester.element(header));
        for (final label in [labels.addAsFavorite, labels.markAsWatched, labels.moreOptions]) {
          expect(find.descendant(of: header, matching: find.byTooltip(label)), findsOneWidget);
        }
        expect(tester.widget<MediaPlayButton>(find.byType(MediaPlayButton)).cinematic, !classic);
        if (!classic) {
          expect(tester.getSize(find.byType(MediaPlayButton)).width, greaterThanOrEqualTo(164));
          expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
        }
        expect(find.byType(EnumBox), findsNWidgets(classic ? 3 : 2));
        final back = find.ancestor(of: find.byType(BackButtonIcon), matching: find.byType(IconButton));
        final backShape = tester.widget<IconButton>(back).style?.shape?.resolve({});
        if (!classic) expect(backShape, isA<StadiumBorder>());
        final titleTop = tester.getTopLeft(find.text('海邊電影院')).dy;
        if (classic) {
          expect(titleTop, greaterThan(300));
        } else {
          expect(titleTop, greaterThan(tester.getBottomLeft(find.byType(BackButtonIcon)).dy));
          expect(titleTop, lessThan(180));
          expect(tester.getBottomLeft(find.byType(MediaPlayButton)).dy, lessThan(390));
        }

        final streams = tester.widget<OverviewHeader>(find.byType(OverviewHeader)).mediaStreamHelper!;
        final selected = streams.mediaStream.copyWith(defaultAudioStreamIndex: 1);
        streams.onItemChanged!(selected);
        await tester.pumpAndSettle();
        streams.onItemChanged!(streams.mediaStream);
        await tester.pumpAndSettle();
        expect(tester.widget<OverviewHeader>(find.byType(OverviewHeader)).mediaStreamHelper?.mediaStream, same(selected));
        await tester.tap(find.byType(BackButtonIcon));
        await tester.pumpAndSettle();
        expect(find.text('Open movie'), findsOneWidget);
        expect(() => streams.onItemChanged!(streams.mediaStream), returnsNormally);
      },
      variant: variants,
    );
  }
}
