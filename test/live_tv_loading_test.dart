import 'dart:async';

import 'package:chopper/chopper.dart' show Response;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/screens/live_tv/live_tv_guide.dart';
import 'package:jms/screens/video_player/components/video_player_guide_wrapper.dart';
import 'package:jms/screens/live_tv/live_tv_screen.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/util/themes_data.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/items/channel_model.dart';
import 'package:jms/models/playback/tv_playback_model.dart';
import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/wrappers/media_control_wrapper.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/dashboard_provider.dart';
import 'package:jms/providers/jellyfin_websocket_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/live_tv_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

Response<T> _ok<T>(T body) => Response(http.Response('', 200), body);

class _Api extends JellyApi {
  _Api(this.create);

  final JellyService Function(Ref) create;

  @override
  JellyService build() => create(ref);
}

class _SignedIn extends User {
  @override
  AccountModel build() => AccountModel(
    name: 'Account',
    id: 'account',
    avatar: '',
    lastUsed: DateTime.utc(2026),
    credentials: CredentialsModel(),
  );
}

typedef _Query = Response<BaseItemDtoQueryResult>;
typedef _Request = ({List<String> ids, DateTime from, DateTime to});

class _Service implements JellyService {
  int channelCount = 16;
  int itemLookups = 0;
  @override
  Future<Response<ItemBaseModel>> usersUserIdItemsItemIdGet({String? itemId}) async {
    itemLookups++;
    return Response(http.Response('', 404), null);
  }

  final channels = <int?>[];
  final guide = <_Request>[];
  Future<_Query> Function(_Request)? load;
  Future<_Query> Function()? channelList;
  int active = 0;
  int peak = 0;

  @override
  Future<_Query> liveTvChannelsGet({int? limit}) async {
    channels.add(limit);
    if (channelList != null) return channelList!();
    return _ok(
      BaseItemDtoQueryResult(
        items: List.generate(
          channelCount,
          (i) => BaseItemDto(id: 'c$i', name: 'Station $i', type: BaseItemKind.tvchannel),
        ),
      ),
    );
  }

  @override
  Future<_Query> liveTvChannelPrograms({
    required List<String> channelIds,
    DateTime? minStartDate,
    DateTime? maxStartDate,
    DateTime? minEndDate,
    DateTime? maxEndDate,
  }) async {
    final request = (ids: channelIds, from: minEndDate!, to: maxStartDate!);
    guide.add(request);
    active++;
    if (peak < active) peak = active;
    try {
      return load == null ? _programs(request) : await load!(request);
    } finally {
      active--;
    }
  }

  @override
  dynamic noSuchMethod(Invocation call) {
    switch (call.memberName) {
      case #usersUserIdViewsGet:
        return Future.value(
          _ok(
            const BaseItemDtoQueryResult(
              items: [BaseItemDto(id: 'tv', name: 'Live', collectionType: CollectionType.livetv)],
            ),
          ),
        );
      case #usersUserIdItemsLatestGet:
        return Future.value(_ok(<BaseItemDto>[]));
      case #usersUserIdItemsResumeGet:
      case #showsNextUpGet:
      case #usersUserIdItemsGet:
        return Future.value(_ok(const BaseItemDtoQueryResult(items: [])));
      default:
        return super.noSuchMethod(call);
    }
  }
}

_Query _programs(_Request r, {String prefix = 'show', bool unlinked = false}) => _ok(
  BaseItemDtoQueryResult(
    items: [
      for (final id in r.ids.reversed)
        BaseItemDto(
          id: '$prefix-$id',
          type: BaseItemKind.program,
          name: 'Now $id',
          channelId: (unlinked || id == 'c0') ? null : id,
          parentId: !unlinked && id == 'c0' ? id : null,
          startDate: r.from,
          endDate: r.to,
        ),
    ],
  ),
);

_Query _error(int status) => Response(http.Response('', status), null);

