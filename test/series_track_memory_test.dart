import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/models/items/media_streams_model.dart';
import 'package:jms/providers/series_track_memory_provider.dart';
import 'package:jms/util/subtitle_offset.dart';
import 'package:jms/util/subtitle_offset_preference.dart';
import 'package:jms/util/subtitle_sync.dart';

SubStreamModel sub(
  int index,
  String name,
  String language, {
  String codec = 'srt',
}) => SubStreamModel(
  name: name,
  title: name,
  id: 'track-$index',
  displayTitle: name,
  language: language,
  index: index,
  codec: codec,
  isDefault: false,
  isExternal: true,
  url: 'https://fixture.invalid/private',
);
AudioStreamModel audio(int index, String language) => AudioStreamModel.no(
  index: index,
  language: language,
  name: 'Stereo',
  displayTitle: 'Stereo',
  codec: 'aac',
);

MediaStreamsModel episode(List<SubStreamModel> subs) => MediaStreamsModel(
  defaultAudioStreamIndex: 1,
  defaultSubStreamIndex: 3,
  versionStreams: [
    VersionStreamModel(
      name: 'cut',
      index: 0,
      id: 'source',
      defaultAudioStreamIndex: 1,
      defaultSubStreamIndex: 3,
      videoStreams: const [],
      audioStreams: [audio(1, 'en'), audio(7, 'ja')],
      subStreams: subs,
    ),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late SeriesTrackMemory memory;
  late SeriesTracks tracks;
  final primary = sub(8, '[Team B] S01E01 繁體', 'chi');
  final secondary = sub(4, 'English', 'eng');
  final following = episode([
    sub(3, '[Team A] S01E02 繁體', 'zh-TW'),
    sub(8, '[Team B] S01E02 简体', 'zh-CN'),
    sub(9, '[Team B] S01E02 繁體', 'zh-TW'),
    sub(12, 'English', 'en'),
  ]);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    memory = SeriesTrackMemory(prefs, 'server-fixture', 'user-fixture');
    expect(memory.forSeries('test-series'), isNull);
    await memory.setEnabled(true);
    tracks = memory.forSeries('test-series')!;
  });

  test(
    'cold open chooses group and language after reordering and preserves both timing channels',
    () async {
      await tracks.remember(SeriesTrack.audio, audio(2, 'jpn'));
      await tracks.remember(
        SeriesTrack.primary,
        primary,
        offset: const Duration(milliseconds: 310),
      );
      await tracks.remember(
        SeriesTrack.secondary,
        secondary,
        primary: primary,
        offset: const Duration(milliseconds: -500),
      );
      final next = SeriesTrackMemory(
        prefs,
        'server-fixture',
        'user-fixture',
      ).forSeries('test-series')!;
      final restored = next.apply(following);
      final sparse = episode([]);
      expect(next.resolveSource(sparse, following)?.defaultSubStreamIndex, 9);
      expect(next.resolveSource(sparse.copyWith(defaultSubStreamIndex: -1), following)?.defaultSubStreamIndex, -1);
      expect(restored.defaultAudioStreamIndex, 7);
      expect(restored.defaultSubStreamIndex, 9);
      expect(next.secondary(restored)?.index, 12);
      expect(
        next
            .offset(SeriesTrack.primary, restored.subStreams, 9)
            ?.inMilliseconds,
        310,
      );
      expect(
        next
            .offset(SeriesTrack.secondary, restored.subStreams, 12)
            ?.inMilliseconds,
        -500,
      );
      expect(next.offset(SeriesTrack.primary, restored.subStreams, 3), isNull);
      expect(
        next
            .apply(following.copyWith(defaultSubStreamIndex: -1))
            .defaultSubStreamIndex,
        -1,
      );
      final raw = prefs
          .getKeys()
          .map((k) => '$k=${prefs.get(k)}')
          .join();
      for (final private in [
        'Team B',
        'fixture',
        'test-series',
        'track-',
        'https://',
      ]) {
        expect(raw, isNot(contains(private)));
      }
    },
  );
  test(
    'Off, ambiguity and missing tracks never promote a secondary to primary',
    () async {
      await tracks.remember(SeriesTrack.secondary, secondary, primary: primary);
      final ambiguous = episode([
        sub(3, 'English', 'eng'),
        sub(5, primary.name, 'chi'),
        sub(6, primary.name, 'chi'),
      ]);
      expect(tracks.apply(ambiguous).defaultSubStreamIndex, 3);
      expect(tracks.secondary(ambiguous), isNull);
      await tracks.remember(SeriesTrack.secondary, SubStreamModel.no());
      expect(tracks.secondary(tracks.apply(following)), isNull);
      await tracks.remember(SeriesTrack.primary, SubStreamModel.no());
      await tracks.remember(SeriesTrack.audio, AudioStreamModel.no());
      expect(tracks.apply(following).defaultSubStreamIndex, -1);
      expect(tracks.apply(following).defaultAudioStreamIndex, -1);
    },
  );
  test(
    'private mode, account and server boundaries, opt out and clear invalidate stale callbacks',
    () async {
      await tracks.remember(SeriesTrack.primary, primary);
      expect(
        SeriesTrackMemory(
          prefs,
          'server-fixture',
          'user-fixture',
          private: true,
        ).forSeries('test-series'),
        isNull,
      );
      expect(
        SeriesTrackMemory(
          prefs,
          'server-fixture',
          'other',
        ).forSeries('test-series'),
        isNull,
      );
      expect(
        SeriesTrackMemory(
          prefs,
          'other',
          'user-fixture',
        ).forSeries('test-series'),
        isNull,
      );
      expect(memory.forSeries('other')!.has(SeriesTrack.primary), false);
      await memory.setEnabled(false);
      expect(memory.forSeries('test-series'), isNull);
      await memory.setEnabled(true);
      await memory.clear();
      await tracks.remember(SeriesTrack.primary, primary);
      expect(memory.forSeries('test-series')!.has(SeriesTrack.primary), false);
    },
  );
  test(
    'specific file timing overrides series and cannot overwrite the series',
    () async {
      final exact = SubtitleOffsetPreference.forTrack(
        prefs,
        serverId: 'server',
        userId: 'account',
        itemId: 'item',
        mediaSourceId: 'source',
        streamIndex: 8,
        secondary: false,
      )!;
      final preference = exact.withSeries(
        const Duration(milliseconds: 100),
        (value) => tracks.remember(SeriesTrack.primary, primary, offset: value),
      );
      final controller = SubtitleOffsetController(write: (_, _) async {})
        ..setAvailable(primary: true, secondary: false);
      expect(await controller.bindTrack(8, preference: preference), isTrue);
      expect(controller.primary.inMilliseconds, 100);
      expect(controller.isRemembered(), isFalse);
      await controller.setOffset(const Duration(milliseconds: 200));
      await controller.setRemembered(true);
      await controller.setOffset(const Duration(milliseconds: 400));
      expect(
        tracks.offset(SeriesTrack.primary, [primary], 8)?.inMilliseconds,
        200,
      );
      expect(exact.read()?.inMilliseconds, 400);
      await controller.resetForMedia();
      controller.setAvailable(primary: true, secondary: false);
      await controller.bindTrack(8, preference: preference);
      expect(controller.primary.inMilliseconds, 400);
      controller.dispose();
    },
  );

  const srt =
      '1\r\n00:00:01,000 --> 00:00:02,000\r\n<i>前句</i>\r\n\r\n'
      '2\r\n00:00:06,200 --> 00:00:07,000\r\nnow\r\nline\r\n\r\n'
      '3\r\n00:00:08,100 --> 00:00:09,000\r\nnext\r\n\r\n'
      '4\r\n00:02:08,100 --> 00:02:09,000\r\ntoo late\r\n';
  test(
    'synchronization uses real nearby lines and absolute delay from captured time',
    () async {
      final client = MockClient((request) async {
        expect(
          request.url.toString(),
          'https://fixture.invalid/path/Videos/item/source/Subtitles/5/0/Stream.srt',
        );
        expect(request.followRedirects, false);
        return http.Response.bytes(utf8.encode(srt), 200);
      });
      final lines = await loadSubtitleLines(
        client,
        server: Uri.parse('https://fixture.invalid/path/'),
        headers: const {},
        itemId: 'item',
        sourceId: 'source',
        index: 5,
      );
      const anchor = Duration(milliseconds: 7000);
      final choices = nearbySubtitleLines(
        lines,
        anchor,
        const Duration(milliseconds: 300),
      );
      expect(choices.map((cue) => cue.text), ['前句', 'now line', 'next']);
      expect((anchor - choices[1].start).inMilliseconds, 800);
      expect((anchor - choices[2].start).inMilliseconds, -1100);
      expect(() => parseSubtitleLines('no timestamps'), throwsFormatException);
      client.close();
    },
  );
  test(
    'invalid source, redirects and oversized responses fail closed',
    () async {
      var status = 302;
      final client = MockClient(
        (request) async =>
            http.Response(status == 200 ? 'x' * 2100000 : '', status),
      );
      Future<List<SubtitleLine>> load(String source) => loadSubtitleLines(
        client,
        server: Uri.parse('https://fixture.invalid'),
        headers: const {},
        itemId: 'id',
        sourceId: source,
        index: 2,
      );
      await expectLater(load('../other'), throwsFormatException);
      await expectLater(load('source'), throwsFormatException);
      status = 200;
      await expectLater(load('source'), throwsFormatException);
      client.close();
    },
  );
}
