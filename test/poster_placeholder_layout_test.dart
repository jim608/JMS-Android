import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:fladder/l10n/generated/app_localizations.dart';
import 'package:fladder/localization_delegates.dart';
import 'package:fladder/models/items/album_model.dart';
import 'package:fladder/models/items/movie_model.dart';
import 'package:fladder/screens/shared/media/components/poster_placeholder.dart';

void main() {
  testWidgets('missing covers keep a single readable title and full semantics at double text size', (tester) async {
    const name = '穿越漫長夜色的海岸列車與星光';
    const artist = '演奏者的完整姓名';
    final movie = MovieModel.fromBaseDto(const BaseItemDto(id: 'movie', name: name), null);
    final album = AlbumModel.fromBaseDto(const BaseItemDto(id: 'album', name: name, albumArtist: artist), null);

    for (final (item, size, announcement) in [
      (movie, const Size(154, 196), name),
      (album, const Size(154, 154), '$name\n$artist'),
      (album, const Size(150, 84), '$name\n$artist'),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
          localizationsDelegates: FladderLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: Center(
              child: SizedBox.fromSize(
                size: size,
                child: PosterPlaceholder(item: item),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text(name), findsOneWidget);
      expect(find.bySemanticsLabel(announcement), findsOneWidget);
      expect(tester.getSize(find.text(name)).height, greaterThanOrEqualTo(36));
      if (size == const Size(154, 154)) expect(find.text(artist), findsOneWidget);
    }
  });
}
