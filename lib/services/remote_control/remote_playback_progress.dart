/// Player.play() is an intent. In particular, a web browser can reject the
/// request after it returns. Do not report a new or resumed video as playing
/// until the backend actually advances its clock.
class RemotePlaybackProgress {
  Duration? _previous;
  bool _advanced = false;

  bool get paused => !_advanced;

  void reset() {
    _previous = null;
    _advanced = false;
  }

  void observe(
    Duration position, {
    required bool playing,
    required bool buffering,
  }) {
    if (!playing) {
      reset();
      return;
    }
    final previous = _previous;
    _previous = position;
    if (_advanced || buffering || previous == null) return;
    // A resume seek can jump minutes without decoding a frame.
    final change = position - previous;
    _advanced = change > Duration.zero && change <= const Duration(seconds: 2);
  }
}
