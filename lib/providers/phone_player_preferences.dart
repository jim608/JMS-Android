import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jms/providers/video_player_provider.dart';
import 'package:jms/providers/incognito_mode_provider.dart';
import 'package:jms/providers/shared_provider.dart';
import 'package:jms/providers/user_provider.dart';

enum PhoneZoom { automatic, original, fill, cinema }

enum PhoneHand { center, left, right }

final phoneLockedProvider = StateProvider.autoDispose<bool>((ref) {
  ref.watch(playBackModel.select((model) => model?.item.id));
  return false;
});

final phonePlayerPreferencesProvider = StateNotifierProvider<PhonePreferencesController, PhonePreferences>((ref) {
  final account = ref.watch(userProvider.select((u) => u == null ? null : (u.credentials.serverId, u.id)));
  final private = ref.watch(incognitoProvider);
  final store = ref.read(sharedPreferencesProvider);
  return PhonePreferencesController(
    store,
    account == null || private || account.$1.isEmpty || account.$2.isEmpty
        ? null
        : jsonEncode([account.$1, account.$2]),
  );
});

final phoneZoomProvider = Provider<PhoneZoom>((ref) {
  final id = ref.watch(playBackModel.select((m) => m?.item.id));
  return ref.watch(phonePlayerPreferencesProvider.select((s) => s.zoom[id] ?? PhoneZoom.automatic));
});

class PhonePreferences {
  final double sensitivity;
  final double area;
  final PhoneHand hand;
  final Map<String, PhoneZoom> zoom;
  const PhonePreferences({this.sensitivity = 1, this.area = .5, this.hand = PhoneHand.center, this.zoom = const {}});

  bool accepts(double x, double width) => x >= 0 && x <= width && (x <= width * area || x >= width * (1 - area));

  static PhonePreferences read(SharedPreferences store, String? key) {
    final zoom = <String, PhoneZoom>{};
    if (key != null) {
      try {
        final data = jsonDecode(store.getString(key) ?? '{}');
        if (data is Map<String, dynamic>) {
          for (final entry in data.entries.take(100)) {
            final mode = PhoneZoom.values.asNameMap()[entry.value];
            if (mode != null) zoom[entry.key] = mode;
          }
        }
      } on FormatException {
        /* Ignore malformed cache. */
      }
    }
    return PhonePreferences(
      sensitivity: (store.getDouble('phone.sensitivity') ?? 1.0).clamp(.5, 2.0),
      area: (store.getDouble('phone.area') ?? .5).clamp(.2, .5),
      hand: PhoneHand.values.asNameMap()[store.getString('phone.hand')] ?? PhoneHand.center,
      zoom: zoom,
    );
  }
}

class PhonePreferencesController extends StateNotifier<PhonePreferences> {
  final SharedPreferences store;
  final String? key;
  PhonePreferencesController(this.store, String? account)
    : key = account == null ? null : 'phone.zoom.$account',
      super(PhonePreferences.read(store, account == null ? null : 'phone.zoom.$account'));

  Future<void> configure({double? sensitivity, double? area, PhoneHand? hand}) async {
    final next = PhonePreferences(
      sensitivity: (sensitivity ?? state.sensitivity).clamp(.5, 2.0),
      area: (area ?? state.area).clamp(.2, .5),
      hand: hand ?? state.hand,
      zoom: state.zoom,
    );
    state = next;
    await Future.wait([
      if (sensitivity != null) store.setDouble('phone.sensitivity', next.sensitivity),
      if (area != null) store.setDouble('phone.area', next.area),
      if (hand != null) store.setString('phone.hand', next.hand.name),
    ]);
  }

  Future<void> setZoom(String? id, PhoneZoom mode) async {
    if (id == null || id.isEmpty) return;
    final copy = {...state.zoom}..remove(id);
    if (mode != PhoneZoom.automatic) copy[id] = mode;
    if (copy.length > 100) copy.remove(copy.keys.first);
    state = PhonePreferences(sensitivity: state.sensitivity, area: state.area, hand: state.hand, zoom: copy);
    if (key != null) await store.setString(key!, jsonEncode(copy.map((id, mode) => MapEntry(id, mode.name))));
  }
}