ProviderContainer _libraryContainer(_Service api) {
  final container = ProviderContainer(
    overrides: [
      jellyApiProvider.overrideWith(() => _Api((_) => api)),
      jellyfinWebSocketProvider.overrideWith((_) => const Stream.empty()),
      userProvider.overrideWith(_SignedIn.new),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('native station requests reuse the visible guide and ignore removed channels', () async {
    final api = _Service();
    final scope = _libraryContainer(api);
    final wrapper = MediaControlsWrapper(ref: scope.read(Provider<Ref>((ref) => ref)));
    final guide = scope.read(liveTvProvider.notifier);
    final list = await guide.fetchDashboard();
    final program = (await guide.fetchPrograms(list.channels.first)).single;
    final first = await wrapper.fetchProgramsForChannel('c0');
    expect(first.single.channelId, 'c0');
    expect(first.single.id, program.id);
    expect(first.single.startMs, program.startDate.millisecondsSinceEpoch);
    expect(first.single.endMs, program.endDate.millisecondsSinceEpoch);
    expect(api.itemLookups, 0);
    expect(api.guide, hasLength(1));
    expect(await wrapper.fetchProgramsForChannel('deleted'), isEmpty);
    expect(api.guide, hasLength(1));
  });

  test('native station queries share in-flight guide rows without duplicating metadata', () async {
    final api = _Service();
    final scope = _libraryContainer(api);
    final wrapper = MediaControlsWrapper(ref: scope.read(Provider<Ref>((ref) => ref)));
    final requests = await Future.wait(List.generate(10, (i) => wrapper.fetchProgramsForChannel('c${i % 5}')));
    expect(requests.map((r) => r.single.channelId), List.generate(10, (i) => 'c${i % 5}'));
    expect(api.itemLookups, 0);
    expect(api.guide, hasLength(1));
    expect(api.channels, hasLength(1));
  });

  for (final restart in [false, true]) {
    testWidgets('late guide data cannot retune a replacement player, same channel: $restart', (tester) async {
      final gate = Completer<_Query>();
      final api = _Service()
        ..channelCount = 2
        ..load = (r) => gate.future;
      final scope = _libraryContainer(api);
      final readRef = Provider<Ref>((ref) => ref);
      final ref = scope.read(readRef);
      TvPlaybackModel player(String id) {
        final channel = ChannelModel.fromBaseDto(BaseItemDto(id: id), null);
        return TvPlaybackModel(channel: channel, item: channel);
      }

      final old = player('c0');
      final fresh = player(restart ? 'c0' : 'c1');
      scope.read(playBackModel.notifier).state = old;
      old.startTracking(ref);
      try {
        await tester.pump();
        expect(api.guide, hasLength(1));
        old.stopTracking();
        scope.read(playBackModel.notifier).state = fresh;
        gate.complete(_programs(api.guide.single, prefix: 'old'));
        await tester.pump();
        expect(scope.read(playBackModel), same(fresh));
        api.load = null;
        fresh.startTracking(ref);
        await tester.pump();
        expect((scope.read(playBackModel) as TvPlaybackModel).currentProgram?.channelId, fresh.channel.id);
      } finally {
        old.stopTracking();
        fresh.stopTracking();
      }
    });
  }

  Future<void> mount(
    WidgetTester tester,
    ProviderContainer scope,
    Widget child, {
    double scale = 1.0,
    bool controllerMode = false,
    Size size = const Size(390, 620),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final theme = ThemeData.light();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => AdaptiveLayout(
            data: AdaptiveLayoutModel(
              viewSize: controllerMode ? ViewSize.tablet : ViewSize.phone,
              layoutMode: LayoutMode.single,
              inputDevice: controllerMode ? InputDevice.dPad : InputDevice.touch,
              controllerMode: controllerMode,
              platform: controllerMode ? TargetPlatform.linux : TargetPlatform.android,
              isDesktop: controllerMode,
              posterDefaults: const PosterDefaults(size: 280, ratio: .55),
              controller: const {},
              sideBarWidth: 0,
              topBarHeight: 0,
              statusBarHeight: 0,
            ),
            child: ThemesData(light: theme, dark: theme, child: child!),
          ),
          home: Scaffold(body: child),
        ),
      ),
    );
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets('a guide response arriving after horizontal scroll stays aligned', (tester) async {
    final gate = Completer<_Query>();
    final api = _Service()
      ..channelCount = 1
      ..load = (r) => gate.future;
    final scope = _libraryContainer(api);
    final header = ScrollController();
    addTearDown(header.dispose);
    await mount(tester, scope, LiveTvGuide(horizontalScrollController: header));
    header.jumpTo(3240);
    gate.complete(_programs(api.guide.single));
    await tester.pumpAndSettle();
    final scrolls = tester.widgetList<SingleChildScrollView>(find.byType(SingleChildScrollView));
    expect(scrolls, hasLength(2));
    expect(scrolls.last.controller!.offset, header.offset);
  });

  testWidgets('handheld guide selects a safe control and Back closes only the guide', (tester) async {
    final scope = _libraryContainer(_Service()..channelCount = 3);
    final channel = ChannelModel.fromBaseDto(const BaseItemDto(id: 'c0', name: 'Channel'), null);
    scope.read(playBackModel.notifier).state = TvPlaybackModel(channel: channel, item: channel);
    var closed = 0;
    await mount(tester, scope, TvGuidePanel(closeGuide: () => closed++),
        controllerMode: true, size: const Size(1280, 800));
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(find.byIcon(Icons.close))).hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(closed, 1);
  }, variant: const TargetPlatformVariant({TargetPlatform.linux}));

  for (final size in [const Size(844, 390), const Size(390, 620)]) {
    testWidgets('in-player schedule fits long titles and ignores playback ticks $size', (tester) async {
      final api = _Service()..channelCount = 3;
      final scope = _libraryContainer(api);
      final channel = ChannelModel.fromBaseDto(BaseItemDto(id: 'c0', name: 'Channel with a lengthy title ' * 4), null);
      final player = TvPlaybackModel(channel: channel, item: channel);
      scope.read(playBackModel.notifier).state = player;
      bool closed = false;
      await mount(tester, scope, TvGuidePanel(closeGuide: () => closed = true), size: size, scale: 2);
      expect(tester.takeException(), isNull);
      final first = tester.widget<LiveTvGuide>(find.byType(LiveTvGuide));
      for (int i = 0; i < 5; i++) {
        scope.read(playBackModel.notifier).state = player.copyWith(position: Duration(seconds: i));
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(tester.widget<LiveTvGuide>(find.byType(LiveTvGuide)), same(first));
      await tester.tapAt(tester.getTopLeft(find.text('Now c1').last) + const Offset(12, 4));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Station 1'), findsNWidgets(2));
      await tester.tap(find.byTooltip('Close'));
      await tester.pump();
      expect(closed, isTrue);
    });
  }

  testWidgets('channel list has separate failure, retry, and empty states and a back action', (tester) async {
    final api = _Service()..channelList = (() async => _error(503));
    final scope = _libraryContainer(api);
    await mount(tester, scope, const LiveTvScreen(), scale: 2);
    expect(find.byType(BackButton), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    api.channelList = null;
    api.channelCount = 0;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('No items to show'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(api.channels, hasLength(2));
  });

  testWidgets('a failed row retries once on demand and remains accessible at large text', (tester) async {
    final api = _Service()
      ..channelCount = 1
      ..load = (r) async => _error(503);
    final scope = _libraryContainer(api);
    await mount(tester, scope, const LiveTvScreen(), scale: 2);
    expect(api.guide, hasLength(1));
    expect(find.text('Retry'), findsOneWidget);
    api.load = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(api.guide, hasLength(2));
    expect(find.text('Now c0'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('new rows align after jumping hundreds of channels, including after header replacement', (tester) async {
    final api = _Service()..channelCount = 400;
    final scope = _libraryContainer(api);
    final master = ScrollController();
    final next = ScrollController();
    addTearDown(master.dispose);
    addTearDown(next.dispose);
    await mount(tester, scope, LiveTvGuide(horizontalScrollController: master));
    master.jumpTo(1750);
    await tester.pump();
    final vertical = tester.widget<ListView>(find.byType(ListView)).controller!;
    vertical.jumpTo(90 * 360);
    await tester.pumpAndSettle();
    final rows = find.byType(SingleChildScrollView);
    expect(rows, findsWidgets);
    final lanes = tester.widgetList<SingleChildScrollView>(rows).map((w) => w.controller!).where((c) => c != master);
    expect(lanes.length, inInclusiveRange(2, 20));
    expect(lanes.every((c) => c.offset == 1750), isTrue);
    expect(api.guide.expand((g) => g.ids).toSet().length, lessThan(48));
    lanes.first.jumpTo(2410);
    await tester.pump();
    expect(master.offset, 2410);
    await mount(tester, scope, LiveTvGuide(horizontalScrollController: next));
    next.jumpTo(1170);
    await tester.pumpAndSettle();
    final positions = tester.widgetList<SingleChildScrollView>(rows).map((w) => w.controller!.offset);
    expect(positions, everyElement(1170));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('dense 16 hour schedules only mount nearby programme cards while scrolling', (tester) async {
    final api = _Service()
      ..channelCount = 1
      ..load = (r) async => _ok(
        BaseItemDtoQueryResult(
          items: List.generate(
            96,
            (i) => BaseItemDto(
              id: 'p$i',
              channelId: 'c0',
              name: 'Title $i',
              startDate: r.from.add(Duration(minutes: i * 10)),
              endDate: r.from.add(Duration(minutes: (i + 1) * 10)),
            ),
          ),
        ),
      );
    final scope = _libraryContainer(api);
    final master = ScrollController();
    addTearDown(master.dispose);
    await mount(tester, scope, LiveTvGuide(horizontalScrollController: master));
    expect(find.text('Title 0'), findsWidgets);
    expect(find.text('Title 72'), findsNothing);
    master.jumpTo(7200);
    await tester.pumpAndSettle();
    expect(find.text('Title 72'), findsWidgets);
    expect(find.text('Title 0'), findsNothing);
    expect(api.guide, hasLength(1));
  });

  test('home previews request just the first channels and one grouped programme query', () async {
    final api = _Service();
    final container = _libraryContainer(api);
    await container.read(dashboardProvider.notifier).refreshDashboard();
    await Future<void>.delayed(Duration.zero);
    final channels = container.read(dashboardProvider).activePrograms.cast<ChannelModel>();
    expect(channels, hasLength(16));
    for (final channel in channels) {
      expect(channel.programs.single.id, 'show-${channel.id}');
    }
    expect(api.channels, [16]);
    expect(api.guide, hasLength(1));
    expect(api.guide.single.ids, hasLength(16));
  });

  test('initial guide and simultaneous refresh share the same pending list', () async {
    final api = _Service();
    final guide = _libraryContainer(api).read(liveTvProvider.notifier);
    await Future.wait(List.generate(8, (_) => guide.fetchDashboard()));
    expect(api.channels, [null]);
    await guide.fetchDashboard();
    expect(api.channels, hasLength(2));
  });

  test('visible rows share calls and load to the actual end of the 16 hour timeline', () async {
    final api = _Service();
    final container = _libraryContainer(api);
    final guide = container.read(liveTvProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    final state = container.read(liveTvProvider);
    final items = await Future.wait([
      ...state.channels.take(8).map(guide.fetchPrograms),
      guide.fetchPrograms(state.channels.first),
    ]);
    expect(items.last.single.id, 'show-c0');
    expect(api.guide, hasLength(1));
    expect(api.guide.single.from, state.startDate.toUtc());
    expect(api.guide.single.to, state.endDate.toUtc());
    expect(state.endDate.difference(state.startDate), const Duration(hours: 16));
    expect(container.read(liveTvProvider).loadingChannelIds, isEmpty);
    expect(container.read(liveTvProvider).loadedChannelIds, hasLength(8));
    expect((await guide.fetchPrograms(state.channels.first)).single.id, 'show-c0');
    expect(api.guide, hasLength(1));
  });

  for (final code in [400, 414, 0]) {
    test('bounded fallback for incompatible batch $code keeps correct playback IDs', () async {
      final api = _Service()
        ..load = (r) async {
          if (r.ids.length > 1 && code > 0) return _error(code);
          await Future<void>.delayed(Duration.zero);
          return _programs(r, unlinked: true);
        };
      final container = _libraryContainer(api);
      final guide = container.read(liveTvProvider.notifier);
      await Future<void>.delayed(Duration.zero);
      final rows = container.read(liveTvProvider).channels.take(7);
      final items = await Future.wait(rows.map(guide.fetchPrograms));
      expect(api.guide, hasLength(8));
      expect(api.peak, inInclusiveRange(1, 4));
      expect(items.map((p) => p.single.channel.id), rows.map((c) => c.id));
    });
  }

  for (final code in [401, 403, 503, 0]) {
    test('failed programme request $code allows retry without request fanout', () async {
      final api = _Service()
        ..load = (r) async {
          if (code == 0) throw StateError('connection');
          return _error(code);
        };
      final container = _libraryContainer(api);
      final guide = container.read(liveTvProvider.notifier);
      await Future<void>.delayed(Duration.zero);
      final rows = container.read(liveTvProvider).channels.take(6);
      final items = await Future.wait(rows.map(guide.fetchPrograms));
      expect(items.every((e) => e.isEmpty), isTrue);
      expect(api.guide, hasLength(1));
      expect(container.read(liveTvProvider).loadingChannelIds, isEmpty);
      expect(container.read(liveTvProvider).loadedChannelIds, isEmpty);
      api.load = null;
      expect((await guide.fetchPrograms(rows.first)).single.id, 'show-c0');
      expect(api.guide, hasLength(2));
    });
  }

  for (final server in [false, true]) {
    test('an old batch cannot overwrite a fresh list or session, server=$server', () async {
      final gate = Completer<_Query>();
      final api = _Service()..load = (r) => gate.future;
      final container = _libraryContainer(api);
      final guide = container.read(liveTvProvider.notifier);
      await Future<void>.delayed(Duration.zero);
      final pending = guide.fetchPrograms(container.read(liveTvProvider).channels.first);
      await Future<void>.delayed(Duration.zero);
      expect(api.guide, hasLength(1));
      if (server) {
        container.read(serverUrlProvider.notifier).state = 'https://next.example.invalid';
        container.read(liveTvProvider);
        await Future<void>.delayed(Duration.zero);
      } else {
        await guide.fetchDashboard();
      }
      gate.complete(_programs(api.guide.first, prefix: 'secret'));
      expect(await pending, isEmpty);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(liveTvProvider).loadedChannelIds, isEmpty);
      expect(container.read(liveTvProvider).channels.first.programs, isEmpty);
    });
  }
}
