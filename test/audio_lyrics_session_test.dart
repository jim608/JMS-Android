import 'dart:async';
import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/account_model.dart';
import 'package:jms/models/credentials_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/syncing/sync_item.dart';
import 'package:jms/models/syncing/sync_settings_model.dart';
import 'package:jms/providers/account_reset.dart';
import 'package:jms/providers/api_provider.dart';
import 'package:jms/providers/audio_lyrics_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/sync_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/util/item_base_model/item_base_model_extensions.dart';
import 'package:jms/widgets/shared/item_actions.dart';

class _Service extends Fake implements JellyService {
  final calls = <String?>[];
  final replies = <Completer<Response<LyricDto?>>>[];
  @override
  Future<Response<LyricDto?>> audioItemIdLyricsGet({required String? itemId}) {
    calls.add(itemId);
    final future = Completer<Response<LyricDto?>>();
    replies.add(future);
    return future.future;
  }

  void reply(String text, {int? index, int status = 200}) => replies[index ?? replies.length - 1].complete(
    Response<LyricDto?>(http.Response('', status), LyricDto(lyrics: [LyricLine(text: text, start: 100)])),
  );
}

class _Api extends JellyApi {
  _Api(this.service);
  final JellyService service;
  @override
  JellyService build() => service;
}

class _User extends User {
  @override
  AccountModel build() => AccountModel(
    name: 'Fixture',
    id: 'first',
    avatar: '',
    lastUsed: DateTime.utc(2026),
    credentials: CredentialsModel(url: 'https://music.example.invalid'),
  );

  void restart() => ref.resetAccountViews();

  void select(String id, {String token = ''}) => state = state!.copyWith(
    id: id,
    credentials: state!.credentials.copyWith(token: token),
  );
}

