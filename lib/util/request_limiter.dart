import 'dart:async';
import 'dart:collection';

/// Bounds concurrent requests across overlapping refreshes of one provider.
/// Callers recheck the account and request generation inside [run].
class RequestLimiter {
  RequestLimiter(int limit) : assert(limit > 0), _available = limit;

  int _available;
  final _waiting = Queue<Completer<void>>();

  Future<T> run<T>(Future<T> Function() request) async {
    if (_available > 0) {
      _available--;
    } else {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    }
    try {
      return await request();
    } finally {
      if (_waiting.isEmpty) {
        _available++;
      } else {
        _waiting.removeFirst().complete();
      }
    }
  }
}
