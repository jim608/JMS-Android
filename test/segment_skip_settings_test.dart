import 'package:flutter_test/flutter_test.dart';

import 'package:jms/models/items/media_segments_model.dart';
import 'package:jms/providers/settings/pigeon_player_settings_provider.dart';
import 'package:jms/src/player_settings_helper.g.dart' as native;
import 'package:jms/util/segment_skip_settings.dart';

void main() {
  test('restored Android settings keep unknown entries separate from OP and ED modes', () {
    for (final mode in SegmentSkip.values) {
      final settings = nativeSegmentSkipSettings({
        MediaSegmentType.intro: mode,
        MediaSegmentType.unknown: SegmentSkip.none,
      });
      expect(settings.length, native.SegmentType.values.length);
      expect(settings[native.SegmentType.intro], switch (mode) {
        SegmentSkip.none => native.SegmentSkip.none,
        SegmentSkip.askToSkip => native.SegmentSkip.ask,
        SegmentSkip.skip => native.SegmentSkip.skip,
        SegmentSkip.skipOnce => native.SegmentSkip.skipOnce,
      });
      expect(settings[native.SegmentType.outro], native.SegmentSkip.ask);
    }
  });

  test('opening and ending each offer exactly off, prompt and automatic', () {
    for (final type in [MediaSegmentType.intro, MediaSegmentType.outro]) {
      expect(selectableSegmentSkipModes(type), [SegmentSkip.none, SegmentSkip.askToSkip, SegmentSkip.skipOnce]);
      expect(displayedSegmentSkipMode(type, null), SegmentSkip.askToSkip);
      expect(displayedSegmentSkipMode(type, SegmentSkip.skip), SegmentSkip.skipOnce);
      expect(displayedSegmentSkipMode(type, SegmentSkip.skipOnce), SegmentSkip.skipOnce);
    }
  });

  test('restoring incomplete settings preserves independent choices and fills prompt defaults', () {
    final restored = completeSegmentSkipSettings({MediaSegmentType.intro: SegmentSkip.none});
    expect(restored[MediaSegmentType.intro], SegmentSkip.none);
    expect(restored[MediaSegmentType.outro], SegmentSkip.askToSkip);
    final changed = {...restored, MediaSegmentType.outro: SegmentSkip.skipOnce};
    expect(changed[MediaSegmentType.intro], SegmentSkip.none);
    expect(changed[MediaSegmentType.outro], SegmentSkip.skipOnce);
  });

  test('other media types retain all existing modes', () {
    expect(selectableSegmentSkipModes(MediaSegmentType.recap), SegmentSkip.values);
    expect(displayedSegmentSkipMode(MediaSegmentType.recap, SegmentSkip.skip), SegmentSkip.skip);
  });
}
