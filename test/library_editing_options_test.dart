import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/localization_delegates.dart';
import 'package:jms/models/view_model.dart';
import 'package:jms/providers/control_panel/control_libraries_provider.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/basic_options_section.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/chapter_images_section.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/fetchers_section.dart';
import 'package:jms/screens/control_panel/control_library_edit/control_library_location.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/library_option_editor.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/location_editor_section.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/metadata_section.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/new_library_section.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/save_metadata_section.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/segment_providers_section.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/subtitle_downloads_section.dart';
import 'package:jms/screens/control_panel/control_library_edit/segments/trickplay_section.dart';
import 'package:jms/screens/settings/settings_list_tile.dart';
import 'package:jms/screens/settings/widgets/settings_list_group.dart';
import 'package:jms/screens/shared/outlined_text_field.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout.dart';
import 'package:jms/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:jms/util/localization_helper.dart';
import 'package:jms/util/poster_defaults.dart';
import 'package:jms/widgets/shared/enum_selection.dart';
import 'package:jms/widgets/shared/item_actions.dart';
import 'package:jms/widgets/shared/sortable_item_list.dart';

const _movie = TypeOptions(
  type: 'Movie',
  metadataFetcherOrder: ['A', 'B'],
  metadataFetchers: ['A'],
  imageFetcherOrder: ['X', 'Y'],
  imageFetchers: ['Y'],
);
const _other = TypeOptions(type: 'Episode', metadataFetcherOrder: ['C'], metadataFetchers: []);
const _initial = LibraryOptions(
  enabled: true,
  metadataCountryCode: 'TW',
  automaticRefreshIntervalDays: 30,
  subtitleFetcherOrder: ['S', 'T'],
  mediaSegmentProviderOrder: ['Intro', 'Credits'],
  typeOptions: [_movie, _other],
);
const _second = VirtualFolderInfo(itemId: 'two', libraryOptions: LibraryOptions(enabled: false));
const _language = CultureDto(displayName: 'Japanese', threeLetterISOLanguageName: 'jpn');

ViewModel _view(CollectionType kind, {String id = 'one'}) => ViewModel(
  id: id,
  name: id,
  serverId: 'test',
  dateCreated: DateTime.utc(2026),
  canDelete: false,
  canDownload: false,
  parentId: '',
  collectionType: kind,
  playAccess: PlayAccess.full,
  recentlyAdded: const [],
  imageData: null,
  childCount: 0,
  path: null,
);

class _Editor extends ControlLibraries {
  _Editor(this.initial);
  final ControlLibrariesModel initial;

  @override
  ControlLibrariesModel build() => initial;

  void select(ViewModel view) => state = state.copyWith(selectedLibrary: view);
  ControlLibrariesModel get current => state;
  LibraryOptions? get options => _folder(state).libraryOptions;
}

VirtualFolderInfo _folder(ControlLibrariesModel model) =>
    model.newVirtualFolder ?? model.virtualFolders.firstWhere((f) => f.itemId == model.selectedLibrary!.id);

