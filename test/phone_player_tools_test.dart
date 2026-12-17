import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/providers/phone_player_preferences.dart';
import 'package:jms/screens/video_player/components/phone_player_tools.dart';
import 'package:jms/services/remote_control/remote_control_models.dart';
import 'package:jms/services/remote_media_session.dart';

void main() {
  test('phone swipe zone, handedness, speed and per-user per-title zoom persist', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final p = PhonePreferencesController(prefs, 'a');
    await p.configure(sensitivity: 2, area: .25, hand: PhoneHand.left);
    await p.setZoom('movie', PhoneZoom.cinema);
    final a = PhonePreferences.read(prefs, 'phone.zoom.a');
    expect(a.accepts(200, 800), isTrue);
    expect(a.accepts(400, 800), isFalse);
    expect(a.accepts(612, 800), isTrue);
    expect(a.hand, PhoneHand.left);
    expect(a.sensitivity, 2);
    expect(a.zoom['movie'], PhoneZoom.cinema);
    expect(PhonePreferences.read(prefs, 'phone.zoom.b').zoom, isEmpty);
    final private = PhonePreferencesController(prefs, null);
    await private.setZoom('movie', PhoneZoom.fill);
    expect(PhonePreferences.read(prefs, 'phone.zoom.a').zoom['movie'], PhoneZoom.cinema);
    await p.setZoom('movie', PhoneZoom.automatic);
    expect(PhonePreferences.read(prefs, 'phone.zoom.a').zoom, isEmpty);
  });
  testWidgets('locked surface intercepts taps and provides a recoverable unlock control', (tester) async {
    int taps = 0, unlocks = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(onTap: () => taps++),
              LockedPhoneScreen(unlock: () => unlocks++),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Unlock'), findsNothing);
    await tester.tapAt(const Offset(150, 130));
    await tester.pump();
    expect(taps, 0);
    await tester.tap(find.text('Unlock'));
    expect(unlocks, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  test('lock screen commands are bound to a session and seek stays within the media', () async {
    const t = RemoteTarget(
      id: 's',
      deviceId: 'd',
      name: 'TV',
      userId: 'u',
      binding: RemotePlaybackBinding(itemId: 'i', mediaSourceId: 'm', playbackId: 'p'),
      positionTicks: 150000000,
      durationTicks: 200000000,
      paused: false,
      canSeek: true,
    );
    var active = true;
    final actions = <RemoteAction>[];
    final session = RemoteMediaSession(t, (_) => active, (a) async => actions.add(a), () {});
    await session.pause();
    await session.fastForward();
    active = false;
    await session.play();
    active = true;
    session.close();
    await session.play();
    expect(actions.map((a) => a.type), [RemoteActionType.pause, RemoteActionType.seek]);
    expect(actions.last.position, const Duration(seconds: 20));
  });
}
