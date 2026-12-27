extension ListExtensions<T> on List<T> {
  void reorderInPlace(int oldIndex, int newIndex) => moveInPlace(oldIndex, oldIndex < newIndex ? newIndex - 1 : newIndex);

  void moveInPlace(int oldIndex, int newIndex) {
    if (oldIndex == newIndex) return;
    final item = removeAt(oldIndex);
    insert(newIndex.clamp(0, length), item);
  }

  List<T> reordered(int oldIndex, int newIndex) => toList()..moveInPlace(oldIndex, newIndex);

  List<T> replace(T entry) => toList()..[indexOf(entry)] = entry;

  List<T> toggle(T entry) {
    final result = toList();
    if (!result.remove(entry)) result.add(entry);
    return result;
  }

  bool containsAny(Iterable<T> entries) => entries.any(contains);

  List<T> random() => this..shuffle();

  List<T> uniqueBy(dynamic Function(T value) keySelector) {
    final seen = <dynamic>{};
    return [for (final item in this) if (seen.add(keySelector(item))) item];
  }

  T? nextOrNull(T item) {
    final i = indexOf(item);
    return i < 0 || i + 1 >= length ? null : this[i + 1];
  }

  T? previousOrNull(T item) {
    final i = indexOf(item);
    return i <= 0 ? null : this[i - 1];
  }
}
