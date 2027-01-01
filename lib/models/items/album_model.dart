import 'package:material_ui/material_ui.dart';

import 'package:dart_mappable/dart_mappable.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/l10n/generated/app_localizations.dart';
import 'package:jms/models/item_base_model.dart';
import 'package:jms/models/items/artist_model.dart';
import 'package:jms/models/items/audio_model.dart';
import 'package:jms/models/items/images_models.dart';
import 'package:jms/models/items/item_shared_models.dart';
import 'package:jms/models/items/overview_model.dart';
import 'package:jms/screens/details_screens/album_detail_screen.dart';

part 'album_model.mapper.dart';

@MappableClass()
class AlbumModel extends ItemBaseModel with AlbumModelMappable {
  final List<String> artistIds;
  final String albumArtist;
  final List<String> albumArtistIds;
  final List<AudioModel> tracks;
  final List<AlbumModel> relatedAlbums;
  final List<AudioModel> relatedTracks;
  final Map<String, dynamic>? providerIds;

  const AlbumModel({
    this.artistIds = const [],
    required this.albumArtist,
    this.albumArtistIds = const [],
    this.tracks = const [],
    this.relatedAlbums = const [],
    this.relatedTracks = const [],
    this.providerIds,
    required super.name,
    required super.id,
    required super.overview,
    required super.parentId,
    required super.playlistId,
    required super.images,
    required super.childCount,
    required super.primaryRatio,
    required super.userData,
    super.canDelete,
    super.canDownload,
    super.jellyType,
  });

  @override
  ItemBaseModel get parentBaseModel {
    return ArtistModel(
      name: artistLabel,
      id: albumArtistIds.firstOrNull ?? '',
      overview: OverviewModel(
        summary: overview.summary,
        genres: overview.genres,
        people: overview.people,
      ),
      parentId: parentId,
      playlistId: playlistId,
      images: null,
      childCount: 0,
      primaryRatio: primaryRatio,
      userData: userData,
      albums: const [],
      tracks: const [],
      providerIds: providerIds,
      jellyType: dto.BaseItemKind.musicartist,
    );
  }

  @override
  Widget get detailScreenWidget => AlbumDetailScreen(item: this);

  @override
  bool get playAble => true;

  @override
  bool get syncAble => true;

  String get artistLabel {
    if (albumArtist.isNotEmpty) return albumArtist;
    return overview.people.map((person) => person.name).where((value) => value.isNotEmpty).join(', ');
  }

  @override
  String? get subText => artistLabel.isNotEmpty ? artistLabel : null;

  @override
  ImagesData? get getPosters => images?.copyWith(
        logo: () => images?.primary,
      );

  @override
  String? subTextShort(AppLocalizations l10n) => overview.yearAired?.toString();

  @override
  String? label(AppLocalizations l10n) => artistLabel;

  factory AlbumModel.fromBaseDto(dto.BaseItemDto item, Ref? ref) {
    List<String> values(Iterable<String?> entries) =>
        entries.whereType<String>().map((value) => value.trim()).where((value) => value.isNotEmpty).toSet().toList();

    final artists = item.artistItems ?? const <dto.NameGuidPair>[];
    final credited = item.albumArtists ?? const <dto.NameGuidPair>[];
    final albumLabel = item.albumArtist?.trim() ?? '';
    // Some servers omit AlbumArtists. Only use track entries that match
    // the credit. ParentId may point to a folder, and Artists holds names.
    final albumArtists = credited.isNotEmpty
        ? credited
        : artists.where((artist) => albumLabel.isEmpty || artist.name?.trim() == albumLabel);
    final label = [
      albumLabel,
      values(albumArtists.map((artist) => artist.name)).join(', '),
      values(item.artists ?? const []).join(', '),
    ].firstWhere((value) => value.isNotEmpty, orElse: () => '');
    return AlbumModel(
      name: item.name ?? '',
      id: item.id ?? '',
      albumArtist: label,
      childCount: item.childCount,
      overview: OverviewModel.fromBaseItemDto(item, ref),
      userData: UserData.fromDto(item.userData),
      parentId: item.parentId,
      playlistId: item.playlistItemId,
      images: ref != null ? ImagesData.fromBaseItem(item, ref) : null,
      primaryRatio: item.primaryImageAspectRatio,
      artistIds: values(artists.map((artist) => artist.id)),
      albumArtistIds: values(albumArtists.map((artist) => artist.id)),
      tracks: const [],
      relatedAlbums: const [],
      relatedTracks: const [],
      providerIds: item.providerIds,
      canDelete: item.canDelete,
      canDownload: item.canDownload,
      jellyType: item.type,
    );
  }
}
