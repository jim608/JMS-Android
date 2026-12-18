import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/providers/playback_tuning_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/services/playback_comparison.dart';
import 'package:jms/services/playback_health.dart';
import 'package:jms/services/playback_performance.dart';
import 'package:jms/services/playback_tuning.dart';
import 'package:jms/util/bitrate_helper.dart';
import 'package:jms/util/diagnostic_event.dart';
import 'package:jms/util/subtitle_offset.dart';
import 'package:jms/util/subtitle_sync.dart';

VideoStreamModel _video({String codec = 'av1', int width = 3840}) =>
    VideoStreamModel(
      name: 'title',
      codec: codec,
      isDefault: true,
      isExternal: false,
      index: 0,
      videoDoViTitle: null,
      videoRangeType: null,
      bitRate: 20000000,
      width: width,
      height: 1080,
      frameRate: 24,
    );

const _stable = (
  decoder: DiagnosticDecoder.hardware,
  subtitle: DiagnosticSubtitle.ass,
  ambient: AmbientWork.reduced,
);
FrameCounters _frames(int value) =>
    (decoder: DiagnosticDecoder.hardware, decoderDrops: 0, outputDrops: value);

void main() {
  test('unknown and private identifiers never enter a profile key', () {
    expect(playbackBucket(_video()), 'av1.uhd');
    expect(playbackBucket(_video(codec: 'title/secret')), isNull);
    expect(playbackBucket(_video(codec: 'H265', width: 1920)), 'hevc.hd');
    expect(parsePlaybackProfile('missing.format'), isNull);
    expect(parsePlaybackProfile('hardware.not-a-codec.normal'), isNull);
  });
  test(
    'learning is opt in, local, codec bounded, erasable, and can be switched off',
    () async {
      SharedPreferences.setMockInitialValues({'unrelated': true});
      final prefs = await SharedPreferences.getInstance();
      final scope = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(scope.dispose);
      final memory = scope.read(playbackTuningProvider.notifier);
      await memory.remember(_video(), _stable);
      expect(prefs.getKeys(), {'unrelated'});
      await memory.setLearning(true);
      await memory.setSaver(true);
      await memory.remember(_video(), _stable);
      expect(memory.lookup(_video()), _stable);
      expect(memory.lookup(_video(width: 1920)), isNull);
      expect(memory.lookup(_video(codec: 'avc')), isNull);
      await memory.setLearning(false);
      expect(memory.lookup(_video()), isNull);
      await memory.clearProfiles();
      await memory.setLearning(true);
      expect(memory.lookup(_video()), isNull);
      expect(scope.read(playbackTuningProvider).mobileSaver, isTrue);
      expect(prefs.getBool('unrelated'), isTrue);
    },
  );
  test('steady samples require continuity and real decoder evidence', () {
    final run = SmoothPlayback();
    for (final drops in [0, 0, 0, null, 0, 0, 0, 1, 0, 0, 0]) {
      expect(run.sample(_stable, drops), isNull);
    }
    expect(run.sample(_stable, 0), _stable);
    expect(run.sample(_stable, 0), isNull);
    run.reset();
    for (int i = 0; i < 6; i++) {
      expect(
        run.sample((
          decoder: DiagnosticDecoder.unknown,
          subtitle: DiagnosticSubtitle.ass,
          ambient: AmbientWork.normal,
        ), 0),
        isNull,
      );
    }
  });
  test(
    'mobile limit respects lower caps and is never imposed on home, small or unknown sources',
    () {
      Bitrate limit({
        bool mobile = true,
        bool enabled = true,
        int? rate = 9000000,
        Bitrate max = Bitrate.original,
      }) => mobilePlaybackLimit(
        configured: max,
        cellular: mobile,
        enabled: enabled,
        sourceBitrate: rate,
      );
      expect(limit(), Bitrate.b6Mbps);
      expect(limit(max: Bitrate.b3Mbps), Bitrate.b3Mbps);
      expect(limit(mobile: false), Bitrate.original);
      expect(limit(enabled: false), Bitrate.original);
      expect(limit(rate: 6000000), Bitrate.original);
      expect(limit(rate: null), Bitrate.original);
      expect(
        forecastPlayback(_video(), limit(), browser: false),
        PlaybackForecast.bandwidth,
      );
      expect(
        forecastPlayback(_video(), Bitrate.original, browser: false),
        PlaybackForecast.direct,
      );
      expect(
        forecastPlayback(
          _video(codec: 'mpeg2video'),
          Bitrate.original,
          browser: true,
        ),
        PlaybackForecast.compatibility,
      );
      expect(
        forecastPlayback(null, limit(), browser: true),
        PlaybackForecast.unknown,
      );
    },
  );
  test(
    'format learning respects off, explicit tracks, language and ambiguity',
    () {
      final tracks = [
        SubStreamModel.no(index: 2, language: 'zh', codec: 'ass'),
        SubStreamModel.no(index: 5, language: 'zh', codec: 'subrip'),
      ];
      int? choose({int? index = 2, bool explicit = false}) =>
          preferredTextTrack(
            selected: index,
            tracks: tracks,
            learned: DiagnosticSubtitle.srt,
            explicit: explicit,
          );
      expect(choose(), 5);
      expect(choose(index: -1), -1);
      expect(choose(index: null), isNull);
      expect(choose(explicit: true), 2);
      tracks.add(SubStreamModel.no(index: 6, language: 'zh', codec: 'srt'));
      expect(choose(), 2);
      tracks.removeRange(1, 3);
      tracks.add(SubStreamModel.no(index: 5, language: 'en', codec: 'srt'));
      expect(choose(), 2);
    },
  );
  test(
    'ASS and SSA parse custom columns, ignore drawings and preserve commas',
    () {
      final lines = parseSubtitleLines(r'''[Script Info]
[Events]
Format: Marked, End, Start, Text
Comment: 0,0:00:04.80,0:00:02.00,not spoken
Dialogue: 0,0:00:04.80,0:00:02.05,{\i1}Hello,\Nthere
Dialogue: 0,0:00:04.80,0:00:02.05,{\k10}Hello,\Nthere
Dialogue: 0,0:00:04.80,0:00:03.10,{\p1}m 0 0 l 4 4{\p0}
Dialogue: 0,0:00:02.10,0:00:01.25,First''');
      expect(lines, [
        (start: const Duration(milliseconds: 1250), text: 'First'),
        (start: const Duration(milliseconds: 2050), text: 'Hello, there'),
      ]);
    },
  );
  test(
    'unsupported native ASS response falls back to same-server SRT',
    () async {
      final extensions = <String>[];
      final client = MockClient((req) async {
        expect(req.url.host, 'test.invalid');
        extensions.add(req.url.pathSegments.last);
        return req.url.path.endsWith('ass')
            ? http.Response('missing', 404)
            : http.Response('1\n00:00:01,000 --> 00:00:02,000\nLine\n', 200);
      });
      addTearDown(client.close);
      final lines = await loadSubtitleLines(
        client,
        server: Uri.parse('https://test.invalid'),
        headers: const {},
        itemId: 'item',
        sourceId: 'source',
        index: 4,
        externalCodec: 'ASS',
      );
      expect(lines.single.text, 'Line');
      expect(extensions, ['Stream.ass', 'Stream.srt']);
    },
  );
  test(
    'two-point drift interpolates, seeks backwards, and clears for manual edits and track changes',
    () async {
      final controller = SubtitleOffsetController(write: (_, _) async {});
      addTearDown(controller.dispose);
      controller.setAvailable(primary: true, secondary: true);
      await controller.bindTrack(2);
      await controller.bindTrack(3, secondary: true);
      Duration s(int value) => Duration(seconds: value);
      expect(await controller.markLine(s(10), s(1)), isTrue);
      expect(await controller.markLine(s(25), s(2)), isFalse);
      expect(await controller.markLine(s(110), s(8)), isFalse);
      expect(await controller.markLine(s(110), s(2)), isTrue);
      controller.followPosition(s(210));
      await controller.idle;
      expect(controller.primary, s(3));
      expect(controller.secondary, Duration.zero);
      controller.followPosition(s(60));
      await controller.idle;
      expect(controller.primary, const Duration(milliseconds: 1500));
      await controller.setOffset(s(-1));
      expect(controller.correcting(), isFalse);
      controller.followPosition(s(110));
      await controller.idle;
      expect(controller.primary, s(-1));
      await controller.markLine(s(110), s(2));
      await controller.bindTrack(5);
      expect(controller.hasAnchor(), isFalse);
      expect(controller.primary, Duration.zero);
    },
  );
  test(
    'A/B measures the same six seconds, excluding seek and measuring stalls separately',
    () async {
      var clock = Duration.zero;
      var position = const Duration(seconds: 12);
      var dropped = 0;
      var stalls = 0;
      final seeks = <Duration>[];
      final passes = <ReplayPass>[];
      final result = await comparePlayback(
        ambient: true,
        subtitles: true,
        status: () =>
            (position: position, playing: true, buffering: stalls > 0),
        counters: () async => _frames(dropped),
        seek: (target) async {
          position = target;
          seeks.add(target);
          dropped += 10;
        },
        prepare: (pass) async => passes.add(pass),
        current: () => true,
        cancelled: () => false,
        clock: () => clock,
        wait: (dt) async {
          clock += dt;
          if (stalls > 0) {
            stalls--;
            return;
          }
          position += dt;
          if (position == const Duration(seconds: 9)) {
            dropped += passes.length;
            if (passes.length == 1) stalls = 2;
          }
        },
      );
      expect(seeks, List.filled(3, const Duration(seconds: 6)));
      expect(result.map((r) => r.pass), ReplayPass.values);
      expect(result.map((r) => r.drops), [1, 2, 3]);
      expect(result.map((r) => r.buffering.inMilliseconds), [300, 0, 0]);
      expect(position, const Duration(seconds: 12));
    },
  );
  test(
    'cancellation restores position but new media or external seeks take precedence',
    () async {
      for (final replaced in [false, true]) {
        var position = const Duration(seconds: 20);
        var stop = false;
        final result = await comparePlayback(
          ambient: true,
          subtitles: false,
          status: () => (position: position, playing: true, buffering: false),
          counters: () async => null,
          seek: (target) async => position = target,
          prepare: (_) async {},
          current: () => !(stop && replaced),
          cancelled: () => stop,
          wait: (dt) async {
            stop = true;
          },
        );
        expect(result, isEmpty);
        expect(position, Duration(seconds: replaced ? 14 : 20));
      }
      expect(replayDrops(null, _frames(3)), isNull);
      expect(replayDrops(_frames(3), _frames(1)), isNull);
    },
  );
}
