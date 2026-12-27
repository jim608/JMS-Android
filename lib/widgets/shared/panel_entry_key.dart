import 'package:flutter/widgets.dart';

/// Carries focus and state with a logical entry across different rows in a
/// grid or a reorderable list. Entries must be unique within their owner.
class PanelEntryKey extends GlobalObjectKey {
  const PanelEntryKey(super.value, this.entry);

  final Object entry;

  @override
  bool operator ==(Object other) => other is PanelEntryKey && identical(value, other.value) && entry == other.entry;

  @override
  int get hashCode => Object.hash(identityHashCode(value), entry);
}
