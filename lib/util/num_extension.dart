import 'dart:math';

extension DoubleExtension on double {
  double roundTo(int places) {
    num mod = pow(10.0, places);
    return ((this * mod).round().toDouble() / mod);
  }
}
