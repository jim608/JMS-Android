import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/episode_model.dart';
import 'package:jms/models/items/movie_model.dart';
import 'package:jms/providers/remote_control_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/services/remote_control/remote_control_models.dart';
import 'package:jms/widgets/shared/remote_control_entry.dart';

const _idle = RemoteTarget(id: 'tv', deviceId: 'display', name: 'Living room', userId: 'owner', canOpenItem: true);
const _old = RemoteTarget(id: 'old', deviceId: 'old-display', name: 'Legacy', userId: 'owner');

RemoteTarget _playing(String item, {String id = 'tv', bool subtitles = true}) => RemoteTarget(
  id: id,
  deviceId: 'display',
  name: 'Living room',
  userId: 'owner',
  canOpenItem: true,
  supportsSubtitles: subtitles,
  binding: RemotePlaybackBinding(itemId: item, mediaSourceId: 'source', playbackId: 'jms-remote-$item'),
  paused: false,
  canSeek: true,
  positionTicks: 1300000000,
  durationTicks: 18000000000,
);

final _movie = MovieModel.fromBaseDto(
  const dto.BaseItemDto(
    id: 'movie',
    name: 'Blue',
    runTimeTicks: 18000000000,
    userData: dto.UserItemDataDto(playbackPositionTicks: 1300000000),
  ),
  null,
);

EpisodeModel _episode({bool available = true}) => EpisodeModel.fromBaseDto(
  dto.BaseItemDto(
    id: 'episode',
    seriesId: 'series',
    seriesName: 'JMS Show',
    name: 'The next chapter',
    parentIndexNumber: 1,
    indexNumber: 2,
    locationType: available ? dto.LocationType.filesystem : dto.LocationType.virtual,
  ),
  null,
);

class _User extends User {
  @override
  AccountModel build() => AccountModel(
    name: 'Owner',
    id: 'owner',
    avatar: '',
    lastUsed: DateTime.utc(2026),
    credentials: CredentialsModel(
      url: 'https://fixture.example.invalid',
      token: 'synthetic-only',
      serverId: 'server',
      deviceId: 'phone',
    ),
  );
}

class _Controls extends RemoteControlNotifier {
  _Controls(super.ref, List<RemoteTarget> targets) {
    state = RemoteControlViewState(controller: RemoteControlState(targets: targets));
  }
  final sent = <(RemoteTarget, String, Duration)>[];
  final commands = <RemoteAction>[];
  @override
  Future<void> startController() async {}
  @override
  Future<void> stopController() async {}
  @override
  Future<void> openItem(RemoteTarget target, String itemId, Duration position) async {
    sent.add((target, itemId, position));
    publish(target, RemoteCommandStatus.accepted, opening: itemId);
  }

  void publish(RemoteTarget target, RemoteCommandStatus status, {String? opening}) {
    state = state.copyWith(
      controller: RemoteControlState(targets: [target], target: target, status: status, openingItemId: opening),
    );
  }

  @override
  Future<void> dispatch(RemoteAction action) async {
    commands.add(action);
  }
}