Future<_Editor> _open(
  WidgetTester tester,
  Widget Function(VirtualFolderInfo) content, {
  LibraryOptions? options = _initial,
  bool fresh = false,
  CollectionType kind = CollectionType.movies,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1080, 2300);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final editor = _Editor(
    ControlLibrariesModel(
      selectedLibrary: _view(kind),
      virtualFolders: [
        VirtualFolderInfo(itemId: 'one', libraryOptions: options),
        _second,
      ],
      newVirtualFolder: fresh
          ? VirtualFolderInfo(name: 'Draft', collectionType: CollectionTypeOptions.movies, libraryOptions: options)
          : null,
    ),
  );
  final container = ProviderContainer(overrides: [controlLibrariesProvider.overrideWith(() => editor)]);
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: JmsLocalizations.localizationsDelegates,
        home: AdaptiveLayout(
          data: const AdaptiveLayoutModel(
            viewSize: ViewSize.desktop,
            layoutMode: LayoutMode.single,
            inputDevice: InputDevice.pointer,
            platform: TargetPlatform.windows,
            isDesktop: true,
            posterDefaults: PosterDefaults(size: 100, ratio: .7),
            controller: {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: Scaffold(
            body: Consumer(
              builder: (_, ref, _) {
                final state = ref.watch(controlLibrariesProvider);
                return SingleChildScrollView(child: content(_folder(state)));
              },
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return editor;
}

Widget _basic(VirtualFolderInfo folder) =>
    BasicOptionsSection(selectedFolder: folder, currentOptions: folder.libraryOptions);

Widget _fetchers(VirtualFolderInfo folder) => FetchersSection(currentOptions: folder.libraryOptions);

SettingsListTileCheckbox _toggle(WidgetTester tester, String label) =>
    tester.widget<SettingsListTileCheckbox>(find.widgetWithText(SettingsListTileCheckbox, label));

List<SortableItemList<String>> _lists(WidgetTester tester) =>
    tester.widgetList<SortableItemList<String>>(find.byType(SortableItemList<String>)).toList();

void main() {
  for (final kind in [
    CollectionType.movies,
    CollectionType.tvshows,
    CollectionType.homevideos,
    CollectionType.music,
    CollectionType.photos,
    CollectionType.books,
  ]) {
    testWidgets('basic options keep the allowed switches for ${kind.name}', (tester) async {
      await _open(tester, _basic, kind: kind);
      final local = tester.element(find.byType(BasicOptionsSection)).localized;
      final video = [CollectionType.movies, CollectionType.tvshows, CollectionType.homevideos].contains(kind);
      expect(
        tester
            .widgetList<SettingsListTileCheckbox>(find.byType(SettingsListTileCheckbox))
            .map((w) => (w.label as Text).data),
        [
          local.enabled,
          local.enabledRealtimeMonitoring,
          if (kind == CollectionType.photos || kind == CollectionType.homevideos) local.enabledPhotos,
          if (kind == CollectionType.music) local.enabledLUFSScan,
          if (video) ...[local.automaticallyAddToCollection, local.enabledEmbeddedTitles],
          if (kind == CollectionType.movies || kind == CollectionType.tvshows) local.enabledEmbeddedExtrasTitles,
        ],
      );
      expect(_toggle(tester, local.enabled).value, isTrue);
      expect(_toggle(tester, local.enabledRealtimeMonitoring).value, isFalse);
    });
  }

  testWidgets('no controls for absent options, no save artwork row without image fetchers', (tester) async {
    final editor = await _open(
      tester,
      (folder) => Column(children: [_basic(folder), _fetchers(folder)]),
      options: null,
    );
    expect(find.byType(SettingsListTileCheckbox), findsNothing);
    expect(_lists(tester), isEmpty);
    await editor.updateSelectedLibraryOptions(
      const LibraryOptions(
        typeOptions: [
          TypeOptions(),
          TypeOptions(imageFetcherOrder: []),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(_lists(tester), isEmpty);
    await editor.updateSelectedLibraryOptions(const LibraryOptions(typeOptions: [_other]));
    await tester.pumpAndSettle();
    expect(_lists(tester).single.items, ['C']);
    expect(
      find.descendant(of: find.byType(FetchersSection), matching: find.byType(SettingsListTileCheckbox)),
      findsNothing,
    );
  });

  testWidgets('fetch links preserve type order, inclusion, group corners and the artwork footer', (tester) async {
    final editor = await _open(tester, _fetchers);
    final lists = _lists(tester);
    expect(lists.map((list) => list.items), [
      ['A', 'B'],
      ['C'],
      ['X', 'Y'],
    ]);
    expect(lists.map((list) => list.included), [
      ['A'],
      <String>[],
      ['Y'],
    ]);
    expect(
      tester.widgetList<SettingsListChild>(find.byType(SettingsListChild)).map((row) => (row.isFirst, row.isLast)),
      [(true, false), (false, true), (true, false), (false, true)],
    );
    // The row owns the gesture, including the indicator's on-screen position.
    await tester.tapAt(tester.getCenter(find.byType(Switch)));
    await tester.pumpAndSettle();
    expect(editor.options, _initial.copyWith(saveLocalMetadata: true));
    expect(editor.current.virtualFolders.last, _second);
  });

  for (final type in ['Movie', null]) {
    testWidgets('an edit keeps the existing matching-type rule for repeated type $type', (tester) async {
      final first = TypeOptions(type: type, metadataFetcherOrder: const ['A', 'B']);
      final twin = TypeOptions(type: type, imageFetcherOrder: const ['X', 'Y'], imageFetchers: const ['X']);
      final initial = _initial.copyWith(typeOptions: [first, _other, twin]);
      final editor = await _open(tester, _fetchers, options: initial);
      final lists = _lists(tester);
      expect(lists.first.included, isNull);
      lists.last.onIncludeChange!(['Y']);
      await tester.pumpAndSettle();
      expect(
        editor.options,
        initial.copyWith(
          typeOptions: [
            first.copyWith(imageFetchers: ['Y']),
            _other,
            twin.copyWith(imageFetchers: ['Y']),
          ],
        ),
      );
      expect(_lists(tester).last.included, ['Y']);
    });
  }

  for (final fresh in [false, true]) {
    testWidgets('inclusion and ordering across both sources survive one frame (new $fresh)', (tester) async {
      final editor = await _open(tester, _fetchers, fresh: fresh);
      final lists = _lists(tester);
      lists.first.onIncludeChange!(['A', 'B']);
      lists.first.onReorder!(['B', 'A']);
      lists.last.onReorder!(['Y', 'X']);
      lists.last.onIncludeChange!(['X']);
      await tester.pumpAndSettle();
      expect(
        editor.options,
        _initial.copyWith(
          typeOptions: [
            _movie.copyWith(
              metadataFetchers: ['A', 'B'],
              metadataFetcherOrder: ['B', 'A'],
              imageFetcherOrder: ['Y', 'X'],
              imageFetchers: ['X'],
            ),
            _other,
          ],
        ),
      );
      expect(_lists(tester).map((entry) => entry.items), [
        ['B', 'A'],
        ['C'],
        ['Y', 'X'],
      ]);
      expect(editor.current.virtualFolders.last, _second);
      if (fresh) {
        expect(editor.current.virtualFolders.first.libraryOptions, _initial);
        expect(editor.current.newVirtualFolder!.name, 'Draft');
      }
    });

    testWidgets('independent edits across sections do not overwrite the same draft (new $fresh)', (tester) async {
      final editor = await _open(tester, (folder) {
        final options = folder.libraryOptions;
        return Column(
          children: [
            _basic(folder),
            ChapterImagesSection(currentOptions: options),
            TrickplaySection(currentOptions: options),
            SegmentProvidersSection(currentOptions: options, availableOptions: null),
            SubtitleDownloadsSection(currentOptions: options, cultures: const [_language], availableOptions: null),
          ],
        );
      }, fresh: fresh);
      final local = tester.element(find.byType(BasicOptionsSection)).localized;
      _toggle(tester, local.enabledRealtimeMonitoring).onChanged!(true);
      _toggle(tester, local.enableChapterImageExtraction).onChanged!(true);
      _toggle(tester, local.saveTrickplayImagesNextToMedia).onChanged!(true);
      final lists = _lists(tester);
      lists.first.onIncludeChange!(['Credits']);
      lists.first.onReorder!(['Credits', 'Intro']);
      lists.last.onIncludeChange!(['T']);
      tester.widget<SortableItemList<CultureDto>>(find.byType(SortableItemList<CultureDto>)).onIncludeChange!([
        _language,
      ]);
      _toggle(tester, local.onlyPerfectSubtitleMatch).onChanged!(true);
      await tester.pumpAndSettle();
      expect(
        editor.options,
        _initial.copyWith(
          enableRealtimeMonitor: true,
          enableChapterImageExtraction: true,
          saveTrickplayWithMedia: true,
          disabledMediaSegmentProviders: ['Intro'],
          mediaSegmentProviderOrder: ['Credits', 'Intro'],
          disabledSubtitleFetchers: ['S'],
          subtitleDownloadLanguages: ['jpn'],
          requirePerfectSubtitleMatch: true,
        ),
      );
      expect(editor.current.virtualFolders.last, _second);
      if (fresh) expect(editor.current.virtualFolders.first.libraryOptions, _initial);
    });
  }

  testWidgets('metadata menu and local saver changes compose on the same options', (tester) async {
    final initial = _initial.copyWith(localMetadataReaderOrder: ['Reader only'], metadataSavers: ['Local']);
    final editor = await _open(
      tester,
      (folder) => Column(
        children: [
          MetadataSection(
            currentOptions: folder.libraryOptions,
            cultures: const [
              CultureDto(displayName: 'English', twoLetterISOLanguageName: 'en'),
              CultureDto(displayName: 'Japanese', twoLetterISOLanguageName: 'ja'),
            ],
            countries: const [
              CountryInfo(displayName: 'Taiwan', twoLetterISORegionName: 'TW'),
              CountryInfo(displayName: 'Japan', twoLetterISORegionName: 'JP'),
            ],
          ),
          SaveMetadataSection(currentOptions: folder.libraryOptions, names: const ['Local', 'Archive']),
        ],
      ),
      options: initial,
    );
    final context = tester.element(find.byType(MetadataSection));
    final menu = tester.widgetList<EnumBox<dynamic>>(find.byType(EnumBox<dynamic>)).toList();
    expect(menu, hasLength(3));
    (menu.first.itemBuilder(context)[2] as ItemActionButton).action!();
    (menu[1].itemBuilder(context).last as ItemActionButton).action!();
    (menu.last.itemBuilder(context).last as ItemActionButton).action!();
    _lists(tester).single.onIncludeChange!(['Archive']);
    await tester.pumpAndSettle();
    expect(
      editor.options,
      initial.copyWith(
        automaticRefreshIntervalDays: 60,
        preferredMetadataLanguage: 'ja',
        metadataCountryCode: 'JP',
        metadataSavers: ['Archive'],
      ),
    );
    expect(_lists(tester).single.items, ['Local', 'Archive']);
    expect(_lists(tester).single.included, ['Archive']);
    expect(_lists(tester).single.onReorder, isNull);
  });

  testWidgets('a stale reorder stays retired when returning to the same folder', (tester) async {
    final editor = await _open(tester, _fetchers);
    final old = _lists(tester).first.onReorder!;
    final first = editor.current.selectedLibrary!;
    editor.select(_view(CollectionType.movies, id: 'two'));
    editor.select(first);
    old(['B', 'A']);
    await tester.pumpAndSettle();
    expect(editor.options, _initial);
    _lists(tester).first.onReorder!(['B', 'A']);
    await tester.pumpAndSettle();
    expect(editor.options!.typeOptions!.first.metadataFetcherOrder, ['B', 'A']);
  });

  testWidgets('a check followed by a reorder keeps both changes, in either order', (tester) async {
    final editor = await _open(tester, _fetchers);
    final group = find.byType(SortableItemList<String>).first;
    await tester.tap(find.descendant(of: group, matching: find.byType(Checkbox)).last);
    _lists(tester).first.onReorder!(['B', 'A']);
    await tester.pumpAndSettle();
    expect(
      editor.options!.typeOptions!.first,
      _movie.copyWith(metadataFetcherOrder: ['B', 'A'], metadataFetchers: ['A', 'B']),
    );
    _lists(tester).first.onReorder!(['A', 'B']);
    await tester.tap(find.descendant(of: group, matching: find.byType(Checkbox)).first);
    await tester.pumpAndSettle();
    expect(editor.options, _initial);
  });

  testWidgets('identical folder IDs on a different server invalidate previous source edits', (tester) async {
    final editor = await _open(tester, _fetchers);
    final old = _lists(tester).first.onIncludeChange!;
    editor.select(editor.current.selectedLibrary!.copyWith(serverId: 'another'));
    old(['B']);
    await tester.pumpAndSettle();
    expect(editor.options, _initial);
    _lists(tester).first.onIncludeChange!(['B']);
    await tester.pumpAndSettle();
    expect(editor.options!.typeOptions!.first.metadataFetchers, ['B']);
  });

  testWidgets('leaving a new folder retires the controls even after an identical draft opens', (tester) async {
    final editor = await _open(tester, _fetchers, fresh: true);
    final old = _lists(tester).last.onReorder!;
    final originalDraft = editor.current.newVirtualFolder;
    await editor.updateNewFolder(null);
    old(['Y', 'X']);
    await tester.pumpAndSettle();
    expect(editor.options, _initial);
    await editor.createNewLibrary();
    await editor.updateNewFolder(originalDraft);
    await tester.pumpAndSettle();
    old(['Y', 'X']);
    expect(editor.options, _initial);
    _lists(tester).last.onReorder!(['Y', 'X']);
    await tester.pumpAndSettle();
    expect(editor.options!.typeOptions!.first.imageFetcherOrder, ['Y', 'X']);
    expect(editor.current.virtualFolders.first.libraryOptions, _initial);
  });

  testWidgets('a draft type change invalidates video-only controls but keeps unrelated folder edits', (tester) async {
    final editor = await _open(tester, _basic, fresh: true);
    final local = tester.element(find.byType(BasicOptionsSection)).localized;
    final stale = _toggle(tester, local.enabledEmbeddedExtrasTitles).onChanged!;
    await editor.updateNewFolder(
      editor.current.newVirtualFolder!.copyWith(
        collectionType: CollectionTypeOptions.music,
        name: 'Music',
        locations: ['collection'],
      ),
    );
    stale(true);
    await tester.pumpAndSettle();
    expect(editor.options, _initial);
    expect(find.text(local.enabledEmbeddedExtrasTitles), findsNothing);
    _toggle(tester, local.enabledLUFSScan).onChanged!(true);
    await tester.pumpAndSettle();
    expect(editor.options, _initial.copyWith(enableLUFSScan: true));
    expect(editor.current.newVirtualFolder!.name, 'Music');
    expect(editor.current.newVirtualFolder!.locations, ['collection']);
  });

  testWidgets('the draft keeps a typed name before submit and across a new selection', (tester) async {
    final editor = await _open(tester, (folder) => NewLibrarySection(selectedFolder: folder), fresh: true);
    await tester.enterText(find.byType(EditableText), '未送出的名稱');
    await tester.pumpAndSettle();
    expect(editor.current.newVirtualFolder?.name, '未送出的名稱');
    await editor.updateNewFolder(null);
    await editor.createNewLibrary();
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, isEmpty);
  });

  for (final fresh in [false, true]) {
    testWidgets('directory selections compose before the next frame and respect the target (new $fresh)', (
      tester,
    ) async {
      final editor = await _open(tester, (folder) => LocationEditorSection(selectedFolder: folder), fresh: fresh);
      final list = tester.widget<ControlLibraryLocationEditor>(find.byType(ControlLibraryLocationEditor));
      list.onAdd!('one');
      list.onAdd!('two');
      list.onAdd!('two');
      expect(_folder(editor.current).locations, ['one', 'two']);
      list.onRemove!('one');
      expect(_folder(editor.current).locations, ['two']);
      if (fresh) {
        await editor.updateNewFolder(null);
        await editor.createNewLibrary();
      } else {
        final original = editor.current.selectedLibrary!;
        editor.select(original.copyWith(id: 'two'));
        editor.select(original);
      }
      list.onAdd!('stale');
      expect(_folder(editor.current).locations ?? [], fresh ? isEmpty : ['two']);
    });
  }

  for (final change in [false, true]) {
    testWidgets('folder confirmation defaults to cancel and retires on selection change=$change', (tester) async {
      LibrarySaveResult? result;
      final editor = await _open(
        tester,
        (folder) => Consumer(
          builder: (context, ref, _) {
            final action = ref.watch(libraryOptionEditorProvider);
            return TextButton(
              onPressed: () async {
                result = await action.save(context);
              },
              child: const Text('Review'),
            );
          },
        ),
      );
      tester.view.physicalSize = const Size(320, 568);
      await editor.updateLibraryLocations('one', ['A 很長的資料夾名稱 / path with & and + near the end']);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.textContaining('A 很長的資料夾名稱'), findsOneWidget);
      if (change) {
        editor.select(_view(CollectionType.movies, id: 'two'));
      } else {
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      }
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(result, LibrarySaveResult.stale);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('submitting a draft name preserves current settings and cannot rename its replacement', (tester) async {
    final editor = await _open(
      tester,
      (folder) => Column(
        children: [
          NewLibrarySection(selectedFolder: folder),
          _basic(folder),
        ],
      ),
      fresh: true,
    );
    final local = tester.element(find.byType(BasicOptionsSection)).localized;
    final submit = tester.widget<OutlinedTextField>(find.byType(OutlinedTextField)).onSubmitted!;
    _toggle(tester, local.enabledRealtimeMonitoring).onChanged!(true);
    submit('New name');
    await tester.pumpAndSettle();
    expect(editor.options, _initial.copyWith(enableRealtimeMonitor: true));
    expect(editor.current.newVirtualFolder!.name, 'New name');
    await editor.updateNewFolder(null);
    await editor.createNewLibrary();
    submit('Old name');
    await tester.pumpAndSettle();
    expect(editor.current.newVirtualFolder!.name, isNull);
    expect(editor.options, const LibraryOptions(enabled: true));
  });

  testWidgets('callbacks from a previous folder cannot write the selected folder or a new draft', (tester) async {
    final editor = await _open(tester, _fetchers);
    final edit = _lists(tester).first.onReorder!;
    editor.select(_view(CollectionType.movies, id: 'two'));
    edit(['B', 'A']);
    expect(editor.current.virtualFolders.last, _second);
    await editor.createNewLibrary();
    edit(['B', 'A']);
    await tester.pumpAndSettle();
    expect(editor.options, const LibraryOptions(enabled: true));
    expect(editor.current.virtualFolders.first.libraryOptions, _initial);
  });
}
