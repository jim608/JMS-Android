import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' show BaseItemDto;
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/library_search/library_search_options.dart';
import 'package:jms/screens/library_search/widgets/library_views.dart';
import 'package:jms/util/localization_helper.dart';

ItemBaseModel song(String id, {String? name, List<String>? tags, List<String>? genres, DateTime? added}) =>
    AudioModel.fromBaseDto(BaseItemDto(id: id, name: name ?? id, tags: tags, genres: genres, dateCreated: added), null);

void main() {
  Future<BuildContext> mount(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(),
      ),
    );
    await tester.pumpAndSettle();
    return tester.element(find.byType(Scaffold));
  }

  testWidgets('tag groups keep first-seen group order, rare labels and poster order without editing metadata', (
    tester,
  ) async {
    final ctx = await mount(tester);
    final shared = ['all', 'medium', 'rare'];
    final items = [
      song('a', tags: shared),
      song('b', tags: ['all', 'medium']),
      song('c', tags: ['all']),
      song('d', tags: []),
    ];
    final grouped = groupByList(ctx, items, true);
    expect(grouped.keys, ['rare, medium', 'medium, all', 'all', ctx.localized.none]);
    expect(shared, ['all', 'medium', 'rare']);
    final together = groupByList(ctx, [items.first, items.first], true);
    expect(together.values.single.map((e) => e.id), ['a', 'a']);
  });
  testWidgets('immutable genre lists and equal counts remain deterministic', (tester) async {
    final ctx = await mount(tester);
    final items = [
      song('a', genres: const ['B', 'A']),
      song('b', genres: const ['A', 'B']),
    ];
    expect(groupByList(ctx, items, false).keys, ['B, A']);
  });
  testWidgets('grouping uses the supplied subset and keeps absent dates visible', (tester) async {
    final ctx = await mount(tester);
    final view = LibraryViews(items: [song('outer')], groupByType: GroupBy.dateAdded);
    final date = DateTime(2026, 9, 30, 10);
    final sub = [song('a'), song('b', added: date), song('c', added: DateTime(2026, 9, 30, 18))];
    final grouped = view.groupItemsBy(ctx, sub, GroupBy.dateAdded);
    expect(grouped.keys, hasLength(2));
    expect(grouped[ctx.localized.unknown]!.single.id, 'a');
    expect(grouped.values.last.map((e) => e.id), ['b', 'c']);
  });
  testWidgets('name group handles empty, whitespace and Unicode grapheme clusters', (tester) async {
    final ctx = await mount(tester);
    final items = [
      song('a', name: ''),
      song('b', name: '  '),
      song('c', name: '  apple'),
      song('d', name: '🇹🇼 Taipei'),
    ];
    final grouped = LibraryViews(items: items, groupByType: GroupBy.name).groupItemsBy(ctx, items, GroupBy.name);
    expect(grouped.keys, [ctx.localized.unknown, 'A', '🇹🇼']);
    expect(grouped.values.first, hasLength(2));
  });
}