Future<_Controls> _mount(
  WidgetTester tester,
  ItemBaseModel item,
  List<RemoteTarget> targets, {
  Locale locale = const Locale('en'),
  double scale = 1,
}) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  final container = ProviderContainer(
    overrides: [
      userProvider.overrideWith(_User.new),
      remoteControlProvider.overrideWith((ref) => _Controls(ref, targets)),
    ],
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        supportedLocales: [locale],
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: Center(child: RemotePlayButton(item: item)),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container.read(remoteControlProvider.notifier) as _Controls;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('same-name devices show the same code in the picker and replacement confirmation', (tester) async {
    final selected = _playing('old-item');
    const other = RemoteTarget(
      id: 'second',
      deviceId: 'second-display',
      name: 'Living room',
      userId: 'owner',
      canOpenItem: true,
    );
    final controls = await _mount(tester, _movie, [other, selected], scale: 1.4);
    await _tap(tester, find.byTooltip('Play on another device'));
    expect(find.text(other.deviceCode), findsOneWidget);
    await _tap(tester, find.text(selected.deviceCode));
    await _tap(tester, find.text('Play from start'));
    expect(find.textContaining('Living room · ${selected.deviceCode}'), findsOneWidget);
    expect(controls.sent, isEmpty);
    await _tap(tester, find.text('Confirm playback'));
    expect(controls.sent.single, (selected, 'movie', Duration.zero));
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty picker explains receiver setup in Traditional Chinese', (tester) async {
    await _mount(tester, _movie, [], locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'));
    await _tap(tester, find.byTooltip('在其他裝置播放'));
    expect(find.textContaining('從首頁「更多」或導覽列開啟「遠端遙控」'), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
  });

  testWidgets('long duplicate names keep the matching device code visible on a narrow screen', (tester) async {
    const name = 'Long household media center name with multiple browsers';
    const first = RemoteTarget(id: 'a', deviceId: 'alpha', name: name, userId: 'owner', canOpenItem: true);
    const next = RemoteTarget(id: 'b', deviceId: 'bravo', name: name, userId: 'owner', canOpenItem: true);
    final controls = await _mount(tester, _movie, [first, next], scale: 1.8);
    await _tap(tester, find.byTooltip('Play on another device'));
    await _tap(tester, find.text(next.deviceCode));
    await _tap(tester, find.text('Play from start'));
    expect(controls.sent.single, (next, 'movie', Duration.zero));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the movie shortcut only offers capable devices and never opens the local player', (tester) async {
    final controls = await _mount(tester, _movie, [_old, _idle]);
    await _tap(tester, find.byTooltip('Play on another device'));
    expect(find.text('Blue'), findsOneWidget);
    expect(find.text('Legacy'), findsNothing);
    await _tap(tester, find.text('Living room'));
    expect(controls.sent, isEmpty);
    await _tap(tester, find.text('Resume at 2:10'));
    expect(controls.sent, [(_idle, 'movie', const Duration(seconds: 130))]);
    expect(find.byType(Slider), findsNothing);
    expect(find.textContaining('waiting for'), findsOneWidget);
    expect(find.text('Play from start'), findsNothing);
    expect(find.text('Resume at 2:10'), findsNothing);
    controls.publish(_playing('other'), RemoteCommandStatus.accepted, opening: 'movie');
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsNothing);
    controls.publish(_playing('movie', subtitles: false), RemoteCommandStatus.confirmed);
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsOneWidget);
    expect(find.text('Subtitles'), findsNothing);
    await _tap(tester, find.text('Pause'));
    expect(controls.commands.single.type, RemoteActionType.pause);
  });

  testWidgets('switching an active device requires confirmation and sends the episode ID', (tester) async {
    final playing = _playing('other');
    final controls = await _mount(
      tester,
      _episode(),
      [playing],
      locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      scale: 1.3,
    );
    await _tap(tester, find.byTooltip('在其他裝置播放'));
    expect(find.textContaining('JMS Show'), findsOneWidget);
    await _tap(tester, find.text('Living room'));
    await _tap(tester, find.text('從頭播放'));
    await _tap(tester, find.text('取消'));
    expect(controls.sent, isEmpty);
    await _tap(tester, find.text('從頭播放'));
    await _tap(tester, find.text('確認播放'));
    expect(controls.sent, [(playing, 'episode', Duration.zero)]);
    controls.publish(_playing('episode'), RemoteCommandStatus.confirmed);
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsOneWidget);
    expect(find.text('字幕'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changed playback before confirmation cancels the handoff', (tester) async {
    final controls = await _mount(tester, _movie, [_playing('other')]);
    await _tap(tester, find.byTooltip('Play on another device'));
    await _tap(tester, find.text('Living room'));
    await _tap(tester, find.text('Play from start'));
    controls.publish(_playing('changed'), RemoteCommandStatus.idle);
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Confirm playback'));
    expect(controls.sent, isEmpty);
    expect(find.textContaining('device or video changed'), findsOneWidget);
  });

  testWidgets('missing or unaired episodes do not offer a remote launch', (tester) async {
    await _mount(tester, _episode(available: false), [_idle]);
    expect(find.byIcon(Icons.cast), findsNothing);
  });

  testWidgets('unrelated playback reports do not hand over the controls', (tester) async {
    final controls = await _mount(tester, _movie, [_idle]);
    await _tap(tester, find.byTooltip('Play on another device'));
    await _tap(tester, find.text('Living room'));
    await _tap(tester, find.text('Play from start'));
    for (final target in [_playing('movie', id: 'different'), _playing('other')]) {
      controls.publish(target, RemoteCommandStatus.confirmed);
      await tester.pumpAndSettle();
      expect(find.byType(Slider), findsNothing);
      expect(find.textContaining('Confirmed by'), findsNothing);
    }
    expect(controls.sent.single, (_idle, 'movie', Duration.zero));
  });

  testWidgets('unknown playback outcome requires a fresh device choice before retrying', (tester) async {
    final controls = await _mount(tester, _movie, [_idle]);
    await _tap(tester, find.byTooltip('Play on another device'));
    await _tap(tester, find.text('Living room'));
    await _tap(tester, find.text('Play from start'));
    controls.publish(_idle, RemoteCommandStatus.unknown);
    await tester.pumpAndSettle();
    expect(find.textContaining('No confirmation'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);
    expect(find.text('Play from start'), findsNothing);
    expect(controls.sent, hasLength(1));
    await _tap(tester, find.text('Living room'));
    expect(find.text('Play from start'), findsOneWidget);
    expect(controls.sent, hasLength(1));
  });
}
