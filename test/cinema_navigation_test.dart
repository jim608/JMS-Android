import 'package:jms/jellyfin/jellyfin_open_api.enums.swagger.dart' show CollectionType;
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/view_model.dart';
import 'package:jms/widgets/navigation_scaffold/components/cinema_navigation.dart';
import 'package:jms/widgets/shared/jms_cinematic_style.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('Category filters use accessible library IDs and exclude the anime library from regular series', () {
    final views = [
      ViewModel.createEmpty('films', CollectionType.movies),
      ViewModel.createEmpty('anime', CollectionType.tvshows).copyWith(name: '動漫（ANIME）'),
      ViewModel.createEmpty('tv', CollectionType.tvshows).copyWith(name: 'Series'),
      ViewModel.createEmpty('mixed', CollectionType.folders),
      ViewModel.createEmpty('sound', CollectionType.music),
    ];
    expect(CinemaSection.movies.ids(views), ['films', 'mixed']);
    expect(CinemaSection.series.ids(views), ['tv', 'mixed']);
    expect(CinemaSection.anime.ids(views), ['anime']);
    expect(CinemaSection.anime.ids(views.where((v) => v.id != 'anime')), isEmpty);
    final args = CinemaSection.anime.route(['anime']).args!;
    expect(args.types, {FladderItemType.movie: true, FladderItemType.series: true});
    expect(args.parentId, ['anime']);
    expect(args.recursive, isTrue);
    expect(CinemaSection.movies.route(['films']).args!.types, {FladderItemType.movie: true});
    final series = CinemaSection.series.route(['tv']).args!;
    expect(series.types, {FladderItemType.series: true});
    expect(series.parentId, ['tv']);
    expect(series.query, isNull);
  });

  test('Dark film controls share accent, surface and progress colors, preserving light settings', () {
    final light = ThemeData.light();
    expect(JmsCinematicStyle.theme(light), same(light));
    final cinema = JmsCinematicStyle.theme(ThemeData.dark());
    expect(cinema.scaffoldBackgroundColor, JmsCinematicStyle.canvasColor);
    expect(cinema.bottomSheetTheme.modalBackgroundColor, JmsCinematicStyle.panelColor);
    expect(cinema.dialogTheme.backgroundColor, JmsCinematicStyle.panelColor);
    expect(cinema.progressIndicatorTheme.color, JmsCinematicStyle.ice);
    expect(cinema.sliderTheme.activeTrackColor, JmsCinematicStyle.ice);
    expect(cinema.colorScheme.primary, Colors.white);
  });
}
