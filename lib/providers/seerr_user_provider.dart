import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:jms/providers/seerr_api_provider.dart';
import 'package:jms/seerr/seerr_models.dart';

part 'seerr_user_provider.g.dart';

@riverpod
class SeerrUser extends _$SeerrUser {
  int _generation = 0;
  Future<SeerrUserModel?>? _pending;
  @override
  SeerrUserModel? build() {
    ref.watch(seerrApiProvider);
    _generation++;
    ref.onDispose(() => _generation++);
    _pending = null;
    refreshUser();
    return null;
  }

  Future<SeerrUserModel?> refreshUser() {
    final generation = _generation;
    return _pending ??= _readUser(generation).whenComplete(() {
      if (generation == _generation) _pending = null;
    });
  }

  Future<SeerrUserModel?> _readUser(int generation) async {
    final link = ref.keepAlive();
    try {
      final response = await ref.read(seerrApiProvider).me();
      if (generation != _generation) return null;
      state = response.isSuccessful ? response.body : null;
      return state;
    } catch (_) {
      if (generation == _generation) state = null;
      return null;
    } finally {
      link.close();
    }
  }

  void clearUser() {
    _generation++;
    _pending = null;
    state = null;
  }
}
