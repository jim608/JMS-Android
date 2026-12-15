import 'package:flutter_riverpod/legacy.dart';

import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/util/sleep_timer.dart';

final sleepTimerProvider = ChangeNotifierProvider<SleepTimerController>((ref) {
  return SleepTimerController(pause: () => ref.read(videoPlayerProvider).pause());
});
