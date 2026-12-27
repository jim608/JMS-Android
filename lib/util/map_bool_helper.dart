extension MapExtensions<T> on Map<T, bool> {
  Map<T, bool> toggleKey(T wantedKey) => map((k, v) => MapEntry(k, wantedKey == k ? !v : v));

  Map<T, bool> setKey(T? wantedKey, bool enable, {bool addIfNotExists = false}) {
    final result = map((k, v) => MapEntry(k, wantedKey == k ? enable : v));
    if (addIfNotExists && wantedKey != null && !containsKey(wantedKey)) result[wantedKey] = enable;
    return result;
  }

  Map<T, bool> setAll(bool toggle) => map((key, _) => MapEntry(key, toggle));

  List<T> get included => [for (final e in entries) if (e.value) e.key];

  List<T> get notIncluded => [for (final e in entries) if (!e.value) e.key];

  Map<T, bool> get enabledFirst => {
        for (final e in entries) if (e.value) e.key: true,
        for (final e in entries) if (!e.value) e.key: false,
      };

  bool get hasEnabled => values.contains(true);

  Map<T, bool> replaceMap(Map<T, bool> oldMap, {bool enabledOnly = false, bool Function(T key1, T key2)? comparison}) {
    if (oldMap.isEmpty) return this;

    return map((key, value) {
      var match = key;
      if (comparison != null) {
        final found = oldMap.keys.where((old) => comparison(key, old)).firstOrNull;
        if (found == null) return MapEntry(key, value);
        match = found;
      }
      return MapEntry(key, oldMap[match] == true || (enabledOnly && value));
    });
  }

  Map<T, bool> sortByKey(String Function(T value) keySelector) {
    final labels = {for (final key in keys) key: keySelector(key)};
    return Map.fromEntries(entries.toList()..sort((a, b) => labels[a.key]!.compareTo(labels[b.key]!)));
  }
}

extension MapExtensionsGeneric<K, V> on Map<K, V> {
  Map<K, V> setKey(K? wantedKey, V newValue) => map((k, v) => MapEntry(k, k == wantedKey ? newValue : v));

  Map<K, V> setKeys(Iterable<K?> wantedKey, V value) {
    final selected = wantedKey.toSet();
    return map((key, current) => MapEntry(key, selected.contains(key) ? value : current));
  }
}