class _NoDownloads extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _NoDownloads() : super(SyncSettingsModel());

  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => null;

  @override
  Stream<SyncedItem?> watchItem(String id) => Stream.value(null);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late ProviderContainer scope;
  late _Service api;
  AudioLyricsNotifier owner() => scope.read(audioLyricsProvider.notifier);
  AudioLyricsState current() => scope.read(audioLyricsProvider);

  setUp(() {
    api = _Service();
    scope = ProviderContainer.test(
      overrides: [
        jellyApiProvider.overrideWith(() => _Api(api)),
        userProvider.overrideWith(_User.new),
        serverUrlProvider.overrideWith((_) => 'https://one.example.invalid'),
        syncProvider.overrideWith((_) => _NoDownloads()),
      ],
    );
  });

  void change(String reason) {
    final user = scope.read(userProvider.notifier) as _User;
    switch (reason) {
      case 'account':
        user.select('second');
      case 'ABA':
        user
          ..select('second')
          ..select('first');
      case 'credentials':
        user.select('first', token: 'another');
      case 'server':
        scope.read(serverUrlProvider.notifier).state = 'https://two.example.invalid';
      case 'restart':
        user.restart();
    }
  }

  for (final reason in ['account', 'ABA', 'credentials', 'server', 'restart']) {
    test('clear cached text and late responses on $reason', () async {
      final previous = owner().loadForTrack('same');
      api.reply('first-only');
      await previous;
      expect(current().lines.first.text, 'first-only');
      final late = owner().loadForTrack('slow');
      change(reason);
      expect(current().itemId, isNull);
      api.reply('late');
      await late;
      expect(current().hasLyrics, isFalse);
      final next = owner().loadForTrack('same');
      expect(api.calls, ['same', 'slow', 'same']);
      api.reply('other');
      await next;
      expect(current().lines.first.text, 'other');
    });
  }

  for (final throws in [true, false]) {
    test('a failed request is retryable and leaves no stale text, throws=$throws', () async {
      final first = owner().loadForTrack('same');
      if (throws) {
        api.replies.single.completeError(StateError('private-original'));
      } else {
        api.reply('private-original', status: 403);
      }
      await first;
      expect(current().loading, isFalse);
      expect(current().hasLyrics, isFalse);
      final retry = owner().loadForTrack('same');
      expect(api.calls, hasLength(2));
      api.reply('ok');
      await retry;
      expect(current().lines.first.text, 'ok');
    });
  }

  test('a late failure must not remove the next track or keep a stale cache', () async {
    final old = owner().loadForTrack('one');
    final next = owner().loadForTrack('two');
    api.reply('good');
    await next;
    api.replies.first.completeError(StateError('private-original'));
    await old;
    expect(current().itemId, 'two');
    expect(current().lines.single.text, 'good');
  });

  test('only the most recent 16 successfully loaded tracks stay in the session', () async {
    for (var i = 0; i < 20; i++) {
      final request = owner().loadForTrack('item-$i');
      api.reply('row-$i');
      await request;
    }
    await owner().loadForTrack('item-10');
    expect(api.calls, hasLength(20));
    final first = owner().loadForTrack('item-0');
    expect(api.calls, hasLength(21));
    api.reply('refetched');
    await first;
    expect(current().lines.single.text, 'refetched');
  });

  Future<BuildContext> open(WidgetTester tester) async {
    final song = AudioModel.fromBaseDto(const BaseItemDto(id: 'same', name: 'fixture', type: BaseItemKind.audio), null);
    late BuildContext home;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(
          localizationsDelegates: JmsLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                home = context;
                return TextButton(
                  onPressed: () {
                    final buttons = song.generateActions(context, ref).whereType<ItemActionButton>();
                    final lyrics = buttons.firstWhere((e) => e.label is Text && (e.label! as Text).data == 'Lyrics');
                    lyrics.action!();
                  },
                  child: const Text('open'),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(AlertDialog), findsOneWidget);
    return home;
  }

  testWidgets('the player and a responsive preview share one request for the same song', (tester) async {
    final first = owner().loadForTrack('same');
    await open(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pump();
    expect(api.calls, ['same']);
    api.reply('one-visible');
    await first;
    await tester.pumpAndSettle();
    expect(find.text('one-visible'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('a follow toggle in a pending load never strands the loading indicator', () async {
    final song = owner().loadForTrack('one');
    owner().detachSync();
    api.reply('available');
    await song;
    expect(current().loading, isFalse);
    expect(current().lines.single.text, 'available');
    expect(current().autoFollow, isFalse);
  });

  testWidgets('missing offline lines are empty while a server failure can be retried', (tester) async {
    await open(tester);
    api.reply('server-detail', status: 503);
    await tester.pumpAndSettle();
    expect(find.text('server-detail'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(api.calls, ['same', 'same']);
    api.reply('offline-unavailable', status: 404);
    await tester.pumpAndSettle();
    expect(find.text('No synced lyrics available'), findsOneWidget);
    expect(find.text('offline-unavailable'), findsNothing);
    expect(find.text('Retry'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('switching accounts clears a ready text dialog on top', (tester) async {
    final first = owner().loadForTrack('same');
    api.reply('visible');
    await first;
    await open(tester);
    expect(find.text('visible'), findsOneWidget);
    change('credentials');
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('visible'), findsNothing);
  });

  for (final ready in [true, false]) {
    testWidgets('an open preview cannot survive an account restart or close another route, ready=$ready', (
      tester,
    ) async {
      if (ready) {
        final initial = owner().loadForTrack('same');
        api.reply('first-only');
        await initial;
      }
      final home = await open(tester);
      if (ready) expect(find.text('first-only'), findsOneWidget);
      unawaited(
        showDialog<void>(
          context: home,
          builder: (context) => const AlertDialog(title: Text('newer route')),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      change('restart');
      await tester.pump();
      if (!ready) api.reply('first-only');
      await tester.pumpAndSettle();
      expect(find.text('newer route'), findsOneWidget);
      Navigator.of(home).pop();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('first-only'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
