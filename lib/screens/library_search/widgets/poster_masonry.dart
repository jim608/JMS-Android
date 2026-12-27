import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:flutter/rendering.dart';

import 'package:jms/models/item_base_model.dart';

/// Posters with inline titles have a known aspect ratio. Compute their
/// positions without mounting images, including when the whole section is
/// above a sticky header. Keep only the current viewport's geometry.
class PosterMasonry extends SliverGridDelegate {
  PosterMasonry(this.items, this.columns, this.gap, this.fallback);
  final List<ItemBaseModel> items;
  final int columns;
  final double gap, fallback;
  _Geometry? _cached;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final width = constraints.crossAxisExtent;
    final reverse = axisDirectionIsReversed(constraints.crossAxisDirection);
    final old = _cached;
    if (old != null && old.width == width && old.reverse == reverse) return old;
    return _cached = _Geometry(this, width, reverse);
  }

  @override
  bool shouldRelayout(PosterMasonry oldDelegate) =>
      !identical(oldDelegate.items, items) ||
      oldDelegate.columns != columns ||
      oldDelegate.gap != gap ||
      oldDelegate.fallback != fallback;
}

class _Geometry extends SliverGridLayout {
  final double width;
  final bool reverse;
  final _tiles = <SliverGridGeometry>[];
  final _bottom = <double>[];

  _Geometry(PosterMasonry grid, this.width, this.reverse) {
    final gap = grid.gap;
    final count = math.min(grid.columns, math.max(1, (width / (gap + 1)).floor()));
    final cell = (width - gap * (count - 1)) / count;
    final columns = List.filled(count, 0.0);
    var bottom = 0.0;
    for (final item in grid.items) {
      var index = 0;
      for (var i = 1; i < count; i++) {
        if (columns[i] < columns[index]) index = i;
      }
      final ratio = item.primaryRatio;
      final height = cell / (ratio != null && ratio.isFinite && ratio > 0 ? ratio : grid.fallback);
      final top = columns[index];
      _tiles.add(
        SliverGridGeometry(
          scrollOffset: top,
          mainAxisExtent: height,
          crossAxisOffset: (reverse ? count - index - 1 : index) * (cell + gap),
          crossAxisExtent: cell,
        ),
      );
      columns[index] = top + height + gap;
      bottom = math.max(bottom, top + height);
      _bottom.add(bottom);
    }
  }

  // Insertion always takes the shortest column, hence nondecreasing tops.
  // Prefix maxima retain tall earlier tiles until they leave the viewport.
  @override
  int getMinChildIndexForScrollOffset(double scrollOffset) => lowerBound(_bottom, scrollOffset);
  @override
  int getMaxChildIndexForScrollOffset(double scrollOffset) =>
      _tiles.lowerBoundBy<num>(_boundary(scrollOffset), (tile) => tile.scrollOffset);
  @override
  double computeMaxScrollOffset(int childCount) => childCount == 0 ? 0 : _bottom[childCount - 1];
  @override
  SliverGridGeometry getGeometryForChildIndex(int index) =>
      index < _tiles.length ? _tiles[index] : _boundary(_bottom.lastOrNull ?? 0);

  SliverGridGeometry _boundary(double offset) =>
      SliverGridGeometry(scrollOffset: offset, mainAxisExtent: 0, crossAxisOffset: 0, crossAxisExtent: 0);
}
