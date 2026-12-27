// dart format width=80
//Generated jellyfin api code

part of 'jellyfin_open_api.swagger.dart';

// **************************************************************************
// ChopperGenerator
// **************************************************************************

// coverage:ignore-file
// ignore_for_file: type=lint
final class _$JellyfinOpenApi extends JellyfinOpenApi {
  _$JellyfinOpenApi([ChopperClient? client]) {
    if (client == null) return;
    this.client = client;
  }

  @override
  final Type definitionType = JellyfinOpenApi;

  @override
  Future<Response<BrandingOptionsDto>> _brandingConfigurationGet({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets branding configuration.',
      operationId: 'GetBrandingOptions',
      consumes: [],
      produces: [],
      security: [],
      tags: ["Branding"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Branding/Configuration');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<BrandingOptionsDto, BrandingOptionsDto>($request);
  }

  @override
  Future<Response<CollectionCreationResult>> _collectionsPost({
    String? name,
    List<String>? ids,
    String? parentId,
    bool? isLocked,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Creates a new collection.',
      operationId: 'CreateCollection',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Collection"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Collections');
    final Map<String, dynamic> $params = <String, dynamic>{
      'name': name,
      'ids': ids,
      'parentId': parentId,
      'isLocked': isLocked,
    };
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<CollectionCreationResult, CollectionCreationResult>(
      $request,
    );
  }

  @override
  Future<Response<dynamic>> _collectionsCollectionIdItemsPost({
    required String? collectionId,
    required List<String>? ids,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Adds items to a collection.',
      operationId: 'AddToCollection',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Collection"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Collections/${collectionId}/Items');
    final Map<String, dynamic> $params = <String, dynamic>{'ids': ids};
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _collectionsCollectionIdItemsDelete({
    required String? collectionId,
    required List<String>? ids,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Removes items from a collection.',
      operationId: 'RemoveFromCollection',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Collection"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Collections/${collectionId}/Items');
    final Map<String, dynamic> $params = <String, dynamic>{'ids': ids};
    final Request $request = Request(
      'DELETE',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<ServerConfiguration>> _systemConfigurationGet({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets application configuration.',
      operationId: 'GetConfiguration',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Configuration"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/System/Configuration');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<ServerConfiguration, ServerConfiguration>($request);
  }

  @override
  Future<Response<dynamic>> _systemConfigurationPost({
    required ServerConfiguration? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Updates application configuration.',
      operationId: 'UpdateConfiguration',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Configuration"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/System/Configuration');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<String>> _systemConfigurationKeyGet({
    required String? key,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets a named configuration.',
      operationId: 'GetNamedConfiguration',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Configuration"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/System/Configuration/${key}');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<String, String>($request);
  }

  @override
  Future<Response<dynamic>> _systemConfigurationKeyPost({
    required String? key,
    required Object? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Updates named configuration.',
      operationId: 'UpdateNamedConfiguration',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Configuration"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/System/Configuration/${key}');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<DeviceInfoDtoQueryResult>> _devicesGet({
    String? userId,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Get Devices.',
      operationId: 'GetDevices',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Devices"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Devices');
    final Map<String, dynamic> $params = <String, dynamic>{'userId': userId};
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<DeviceInfoDtoQueryResult, DeviceInfoDtoQueryResult>(
      $request,
    );
  }

  @override
  Future<Response<DisplayPreferencesDto>>
  _displayPreferencesDisplayPreferencesIdGet({
    required String? displayPreferencesId,
    String? userId,
    required String? $client,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Get Display Preferences.',
      operationId: 'GetDisplayPreferences',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["DisplayPreferences"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/DisplayPreferences/${displayPreferencesId}');
    final Map<String, dynamic> $params = <String, dynamic>{
      'userId': userId,
      'client': $client,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<DisplayPreferencesDto, DisplayPreferencesDto>($request);
  }

  @override
  Future<Response<dynamic>> _displayPreferencesDisplayPreferencesIdPost({
    required String? displayPreferencesId,
    String? userId,
    required String? $client,
    required DisplayPreferencesDto? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Update Display Preferences.',
      operationId: 'UpdateDisplayPreferences',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["DisplayPreferences"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/DisplayPreferences/${displayPreferencesId}');
    final Map<String, dynamic> $params = <String, dynamic>{
      'userId': userId,
      'client': $client,
    };
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<DefaultDirectoryBrowserInfoDto>>
  _environmentDefaultDirectoryBrowserGet({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Get Default directory browser.',
      operationId: 'GetDefaultDirectoryBrowser',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Environment"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Environment/DefaultDirectoryBrowser');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client
        .send<DefaultDirectoryBrowserInfoDto, DefaultDirectoryBrowserInfoDto>(
          $request,
        );
  }

  @override
  Future<Response<List<FileSystemEntryInfo>>> _environmentDirectoryContentsGet({
    required String? path,
    bool? includeFiles,
    bool? includeDirectories,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets the contents of a given directory in the file system.',
      operationId: 'GetDirectoryContents',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Environment"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Environment/DirectoryContents');
    final Map<String, dynamic> $params = <String, dynamic>{
      'path': path,
      'includeFiles': includeFiles,
      'includeDirectories': includeDirectories,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<List<FileSystemEntryInfo>, FileSystemEntryInfo>(
      $request,
    );
  }

  @override
  Future<Response<List<FileSystemEntryInfo>>> _environmentDrivesGet({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets available drives from the server\'s file system.',
      operationId: 'GetDrives',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Environment"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Environment/Drives');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<List<FileSystemEntryInfo>, FileSystemEntryInfo>(
      $request,
    );
  }

  @override
  Future<Response<String>> _environmentParentPathGet({
    required String? path,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets the parent path of a given path.',
      operationId: 'GetParentPath',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Environment"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Environment/ParentPath');
    final Map<String, dynamic> $params = <String, dynamic>{'path': path};
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<String, String>($request);
  }

  @override
  Future<Response<QueryFilters>> _itemsFilters2Get({
    String? userId,
    String? parentId,
    List<Object?>? includeItemTypes,
    bool? isAiring,
    bool? isMovie,
    bool? isSports,
    bool? isKids,
    bool? isNews,
    bool? isSeries,
    bool? recursive,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets query filters.',
      operationId: 'GetQueryFilters',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Filter"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Items/Filters2');
    final Map<String, dynamic> $params = <String, dynamic>{
      'userId': userId,
      'parentId': parentId,
      'includeItemTypes': includeItemTypes,
      'isAiring': isAiring,
      'isMovie': isMovie,
      'isSports': isSports,
      'isKids': isKids,
      'isNews': isNews,
      'isSeries': isSeries,
      'recursive': recursive,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<QueryFilters, QueryFilters>($request);
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> _genresGet({
    int? startIndex,
    int? limit,
    String? searchTerm,
    String? parentId,
    List<Object?>? fields,
    List<Object?>? excludeItemTypes,
    List<Object?>? includeItemTypes,
    bool? isFavorite,
    int? imageTypeLimit,
    List<Object?>? enableImageTypes,
    String? userId,
    String? nameStartsWithOrGreater,
    String? nameStartsWith,
    String? nameLessThan,
    List<Object?>? sortBy,
    List<Object?>? sortOrder,
    bool? enableImages,
    bool? enableTotalRecordCount,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary:
          'Gets all genres from a given item, folder, or the entire library.',
      operationId: 'GetGenres',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Genres"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Genres');
    final Map<String, dynamic> $params = <String, dynamic>{
      'startIndex': startIndex,
      'limit': limit,
      'searchTerm': searchTerm,
      'parentId': parentId,
      'fields': fields,
      'excludeItemTypes': excludeItemTypes,
      'includeItemTypes': includeItemTypes,
      'isFavorite': isFavorite,
      'imageTypeLimit': imageTypeLimit,
      'enableImageTypes': enableImageTypes,
      'userId': userId,
      'nameStartsWithOrGreater': nameStartsWithOrGreater,
      'nameStartsWith': nameStartsWith,
      'nameLessThan': nameLessThan,
      'sortBy': sortBy,
      'sortOrder': sortOrder,
      'enableImages': enableImages,
      'enableTotalRecordCount': enableTotalRecordCount,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<BaseItemDtoQueryResult, BaseItemDtoQueryResult>(
      $request,
    );
  }

  @override
  Future<Response<List<ImageInfo>>> _itemsItemIdImagesGet({
    required String? itemId,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Get item image infos.',
      operationId: 'GetItemImageInfos',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Image"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Items/${itemId}/Images');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<List<ImageInfo>, ImageInfo>($request);
  }

  @override
  Future<Response<dynamic>> _itemsItemIdImagesImageTypeDelete({
    required String? itemId,
    required String? imageType,
    int? imageIndex,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Delete an item\'s image.',
      operationId: 'DeleteItemImage',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Image"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Items/${itemId}/Images/${imageType}');
    final Map<String, dynamic> $params = <String, dynamic>{
      'imageIndex': imageIndex,
    };
    final Request $request = Request(
      'DELETE',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> _albumsItemIdInstantMixGet({
    required String? itemId,
    String? userId,
    int? limit,
    List<Object?>? fields,
    bool? enableImages,
    bool? enableUserData,
    int? imageTypeLimit,
    List<Object?>? enableImageTypes,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Creates an instant playlist based on a given album.',
      operationId: 'GetInstantMixFromAlbum',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["InstantMix"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Albums/${itemId}/InstantMix');
    final Map<String, dynamic> $params = <String, dynamic>{
      'userId': userId,
      'limit': limit,
      'fields': fields,
      'enableImages': enableImages,
      'enableUserData': enableUserData,
      'imageTypeLimit': imageTypeLimit,
      'enableImageTypes': enableImageTypes,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<BaseItemDtoQueryResult, BaseItemDtoQueryResult>(
      $request,
    );
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> _artistsItemIdInstantMixGet({
    required String? itemId,
    String? userId,
    int? limit,
    List<Object?>? fields,
    bool? enableImages,
    bool? enableUserData,
    int? imageTypeLimit,
    List<Object?>? enableImageTypes,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Creates an instant playlist based on a given artist.',
      operationId: 'GetInstantMixFromArtists',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["InstantMix"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Artists/${itemId}/InstantMix');
    final Map<String, dynamic> $params = <String, dynamic>{
      'userId': userId,
      'limit': limit,
      'fields': fields,
      'enableImages': enableImages,
      'enableUserData': enableUserData,
      'imageTypeLimit': imageTypeLimit,
      'enableImageTypes': enableImageTypes,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<BaseItemDtoQueryResult, BaseItemDtoQueryResult>(
      $request,
    );
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> _songsItemIdInstantMixGet({
    required String? itemId,
    String? userId,
    int? limit,
    List<Object?>? fields,
    bool? enableImages,
    bool? enableUserData,
    int? imageTypeLimit,
    List<Object?>? enableImageTypes,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Creates an instant playlist based on a given song.',
      operationId: 'GetInstantMixFromSong',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["InstantMix"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Songs/${itemId}/InstantMix');
    final Map<String, dynamic> $params = <String, dynamic>{
      'userId': userId,
      'limit': limit,
      'fields': fields,
      'enableImages': enableImages,
      'enableUserData': enableUserData,
      'imageTypeLimit': imageTypeLimit,
      'enableImageTypes': enableImageTypes,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<BaseItemDtoQueryResult, BaseItemDtoQueryResult>(
      $request,
    );
  }

  @override
  Future<Response<List<ExternalIdInfo>>> _itemsItemIdExternalIdInfosGet({
    required String? itemId,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Get the item\'s external id info.',
      operationId: 'GetExternalIdInfos',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["ItemLookup"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Items/${itemId}/ExternalIdInfos');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<List<ExternalIdInfo>, ExternalIdInfo>($request);
  }

  @override
  Future<Response<dynamic>> _itemsRemoteSearchApplyItemIdPost({
    required String? itemId,
    bool? replaceAllImages,
    required RemoteSearchResult? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Applies search criteria to an item and refreshes metadata.',
      operationId: 'ApplySearchCriteria',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["ItemLookup"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Items/RemoteSearch/Apply/${itemId}');
    final Map<String, dynamic> $params = <String, dynamic>{
      'replaceAllImages': replaceAllImages,
    };
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<List<RemoteSearchResult>>> _itemsRemoteSearchMoviePost({
    required MovieInfoRemoteSearchQuery? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Get movie remote search.',
      operationId: 'GetMovieRemoteSearchResults',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["ItemLookup"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Items/RemoteSearch/Movie');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<List<RemoteSearchResult>, RemoteSearchResult>($request);
  }

  @override
  Future<Response<List<RemoteSearchResult>>> _itemsRemoteSearchSeriesPost({
    required SeriesInfoRemoteSearchQuery? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Get series remote search.',
      operationId: 'GetSeriesRemoteSearchResults',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["ItemLookup"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Items/RemoteSearch/Series');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<List<RemoteSearchResult>, RemoteSearchResult>($request);
  }

  @override
  Future<Response<dynamic>> _itemsItemIdRefreshPost({
    required String? itemId,
    String? metadataRefreshMode,
    String? imageRefreshMode,
    bool? replaceAllMetadata,
    bool? replaceAllImages,
    bool? regenerateTrickplay,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Refreshes metadata for an item.',
      operationId: 'RefreshItem',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["ItemRefresh"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Items/${itemId}/Refresh');
    final Map<String, dynamic> $params = <String, dynamic>{
      'metadataRefreshMode': metadataRefreshMode,
      'imageRefreshMode': imageRefreshMode,
      'replaceAllMetadata': replaceAllMetadata,
      'replaceAllImages': replaceAllImages,
      'regenerateTrickplay': regenerateTrickplay,
    };
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> _usersUserIdItemsGet({
    required String? userId,
    String? maxOfficialRating,
    bool? hasThemeSong,
    bool? hasThemeVideo,
    bool? hasSubtitles,
    bool? hasSpecialFeature,
    bool? hasTrailer,
    String? adjacentTo,
    int? indexNumber,
    int? parentIndexNumber,
    bool? hasParentalRating,
    bool? isHd,
    bool? is4K,
    List<Object?>? locationTypes,
    List<Object?>? excludeLocationTypes,
    bool? isMissing,
    bool? isUnaired,
    num? minCommunityRating,
    num? minCriticRating,
    DateTime? minPremiereDate,
    DateTime? minDateLastSaved,
    DateTime? minDateLastSavedForUser,
    DateTime? maxPremiereDate,
    bool? hasOverview,
    bool? hasImdbId,
    bool? hasTmdbId,
    bool? hasTvdbId,
    bool? isMovie,
    bool? isSeries,
    bool? isNews,
    bool? isKids,
    bool? isSports,
    List<String>? excludeItemIds,
    int? startIndex,
    int? limit,
    bool? recursive,
    String? searchTerm,
    List<Object?>? sortOrder,
    String? parentId,
    List<Object?>? fields,
    List<Object?>? excludeItemTypes,
    List<Object?>? includeItemTypes,
    List<Object?>? filters,
    bool? isFavorite,
    List<Object?>? mediaTypes,
    List<Object?>? imageTypes,
    List<Object?>? sortBy,
    bool? isPlayed,
    List<String>? genres,
    List<String>? officialRatings,
    List<String>? tags,
    List<int>? years,
    bool? enableUserData,
    int? imageTypeLimit,
    List<Object?>? enableImageTypes,
    String? person,
    List<String>? personIds,
    List<String>? personTypes,
    List<String>? studios,
    List<String>? artists,
    List<String>? excludeArtistIds,
    List<String>? artistIds,
    List<String>? albumArtistIds,
    List<String>? contributingArtistIds,
    List<String>? albums,
    List<String>? albumIds,
    List<String>? ids,
    List<Object?>? videoTypes,
    String? minOfficialRating,
    bool? isLocked,
    bool? isPlaceHolder,
    bool? hasOfficialRating,
    bool? collapseBoxSetItems,
    int? minWidth,
    int? minHeight,
    int? maxWidth,
    int? maxHeight,
    bool? is3D,
    List<Object?>? seriesStatus,
    String? nameStartsWithOrGreater,
    String? nameStartsWith,
    String? nameLessThan,
    List<String>? studioIds,
    List<String>? genreIds,
    bool? enableTotalRecordCount,
    bool? enableImages,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets items based on a query.',
      operationId: 'GetItems',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Items"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Users/${userId}/Items');
    final Map<String, dynamic> $params = <String, dynamic>{
      'maxOfficialRating': maxOfficialRating,
      'hasThemeSong': hasThemeSong,
      'hasThemeVideo': hasThemeVideo,
      'hasSubtitles': hasSubtitles,
      'hasSpecialFeature': hasSpecialFeature,
      'hasTrailer': hasTrailer,
      'adjacentTo': adjacentTo,
      'indexNumber': indexNumber,
      'parentIndexNumber': parentIndexNumber,
      'hasParentalRating': hasParentalRating,
      'isHd': isHd,
      'is4K': is4K,
      'locationTypes': locationTypes,
      'excludeLocationTypes': excludeLocationTypes,
      'isMissing': isMissing,
      'isUnaired': isUnaired,
      'minCommunityRating': minCommunityRating,
      'minCriticRating': minCriticRating,
      'minPremiereDate': minPremiereDate,
      'minDateLastSaved': minDateLastSaved,
      'minDateLastSavedForUser': minDateLastSavedForUser,
      'maxPremiereDate': maxPremiereDate,
      'hasOverview': hasOverview,
      'hasImdbId': hasImdbId,
      'hasTmdbId': hasTmdbId,
      'hasTvdbId': hasTvdbId,
      'isMovie': isMovie,
      'isSeries': isSeries,
      'isNews': isNews,
      'isKids': isKids,
      'isSports': isSports,
      'excludeItemIds': excludeItemIds,
      'startIndex': startIndex,
      'limit': limit,
      'recursive': recursive,
      'searchTerm': searchTerm,
      'sortOrder': sortOrder,
      'parentId': parentId,
      'fields': fields,
      'excludeItemTypes': excludeItemTypes,
      'includeItemTypes': includeItemTypes,
      'filters': filters,
      'isFavorite': isFavorite,
      'mediaTypes': mediaTypes,
      'imageTypes': imageTypes,
      'sortBy': sortBy,
      'isPlayed': isPlayed,
      'genres': genres,
      'officialRatings': officialRatings,
      'tags': tags,
      'years': years,
      'enableUserData': enableUserData,
      'imageTypeLimit': imageTypeLimit,
      'enableImageTypes': enableImageTypes,
      'person': person,
      'personIds': personIds,
      'personTypes': personTypes,
      'studios': studios,
      'artists': artists,
      'excludeArtistIds': excludeArtistIds,
      'artistIds': artistIds,
      'albumArtistIds': albumArtistIds,
      'contributingArtistIds': contributingArtistIds,
      'albums': albums,
      'albumIds': albumIds,
      'ids': ids,
      'videoTypes': videoTypes,
      'minOfficialRating': minOfficialRating,
      'isLocked': isLocked,
      'isPlaceHolder': isPlaceHolder,
      'hasOfficialRating': hasOfficialRating,
      'collapseBoxSetItems': collapseBoxSetItems,
      'minWidth': minWidth,
      'minHeight': minHeight,
      'maxWidth': maxWidth,
      'maxHeight': maxHeight,
      'is3D': is3D,
      'seriesStatus': seriesStatus,
      'nameStartsWithOrGreater': nameStartsWithOrGreater,
      'nameStartsWith': nameStartsWith,
      'nameLessThan': nameLessThan,
      'studioIds': studioIds,
      'genreIds': genreIds,
      'enableTotalRecordCount': enableTotalRecordCount,
      'enableImages': enableImages,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<BaseItemDtoQueryResult, BaseItemDtoQueryResult>(
      $request,
    );
  }

  @override
  Future<Response<UserItemDataDto>> _userItemsItemIdUserDataGet({
    String? userId,
    required String? itemId,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Get Item User Data.',
      operationId: 'GetItemUserData',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Items"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/UserItems/${itemId}/UserData');
    final Map<String, dynamic> $params = <String, dynamic>{'userId': userId};
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<UserItemDataDto, UserItemDataDto>($request);
  }

  @override
  Future<Response<UserItemDataDto>> _userItemsItemIdUserDataPost({
    String? userId,
    required String? itemId,
    required UpdateUserItemDataDto? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Update Item User Data.',
      operationId: 'UpdateItemUserData',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Items"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/UserItems/${itemId}/UserData');
    final Map<String, dynamic> $params = <String, dynamic>{'userId': userId};
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<UserItemDataDto, UserItemDataDto>($request);
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> _userItemsResumeGet({
    String? userId,
    int? startIndex,
    int? limit,
    String? searchTerm,
    String? parentId,
    List<Object?>? fields,
    List<Object?>? mediaTypes,
    bool? enableUserData,
    int? imageTypeLimit,
    List<Object?>? enableImageTypes,
    List<Object?>? excludeItemTypes,
    List<Object?>? includeItemTypes,
    bool? enableTotalRecordCount,
    bool? enableImages,
    bool? excludeActiveSessions,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets items based on a query.',
      operationId: 'GetResumeItems',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Items"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/UserItems/Resume');
    final Map<String, dynamic> $params = <String, dynamic>{
      'userId': userId,
      'startIndex': startIndex,
      'limit': limit,
      'searchTerm': searchTerm,
      'parentId': parentId,
      'fields': fields,
      'mediaTypes': mediaTypes,
      'enableUserData': enableUserData,
      'imageTypeLimit': imageTypeLimit,
      'enableImageTypes': enableImageTypes,
      'excludeItemTypes': excludeItemTypes,
      'includeItemTypes': includeItemTypes,
      'enableTotalRecordCount': enableTotalRecordCount,
      'enableImages': enableImages,
      'excludeActiveSessions': excludeActiveSessions,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<BaseItemDtoQueryResult, BaseItemDtoQueryResult>(
      $request,
    );
  }

  @override
  Future<Response<dynamic>> _itemsItemIdPost({
    required String? itemId,
    required BaseItemDto? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Updates an item.',
      operationId: 'UpdateItem',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["ItemUpdate"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Items/${itemId}');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _itemsItemIdDelete({
    required String? itemId,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Deletes an item from the library and filesystem.',
      operationId: 'DeleteItem',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Library"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Items/${itemId}');
    final Request $request = Request(
      'DELETE',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<BaseItemDto>> _itemsItemIdGet({
    String? userId,
    required String? itemId,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets an item from a user\'s library.',
      operationId: 'GetItem',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["UserLibrary"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Items/${itemId}');
    final Map<String, dynamic> $params = <String, dynamic>{'userId': userId};
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<BaseItemDto, BaseItemDto>($request);
  }

  @override
  Future<Response<MetadataEditorInfo>> _itemsItemIdMetadataEditorGet({
    required String? itemId,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets metadata editor info for an item.',
      operationId: 'GetMetadataEditorInfo',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["ItemUpdate"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Items/${itemId}/MetadataEditor');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<MetadataEditorInfo, MetadataEditorInfo>($request);
  }

  @override
  Future<Response<String>> _itemsItemIdDownloadGet({
    required String? itemId,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Downloads item media.',
      operationId: 'GetDownload',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Library"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Items/${itemId}/Download');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<String, String>($request);
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> _itemsItemIdSimilarGet({
    required String? itemId,
    List<String>? excludeArtistIds,
    String? userId,
    int? limit,
    List<Object?>? fields,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets similar items.',
      operationId: 'GetSimilarItems',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Library"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Items/${itemId}/Similar');
    final Map<String, dynamic> $params = <String, dynamic>{
      'excludeArtistIds': excludeArtistIds,
      'userId': userId,
      'limit': limit,
      'fields': fields,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<BaseItemDtoQueryResult, BaseItemDtoQueryResult>(
      $request,
    );
  }

  @override
  Future<Response<ItemCounts>> _itemsCountsGet({
    String? userId,
    bool? isFavorite,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Get item counts.',
      operationId: 'GetItemCounts',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Library"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Items/Counts');
    final Map<String, dynamic> $params = <String, dynamic>{
      'userId': userId,
      'isFavorite': isFavorite,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<ItemCounts, ItemCounts>($request);
  }

  @override
  Future<Response<LibraryOptionsResultDto>> _librariesAvailableOptionsGet({
    String? libraryContentType,
    bool? isNewLibrary,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets the library options info.',
      operationId: 'GetLibraryOptionsInfo',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Library"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Libraries/AvailableOptions');
    final Map<String, dynamic> $params = <String, dynamic>{
      'libraryContentType': libraryContentType,
      'isNewLibrary': isNewLibrary,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<LibraryOptionsResultDto, LibraryOptionsResultDto>(
      $request,
    );
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> _libraryMediaFoldersGet({
    bool? isHidden,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets all user media folders.',
      operationId: 'GetMediaFolders',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Library"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Library/MediaFolders');
    final Map<String, dynamic> $params = <String, dynamic>{
      'isHidden': isHidden,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<BaseItemDtoQueryResult, BaseItemDtoQueryResult>(
      $request,
    );
  }

  @override
  Future<Response<dynamic>> _libraryRefreshPost({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Starts a library scan.',
      operationId: 'RefreshLibrary',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Library"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Library/Refresh');
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<List<VirtualFolderInfo>>> _libraryVirtualFoldersGet({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets all virtual folders.',
      operationId: 'GetVirtualFolders',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["LibraryStructure"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Library/VirtualFolders');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<List<VirtualFolderInfo>, VirtualFolderInfo>($request);
  }

  @override
  Future<Response<dynamic>> _libraryVirtualFoldersPost({
    String? name,
    String? collectionType,
    List<String>? paths,
    bool? refreshLibrary,
    required AddVirtualFolderDto? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Adds a virtual folder.',
      operationId: 'AddVirtualFolder',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["LibraryStructure"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Library/VirtualFolders');
    final Map<String, dynamic> $params = <String, dynamic>{
      'name': name,
      'collectionType': collectionType,
      'paths': paths,
      'refreshLibrary': refreshLibrary,
    };
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _libraryVirtualFoldersLibraryOptionsPost({
    required UpdateLibraryOptionsDto? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Update library options.',
      operationId: 'UpdateLibraryOptions',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["LibraryStructure"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Library/VirtualFolders/LibraryOptions');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> _liveTvChannelsGet({
    String? type,
    String? userId,
    int? startIndex,
    bool? isMovie,
    bool? isSeries,
    bool? isNews,
    bool? isKids,
    bool? isSports,
    int? limit,
    bool? isFavorite,
    bool? isLiked,
    bool? isDisliked,
    bool? enableImages,
    int? imageTypeLimit,
    List<Object?>? enableImageTypes,
    List<Object?>? fields,
    bool? enableUserData,
    List<Object?>? sortBy,
    String? sortOrder,
    bool? enableFavoriteSorting,
    bool? addCurrentProgram,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets available live tv channels.',
      operationId: 'GetLiveTvChannels',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["LiveTv"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/LiveTv/Channels');
    final Map<String, dynamic> $params = <String, dynamic>{
      'type': type,
      'userId': userId,
      'startIndex': startIndex,
      'isMovie': isMovie,
      'isSeries': isSeries,
      'isNews': isNews,
      'isKids': isKids,
      'isSports': isSports,
      'limit': limit,
      'isFavorite': isFavorite,
      'isLiked': isLiked,
      'isDisliked': isDisliked,
      'enableImages': enableImages,
      'imageTypeLimit': imageTypeLimit,
      'enableImageTypes': enableImageTypes,
      'fields': fields,
      'enableUserData': enableUserData,
      'sortBy': sortBy,
      'sortOrder': sortOrder,
      'enableFavoriteSorting': enableFavoriteSorting,
      'addCurrentProgram': addCurrentProgram,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<BaseItemDtoQueryResult, BaseItemDtoQueryResult>(
      $request,
    );
  }

  @override
  Future<Response<ListingsProviderInfo>> _liveTvListingProvidersPost({
    String? pw,
    bool? validateListings,
    bool? validateLogin,
    required ListingsProviderInfo? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Adds a listings provider.',
      operationId: 'AddListingProvider',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["LiveTv"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/LiveTv/ListingProviders');
    final Map<String, dynamic> $params = <String, dynamic>{
      'pw': pw,
      'validateListings': validateListings,
      'validateLogin': validateLogin,
    };
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<ListingsProviderInfo, ListingsProviderInfo>($request);
  }

  @override
  Future<Response<dynamic>> _liveTvListingProvidersDelete({
    String? id,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Delete listing provider.',
      operationId: 'DeleteListingProvider',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["LiveTv"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/LiveTv/ListingProviders');
    final Map<String, dynamic> $params = <String, dynamic>{'id': id};
    final Request $request = Request(
      'DELETE',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> _liveTvProgramsGet({
    List<String>? channelIds,
    String? userId,
    DateTime? minStartDate,
    bool? hasAired,
    bool? isAiring,
    DateTime? maxStartDate,
    DateTime? minEndDate,
    DateTime? maxEndDate,
    bool? isMovie,
    bool? isSeries,
    bool? isNews,
    bool? isKids,
    bool? isSports,
    int? startIndex,
    int? limit,
    List<Object?>? sortBy,
    List<Object?>? sortOrder,
    List<String>? genres,
    List<String>? genreIds,
    bool? enableImages,
    int? imageTypeLimit,
    List<Object?>? enableImageTypes,
    bool? enableUserData,
    String? seriesTimerId,
    String? librarySeriesId,
    List<Object?>? fields,
    bool? enableTotalRecordCount,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets available live tv epgs.',
      operationId: 'GetLiveTvPrograms',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["LiveTv"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/LiveTv/Programs');
    final Map<String, dynamic> $params = <String, dynamic>{
      'channelIds': channelIds,
      'userId': userId,
      'minStartDate': minStartDate,
      'hasAired': hasAired,
      'isAiring': isAiring,
      'maxStartDate': maxStartDate,
      'minEndDate': minEndDate,
      'maxEndDate': maxEndDate,
      'isMovie': isMovie,
      'isSeries': isSeries,
      'isNews': isNews,
      'isKids': isKids,
      'isSports': isSports,
      'startIndex': startIndex,
      'limit': limit,
      'sortBy': sortBy,
      'sortOrder': sortOrder,
      'genres': genres,
      'genreIds': genreIds,
      'enableImages': enableImages,
      'imageTypeLimit': imageTypeLimit,
      'enableImageTypes': enableImageTypes,
      'enableUserData': enableUserData,
      'seriesTimerId': seriesTimerId,
      'librarySeriesId': librarySeriesId,
      'fields': fields,
      'enableTotalRecordCount': enableTotalRecordCount,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<BaseItemDtoQueryResult, BaseItemDtoQueryResult>(
      $request,
    );
  }

  @override
  Future<Response<TunerHostInfo>> _liveTvTunerHostsPost({
    required TunerHostInfo? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Adds a tuner host.',
      operationId: 'AddTunerHost',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["LiveTv"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/LiveTv/TunerHosts');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<TunerHostInfo, TunerHostInfo>($request);
  }

  @override
  Future<Response<dynamic>> _liveTvTunerHostsDelete({
    String? id,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Deletes a tuner host.',
      operationId: 'DeleteTunerHost',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["LiveTv"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/LiveTv/TunerHosts');
    final Map<String, dynamic> $params = <String, dynamic>{'id': id};
    final Request $request = Request(
      'DELETE',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<List<TunerHostInfo>>> _liveTvTunersDiscoverGet({
    bool? newDevicesOnly,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Discover tuners.',
      operationId: 'DiscoverTuners',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["LiveTv"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/LiveTv/Tuners/Discover');
    final Map<String, dynamic> $params = <String, dynamic>{
      'newDevicesOnly': newDevicesOnly,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<List<TunerHostInfo>, TunerHostInfo>($request);
  }

  @override
  Future<Response<List<CountryInfo>>> _localizationCountriesGet({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets known countries.',
      operationId: 'GetCountries',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Localization"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Localization/Countries');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<List<CountryInfo>, CountryInfo>($request);
  }

  @override
  Future<Response<List<CultureDto>>> _localizationCulturesGet({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets known cultures.',
      operationId: 'GetCultures',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Localization"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Localization/Cultures');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<List<CultureDto>, CultureDto>($request);
  }

  @override
  Future<Response<List<LocalizationOption>>> _localizationOptionsGet({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets localization options.',
      operationId: 'GetLocalizationOptions',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Localization"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Localization/Options');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<List<LocalizationOption>, LocalizationOption>($request);
  }

  @override
  Future<Response<List<ParentalRating>>> _localizationParentalRatingsGet({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets known parental ratings.',
      operationId: 'GetParentalRatings',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Localization"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Localization/ParentalRatings');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<List<ParentalRating>, ParentalRating>($request);
  }

  @override
  Future<Response<LyricDto>> _audioItemIdLyricsGet({
    required String? itemId,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets an item\'s lyrics.',
      operationId: 'GetLyrics',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Lyrics"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Audio/${itemId}/Lyrics');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<LyricDto, LyricDto>($request);
  }

  @override
  Future<Response<PlaybackInfoResponse>> _itemsItemIdPlaybackInfoPost({
    required String? itemId,
    String? userId,
    int? maxStreamingBitrate,
    int? startTimeTicks,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    int? maxAudioChannels,
    String? mediaSourceId,
    String? liveStreamId,
    bool? autoOpenLiveStream,
    bool? enableDirectPlay,
    bool? enableDirectStream,
    bool? enableTranscoding,
    bool? allowVideoStreamCopy,
    bool? allowAudioStreamCopy,
    required PlaybackInfoDto? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description:
          '''For backwards compatibility parameters can be sent via Query or Body, with Query having higher precedence.
Query parameters are obsolete.''',
      summary: 'Gets live playback media info for an item.',
      operationId: 'GetPostedPlaybackInfo',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["MediaInfo"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Items/${itemId}/PlaybackInfo');
    final Map<String, dynamic> $params = <String, dynamic>{
      'userId': userId,
      'maxStreamingBitrate': maxStreamingBitrate,
      'startTimeTicks': startTimeTicks,
      'audioStreamIndex': audioStreamIndex,
      'subtitleStreamIndex': subtitleStreamIndex,
      'maxAudioChannels': maxAudioChannels,
      'mediaSourceId': mediaSourceId,
      'liveStreamId': liveStreamId,
      'autoOpenLiveStream': autoOpenLiveStream,
      'enableDirectPlay': enableDirectPlay,
      'enableDirectStream': enableDirectStream,
      'enableTranscoding': enableTranscoding,
      'allowVideoStreamCopy': allowVideoStreamCopy,
      'allowAudioStreamCopy': allowAudioStreamCopy,
    };
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<PlaybackInfoResponse, PlaybackInfoResponse>($request);
  }

  @override
  Future<Response<MediaSegmentDtoQueryResult>> _mediaSegmentsItemIdGet({
    required String? itemId,
    List<Object?>? includeSegmentTypes,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets all media segments based on an itemId.',
      operationId: 'GetItemSegments',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["MediaSegments"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/MediaSegments/${itemId}');
    final Map<String, dynamic> $params = <String, dynamic>{
      'includeSegmentTypes': includeSegmentTypes,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<MediaSegmentDtoQueryResult, MediaSegmentDtoQueryResult>(
      $request,
    );
  }

  @override
  Future<Response<List<RecommendationDto>>> _moviesRecommendationsGet({
    String? userId,
    String? parentId,
    List<Object?>? fields,
    int? categoryLimit,
    int? itemLimit,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets movie recommendations.',
      operationId: 'GetMovieRecommendations',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Movies"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Movies/Recommendations');
    final Map<String, dynamic> $params = <String, dynamic>{
      'userId': userId,
      'parentId': parentId,
      'fields': fields,
      'categoryLimit': categoryLimit,
      'itemLimit': itemLimit,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<List<RecommendationDto>, RecommendationDto>($request);
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> _personsGet({
    int? limit,
    String? searchTerm,
    List<Object?>? fields,
    List<Object?>? filters,
    bool? isFavorite,
    bool? enableUserData,
    int? imageTypeLimit,
    List<Object?>? enableImageTypes,
    List<String>? excludePersonTypes,
    List<String>? personTypes,
    String? appearsInItemId,
    String? userId,
    bool? enableImages,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets all persons.',
      operationId: 'GetPersons',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Persons"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Persons');
    final Map<String, dynamic> $params = <String, dynamic>{
      'limit': limit,
      'searchTerm': searchTerm,
      'fields': fields,
      'filters': filters,
      'isFavorite': isFavorite,
      'enableUserData': enableUserData,
      'imageTypeLimit': imageTypeLimit,
      'enableImageTypes': enableImageTypes,
      'excludePersonTypes': excludePersonTypes,
      'personTypes': personTypes,
      'appearsInItemId': appearsInItemId,
      'userId': userId,
      'enableImages': enableImages,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<BaseItemDtoQueryResult, BaseItemDtoQueryResult>(
      $request,
    );
  }

  @override
  Future<Response<PlaylistCreationResult>> _playlistsPost({
    String? name,
    List<String>? ids,
    String? userId,
    String? mediaType,
    required CreatePlaylistDto? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description:
          '''For backwards compatibility parameters can be sent via Query or Body, with Query having higher precedence.
Query parameters are obsolete.''',
      summary: 'Creates a new playlist.',
      operationId: 'CreatePlaylist',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Playlists"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Playlists');
    final Map<String, dynamic> $params = <String, dynamic>{
      'name': name,
      'ids': ids,
      'userId': userId,
      'mediaType': mediaType,
    };
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<PlaylistCreationResult, PlaylistCreationResult>(
      $request,
    );
  }

  @override
  Future<Response<dynamic>> _playlistsPlaylistIdItemsPost({
    required String? playlistId,
    List<String>? ids,
    String? userId,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Adds items to a playlist.',
      operationId: 'AddItemToPlaylist',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Playlists"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Playlists/${playlistId}/Items');
    final Map<String, dynamic> $params = <String, dynamic>{
      'ids': ids,
      'userId': userId,
    };
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _playlistsPlaylistIdItemsDelete({
    required String? playlistId,
    List<String>? entryIds,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Removes items from a playlist.',
      operationId: 'RemoveItemFromPlaylist',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Playlists"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Playlists/${playlistId}/Items');
    final Map<String, dynamic> $params = <String, dynamic>{
      'entryIds': entryIds,
    };
    final Request $request = Request(
      'DELETE',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> _playlistsPlaylistIdItemsGet({
    required String? playlistId,
    String? userId,
    int? startIndex,
    int? limit,
    List<Object?>? fields,
    bool? enableImages,
    bool? enableUserData,
    int? imageTypeLimit,
    List<Object?>? enableImageTypes,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets the original items of a playlist.',
      operationId: 'GetPlaylistItems',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Playlists"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Playlists/${playlistId}/Items');
    final Map<String, dynamic> $params = <String, dynamic>{
      'userId': userId,
      'startIndex': startIndex,
      'limit': limit,
      'fields': fields,
      'enableImages': enableImages,
      'enableUserData': enableUserData,
      'imageTypeLimit': imageTypeLimit,
      'enableImageTypes': enableImageTypes,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<BaseItemDtoQueryResult, BaseItemDtoQueryResult>(
      $request,
    );
  }

  @override
  Future<Response<dynamic>> _sessionsPlayingPost({
    required PlaybackStartInfo? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Reports playback has started within a session.',
      operationId: 'ReportPlaybackStart',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Playstate"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Sessions/Playing');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _sessionsPlayingProgressPost({
    required PlaybackProgressInfo? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Reports playback progress within a session.',
      operationId: 'ReportPlaybackProgress',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Playstate"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Sessions/Playing/Progress');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _sessionsPlayingStoppedPost({
    required PlaybackStopInfo? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Reports playback has stopped within a session.',
      operationId: 'ReportPlaybackStopped',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Playstate"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Sessions/Playing/Stopped');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<UserItemDataDto>> _userPlayedItemsItemIdPost({
    String? userId,
    required String? itemId,
    DateTime? datePlayed,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Marks an item as played for user.',
      operationId: 'MarkPlayedItem',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Playstate"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/UserPlayedItems/${itemId}');
    final Map<String, dynamic> $params = <String, dynamic>{
      'userId': userId,
      'datePlayed': datePlayed,
    };
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<UserItemDataDto, UserItemDataDto>($request);
  }

  @override
  Future<Response<UserItemDataDto>> _userPlayedItemsItemIdDelete({
    String? userId,
    required String? itemId,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Marks an item as unplayed for user.',
      operationId: 'MarkUnplayedItem',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Playstate"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/UserPlayedItems/${itemId}');
    final Map<String, dynamic> $params = <String, dynamic>{'userId': userId};
    final Request $request = Request(
      'DELETE',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<UserItemDataDto, UserItemDataDto>($request);
  }

  @override
  Future<Response<bool>> _quickConnectAuthorizePost({
    required String? code,
    String? userId,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Authorizes a pending quick connect request.',
      operationId: 'AuthorizeQuickConnect',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["QuickConnect"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/QuickConnect/Authorize');
    final Map<String, dynamic> $params = <String, dynamic>{
      'code': code,
      'userId': userId,
    };
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<bool, bool>($request);
  }

  @override
  Future<Response<QuickConnectResult>> _quickConnectConnectGet({
    required String? secret,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Attempts to retrieve authentication information.',
      operationId: 'GetQuickConnectState',
      consumes: [],
      produces: [],
      security: [],
      tags: ["QuickConnect"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/QuickConnect/Connect');
    final Map<String, dynamic> $params = <String, dynamic>{'secret': secret};
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<QuickConnectResult, QuickConnectResult>($request);
  }

  @override
  Future<Response<bool>> _quickConnectEnabledGet({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets the current quick connect state.',
      operationId: 'GetQuickConnectEnabled',
      consumes: [],
      produces: [],
      security: [],
      tags: ["QuickConnect"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/QuickConnect/Enabled');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<bool, bool>($request);
  }

  @override
  Future<Response<QuickConnectResult>> _quickConnectInitiatePost({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Initiate a new quick connect request.',
      operationId: 'InitiateQuickConnect',
      consumes: [],
      produces: [],
      security: [],
      tags: ["QuickConnect"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/QuickConnect/Initiate');
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<QuickConnectResult, QuickConnectResult>($request);
  }

  @override
  Future<Response<RemoteImageResult>> _itemsItemIdRemoteImagesGet({
    required String? itemId,
    String? type,
    int? startIndex,
    int? limit,
    String? providerName,
    bool? includeAllLanguages,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets available remote images for an item.',
      operationId: 'GetRemoteImages',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["RemoteImage"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Items/${itemId}/RemoteImages');
    final Map<String, dynamic> $params = <String, dynamic>{
      'type': type,
      'startIndex': startIndex,
      'limit': limit,
      'providerName': providerName,
      'includeAllLanguages': includeAllLanguages,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<RemoteImageResult, RemoteImageResult>($request);
  }

  @override
  Future<Response<dynamic>> _itemsItemIdRemoteImagesDownloadPost({
    required String? itemId,
    required String? type,
    String? imageUrl,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Downloads a remote image for an item.',
      operationId: 'DownloadRemoteImage',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["RemoteImage"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Items/${itemId}/RemoteImages/Download');
    final Map<String, dynamic> $params = <String, dynamic>{
      'type': type,
      'imageUrl': imageUrl,
    };
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<List<TaskInfo>>> _scheduledTasksGet({
    bool? isHidden,
    bool? isEnabled,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Get tasks.',
      operationId: 'GetTasks',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["ScheduledTasks"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/ScheduledTasks');
    final Map<String, dynamic> $params = <String, dynamic>{
      'isHidden': isHidden,
      'isEnabled': isEnabled,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<List<TaskInfo>, TaskInfo>($request);
  }

  @override
  Future<Response<dynamic>> _scheduledTasksTaskIdTriggersPost({
    required String? taskId,
    required List<TaskTriggerInfo>? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Update specified task triggers.',
      operationId: 'UpdateTask',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["ScheduledTasks"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/ScheduledTasks/${taskId}/Triggers');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _scheduledTasksRunningTaskIdPost({
    required String? taskId,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Start specified task.',
      operationId: 'StartTask',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["ScheduledTasks"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/ScheduledTasks/Running/${taskId}');
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _scheduledTasksRunningTaskIdDelete({
    required String? taskId,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Stop specified task.',
      operationId: 'StopTask',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["ScheduledTasks"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/ScheduledTasks/Running/${taskId}');
    final Request $request = Request(
      'DELETE',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<List<SessionInfoDto>>> _sessionsGet({
    String? controllableByUserId,
    String? deviceId,
    int? activeWithinSeconds,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets a list of sessions.',
      operationId: 'GetSessions',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Session"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Sessions');
    final Map<String, dynamic> $params = <String, dynamic>{
      'controllableByUserId': controllableByUserId,
      'deviceId': deviceId,
      'activeWithinSeconds': activeWithinSeconds,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<List<SessionInfoDto>, SessionInfoDto>($request);
  }

  @override
  Future<Response<dynamic>> _sessionsSessionIdCommandPost({
    required String? sessionId,
    required GeneralCommand? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Issues a full general command to a client.',
      operationId: 'SendFullGeneralCommand',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Session"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Sessions/${sessionId}/Command');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _sessionsCapabilitiesFullPost({
    String? id,
    required ClientCapabilitiesDto? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Updates capabilities for a device.',
      operationId: 'PostFullCapabilities',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Session"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Sessions/Capabilities/Full');
    final Map<String, dynamic> $params = <String, dynamic>{'id': id};
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _sessionsLogoutPost({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Reports that a session has ended.',
      operationId: 'ReportSessionEnded',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Session"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Sessions/Logout');
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> _studiosGet({
    int? startIndex,
    int? limit,
    String? searchTerm,
    String? parentId,
    List<Object?>? fields,
    List<Object?>? excludeItemTypes,
    List<Object?>? includeItemTypes,
    bool? isFavorite,
    bool? enableUserData,
    int? imageTypeLimit,
    List<Object?>? enableImageTypes,
    String? userId,
    String? nameStartsWithOrGreater,
    String? nameStartsWith,
    String? nameLessThan,
    bool? enableImages,
    bool? enableTotalRecordCount,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary:
          'Gets all studios from a given item, folder, or the entire library.',
      operationId: 'GetStudios',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Studios"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Studios');
    final Map<String, dynamic> $params = <String, dynamic>{
      'startIndex': startIndex,
      'limit': limit,
      'searchTerm': searchTerm,
      'parentId': parentId,
      'fields': fields,
      'excludeItemTypes': excludeItemTypes,
      'includeItemTypes': includeItemTypes,
      'isFavorite': isFavorite,
      'enableUserData': enableUserData,
      'imageTypeLimit': imageTypeLimit,
      'enableImageTypes': enableImageTypes,
      'userId': userId,
      'nameStartsWithOrGreater': nameStartsWithOrGreater,
      'nameStartsWith': nameStartsWith,
      'nameLessThan': nameLessThan,
      'enableImages': enableImages,
      'enableTotalRecordCount': enableTotalRecordCount,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<BaseItemDtoQueryResult, BaseItemDtoQueryResult>(
      $request,
    );
  }

  @override
  Future<Response<dynamic>> _syncPlayBufferingPost({
    required BufferRequestDto? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Notify SyncPlay group that member is buffering.',
      operationId: 'SyncPlayBuffering',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["SyncPlay"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/SyncPlay/Buffering');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _syncPlayJoinPost({
    required JoinGroupRequestDto? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Join an existing SyncPlay group.',
      operationId: 'SyncPlayJoinGroup',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["SyncPlay"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/SyncPlay/Join');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _syncPlayLeavePost({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Leave the joined SyncPlay group.',
      operationId: 'SyncPlayLeaveGroup',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["SyncPlay"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/SyncPlay/Leave');
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<List<GroupInfoDto>>> _syncPlayListGet({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets all SyncPlay groups.',
      operationId: 'SyncPlayGetGroups',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["SyncPlay"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/SyncPlay/List');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<List<GroupInfoDto>, GroupInfoDto>($request);
  }

  @override
  Future<Response<GroupInfoDto>> _syncPlayNewPost({
    required NewGroupRequestDto? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Create a new SyncPlay group.',
      operationId: 'SyncPlayCreateGroup',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["SyncPlay"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/SyncPlay/New');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<GroupInfoDto, GroupInfoDto>($request);
  }

  @override
  Future<Response<dynamic>> _syncPlayPausePost({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Request pause in SyncPlay group.',
      operationId: 'SyncPlayPause',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["SyncPlay"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/SyncPlay/Pause');
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _syncPlayPingPost({
    required PingRequestDto? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Update session ping.',
      operationId: 'SyncPlayPing',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["SyncPlay"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/SyncPlay/Ping');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _syncPlayReadyPost({
    required ReadyRequestDto? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Notify SyncPlay group that member is ready for playback.',
      operationId: 'SyncPlayReady',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["SyncPlay"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/SyncPlay/Ready');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _syncPlaySeekPost({
    required SeekRequestDto? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Request seek in SyncPlay group.',
      operationId: 'SyncPlaySeek',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["SyncPlay"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/SyncPlay/Seek');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _syncPlaySetIgnoreWaitPost({
    required IgnoreWaitRequestDto? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Request SyncPlay group to ignore member during group-wait.',
      operationId: 'SyncPlaySetIgnoreWait',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["SyncPlay"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/SyncPlay/SetIgnoreWait');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _syncPlaySetNewQueuePost({
    required PlayRequestDto? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Request to set new playlist in SyncPlay group.',
      operationId: 'SyncPlaySetNewQueue',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["SyncPlay"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/SyncPlay/SetNewQueue');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _syncPlayUnpausePost({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Request unpause in SyncPlay group.',
      operationId: 'SyncPlayUnpause',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["SyncPlay"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/SyncPlay/Unpause');
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<SystemInfo>> _systemInfoGet({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets information about the server.',
      operationId: 'GetSystemInfo',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["System"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/System/Info');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<SystemInfo, SystemInfo>($request);
  }

  @override
  Future<Response<PublicSystemInfo>> _systemInfoPublicGet({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets public information about the server.',
      operationId: 'GetPublicSystemInfo',
      consumes: [],
      produces: [],
      security: [],
      tags: ["System"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/System/Info/Public');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<PublicSystemInfo, PublicSystemInfo>($request);
  }

  @override
  Future<Response<SystemStorageDto>> _systemInfoStorageGet({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets information about the server.',
      operationId: 'GetSystemStorage',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["System"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/System/Info/Storage');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<SystemStorageDto, SystemStorageDto>($request);
  }

  @override
  Future<Response<dynamic>> _systemRestartPost({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Restarts the application.',
      operationId: 'RestartApplication',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["System"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/System/Restart');
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _systemShutdownPost({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Shuts down the application.',
      operationId: 'ShutdownApplication',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["System"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/System/Shutdown');
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<UtcTimeResponse>> _getUtcTimeGet({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets the current UTC time.',
      operationId: 'GetUtcTime',
      consumes: [],
      produces: [],
      security: [],
      tags: ["TimeSync"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/GetUtcTime');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<UtcTimeResponse, UtcTimeResponse>($request);
  }

  @override
  Future<Response<String>> _videosItemIdTrickplayWidthTilesM3u8Get({
    required String? itemId,
    required int? width,
    String? mediaSourceId,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets an image tiles playlist for trickplay.',
      operationId: 'GetTrickplayHlsPlaylist',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Trickplay"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse(
      '/Videos/${itemId}/Trickplay/${width}/tiles.m3u8',
    );
    final Map<String, dynamic> $params = <String, dynamic>{
      'mediaSourceId': mediaSourceId,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<String, String>($request);
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> _showsSeriesIdEpisodesGet({
    required String? seriesId,
    String? userId,
    List<Object?>? fields,
    int? season,
    String? seasonId,
    bool? isMissing,
    String? adjacentTo,
    String? startItemId,
    int? startIndex,
    int? limit,
    bool? enableImages,
    int? imageTypeLimit,
    List<Object?>? enableImageTypes,
    bool? enableUserData,
    String? sortBy,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets episodes for a tv season.',
      operationId: 'GetEpisodes',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["TvShows"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Shows/${seriesId}/Episodes');
    final Map<String, dynamic> $params = <String, dynamic>{
      'userId': userId,
      'fields': fields,
      'season': season,
      'seasonId': seasonId,
      'isMissing': isMissing,
      'adjacentTo': adjacentTo,
      'startItemId': startItemId,
      'startIndex': startIndex,
      'limit': limit,
      'enableImages': enableImages,
      'imageTypeLimit': imageTypeLimit,
      'enableImageTypes': enableImageTypes,
      'enableUserData': enableUserData,
      'sortBy': sortBy,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<BaseItemDtoQueryResult, BaseItemDtoQueryResult>(
      $request,
    );
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> _showsSeriesIdSeasonsGet({
    required String? seriesId,
    String? userId,
    List<Object?>? fields,
    bool? isSpecialSeason,
    bool? isMissing,
    String? adjacentTo,
    bool? enableImages,
    int? imageTypeLimit,
    List<Object?>? enableImageTypes,
    bool? enableUserData,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets seasons for a tv series.',
      operationId: 'GetSeasons',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["TvShows"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Shows/${seriesId}/Seasons');
    final Map<String, dynamic> $params = <String, dynamic>{
      'userId': userId,
      'fields': fields,
      'isSpecialSeason': isSpecialSeason,
      'isMissing': isMissing,
      'adjacentTo': adjacentTo,
      'enableImages': enableImages,
      'imageTypeLimit': imageTypeLimit,
      'enableImageTypes': enableImageTypes,
      'enableUserData': enableUserData,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<BaseItemDtoQueryResult, BaseItemDtoQueryResult>(
      $request,
    );
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> _showsNextUpGet({
    String? userId,
    int? startIndex,
    int? limit,
    List<Object?>? fields,
    String? seriesId,
    String? parentId,
    bool? enableImages,
    int? imageTypeLimit,
    List<Object?>? enableImageTypes,
    bool? enableUserData,
    DateTime? nextUpDateCutoff,
    bool? enableTotalRecordCount,
    bool? disableFirstEpisode,
    bool? enableResumable,
    bool? enableRewatching,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets a list of next up episodes.',
      operationId: 'GetNextUp',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["TvShows"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Shows/NextUp');
    final Map<String, dynamic> $params = <String, dynamic>{
      'userId': userId,
      'startIndex': startIndex,
      'limit': limit,
      'fields': fields,
      'seriesId': seriesId,
      'parentId': parentId,
      'enableImages': enableImages,
      'imageTypeLimit': imageTypeLimit,
      'enableImageTypes': enableImageTypes,
      'enableUserData': enableUserData,
      'nextUpDateCutoff': nextUpDateCutoff,
      'enableTotalRecordCount': enableTotalRecordCount,
      'disableFirstEpisode': disableFirstEpisode,
      'enableResumable': enableResumable,
      'enableRewatching': enableRewatching,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<BaseItemDtoQueryResult, BaseItemDtoQueryResult>(
      $request,
    );
  }

  @override
  Future<Response<List<UserDto>>> _usersGet({
    bool? isHidden,
    bool? isDisabled,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets a list of users.',
      operationId: 'GetUsers',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["User"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Users');
    final Map<String, dynamic> $params = <String, dynamic>{
      'isHidden': isHidden,
      'isDisabled': isDisabled,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<List<UserDto>, UserDto>($request);
  }

  @override
  Future<Response<dynamic>> _usersUserIdDelete({
    required String? userId,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Deletes a user.',
      operationId: 'DeleteUser',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["User"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Users/${userId}');
    final Request $request = Request(
      'DELETE',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<dynamic>> _usersUserIdPolicyPost({
    required String? userId,
    required UserPolicy? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Updates a user policy.',
      operationId: 'UpdateUserPolicy',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["User"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Users/${userId}/Policy');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<AuthenticationResult>> _usersAuthenticateByNamePost({
    required AuthenticateUserByName? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Authenticates a user by name.',
      operationId: 'AuthenticateUserByName',
      consumes: [],
      produces: [],
      security: [],
      tags: ["User"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Users/AuthenticateByName');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<AuthenticationResult, AuthenticationResult>($request);
  }

  @override
  Future<Response<AuthenticationResult>>
  _usersAuthenticateWithQuickConnectPost({
    required QuickConnectDto? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Authenticates a user with quick connect.',
      operationId: 'AuthenticateWithQuickConnect',
      consumes: [],
      produces: [],
      security: [],
      tags: ["User"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Users/AuthenticateWithQuickConnect');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<AuthenticationResult, AuthenticationResult>($request);
  }

  @override
  Future<Response<dynamic>> _usersConfigurationPost({
    String? userId,
    required UserConfiguration? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Updates a user configuration.',
      operationId: 'UpdateUserConfiguration',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["User"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Users/Configuration');
    final Map<String, dynamic> $params = <String, dynamic>{'userId': userId};
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<UserDto>> _usersMeGet({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets the user based on auth token.',
      operationId: 'GetCurrentUser',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["User"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Users/Me');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<UserDto, UserDto>($request);
  }

  @override
  Future<Response<UserDto>> _usersNewPost({
    required CreateUserByName? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Creates a user.',
      operationId: 'CreateUserByName',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["User"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Users/New');
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      tag: swaggerMetaData,
    );
    return client.send<UserDto, UserDto>($request);
  }

  @override
  Future<Response<dynamic>> _usersPasswordPost({
    String? userId,
    required UpdateUserPassword? body,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Updates a user\'s password.',
      operationId: 'UpdateUserPassword',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["User"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Users/Password');
    final Map<String, dynamic> $params = <String, dynamic>{'userId': userId};
    final $body = body;
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      body: $body,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<dynamic, dynamic>($request);
  }

  @override
  Future<Response<List<UserDto>>> _usersPublicGet({
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary:
          'Gets a list of publicly visible users for display on a login screen.',
      operationId: 'GetPublicUsers',
      consumes: [],
      produces: [],
      security: [],
      tags: ["User"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Users/Public');
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      tag: swaggerMetaData,
    );
    return client.send<List<UserDto>, UserDto>($request);
  }

  @override
  Future<Response<List<BaseItemDto>>> _itemsItemIdSpecialFeaturesGet({
    String? userId,
    required String? itemId,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets special features for an item.',
      operationId: 'GetSpecialFeatures',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["UserLibrary"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Items/${itemId}/SpecialFeatures');
    final Map<String, dynamic> $params = <String, dynamic>{'userId': userId};
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<List<BaseItemDto>, BaseItemDto>($request);
  }

  @override
  Future<Response<List<BaseItemDto>>> _usersUserIdItemsLatestGet({
    required String? userId,
    String? parentId,
    List<Object?>? fields,
    List<Object?>? includeItemTypes,
    bool? isPlayed,
    bool? enableImages,
    int? imageTypeLimit,
    List<Object?>? enableImageTypes,
    bool? enableUserData,
    int? limit,
    bool? groupItems,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets latest media.',
      operationId: 'GetLatestMedia',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["UserLibrary"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('Users/${userId}/Items/Latest');
    final Map<String, dynamic> $params = <String, dynamic>{
      'parentId': parentId,
      'fields': fields,
      'includeItemTypes': includeItemTypes,
      'isPlayed': isPlayed,
      'enableImages': enableImages,
      'imageTypeLimit': imageTypeLimit,
      'enableImageTypes': enableImageTypes,
      'enableUserData': enableUserData,
      'limit': limit,
      'groupItems': groupItems,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<List<BaseItemDto>, BaseItemDto>($request);
  }

  @override
  Future<Response<UserItemDataDto>> _userFavoriteItemsItemIdPost({
    String? userId,
    required String? itemId,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Marks an item as a favorite.',
      operationId: 'MarkFavoriteItem',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["UserLibrary"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/UserFavoriteItems/${itemId}');
    final Map<String, dynamic> $params = <String, dynamic>{'userId': userId};
    final Request $request = Request(
      'POST',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<UserItemDataDto, UserItemDataDto>($request);
  }

  @override
  Future<Response<UserItemDataDto>> _userFavoriteItemsItemIdDelete({
    String? userId,
    required String? itemId,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Unmarks item as a favorite.',
      operationId: 'UnmarkFavoriteItem',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["UserLibrary"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/UserFavoriteItems/${itemId}');
    final Map<String, dynamic> $params = <String, dynamic>{'userId': userId};
    final Request $request = Request(
      'DELETE',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<UserItemDataDto, UserItemDataDto>($request);
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> _userViewsGet({
    String? userId,
    bool? includeExternalContent,
    List<Object?>? presetViews,
    bool? includeHidden,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Get user views.',
      operationId: 'GetUserViews',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["UserViews"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/UserViews');
    final Map<String, dynamic> $params = <String, dynamic>{
      'userId': userId,
      'includeExternalContent': includeExternalContent,
      'presetViews': presetViews,
      'includeHidden': includeHidden,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<BaseItemDtoQueryResult, BaseItemDtoQueryResult>(
      $request,
    );
  }

  @override
  Future<Response<String>> _videosItemIdStreamContainerGet({
    required String? itemId,
    required String? container,
    bool? $static,
    String? params,
    String? tag,
    String? deviceProfileId,
    String? playSessionId,
    String? segmentContainer,
    int? segmentLength,
    int? minSegments,
    String? mediaSourceId,
    String? deviceId,
    String? audioCodec,
    bool? enableAutoStreamCopy,
    bool? allowVideoStreamCopy,
    bool? allowAudioStreamCopy,
    bool? breakOnNonKeyFrames,
    int? audioSampleRate,
    int? maxAudioBitDepth,
    int? audioBitRate,
    int? audioChannels,
    int? maxAudioChannels,
    String? profile,
    String? level,
    num? framerate,
    num? maxFramerate,
    bool? copyTimestamps,
    int? startTimeTicks,
    int? width,
    int? height,
    int? maxWidth,
    int? maxHeight,
    int? videoBitRate,
    int? subtitleStreamIndex,
    String? subtitleMethod,
    int? maxRefFrames,
    int? maxVideoBitDepth,
    bool? requireAvc,
    bool? deInterlace,
    bool? requireNonAnamorphic,
    int? transcodingMaxAudioChannels,
    int? cpuCoreLimit,
    String? liveStreamId,
    bool? enableMpegtsM2TsMode,
    String? videoCodec,
    String? subtitleCodec,
    String? transcodeReasons,
    int? audioStreamIndex,
    int? videoStreamIndex,
    String? context,
    Object? streamOptions,
    bool? enableAudioVbrEncoding,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Gets a video stream.',
      operationId: 'GetVideoStreamByContainer',
      consumes: [],
      produces: [],
      security: [],
      tags: ["Videos"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Videos/${itemId}/stream.${container}');
    final Map<String, dynamic> $params = <String, dynamic>{
      'static': $static,
      'params': params,
      'tag': tag,
      'deviceProfileId': deviceProfileId,
      'playSessionId': playSessionId,
      'segmentContainer': segmentContainer,
      'segmentLength': segmentLength,
      'minSegments': minSegments,
      'mediaSourceId': mediaSourceId,
      'deviceId': deviceId,
      'audioCodec': audioCodec,
      'enableAutoStreamCopy': enableAutoStreamCopy,
      'allowVideoStreamCopy': allowVideoStreamCopy,
      'allowAudioStreamCopy': allowAudioStreamCopy,
      'breakOnNonKeyFrames': breakOnNonKeyFrames,
      'audioSampleRate': audioSampleRate,
      'maxAudioBitDepth': maxAudioBitDepth,
      'audioBitRate': audioBitRate,
      'audioChannels': audioChannels,
      'maxAudioChannels': maxAudioChannels,
      'profile': profile,
      'level': level,
      'framerate': framerate,
      'maxFramerate': maxFramerate,
      'copyTimestamps': copyTimestamps,
      'startTimeTicks': startTimeTicks,
      'width': width,
      'height': height,
      'maxWidth': maxWidth,
      'maxHeight': maxHeight,
      'videoBitRate': videoBitRate,
      'subtitleStreamIndex': subtitleStreamIndex,
      'subtitleMethod': subtitleMethod,
      'maxRefFrames': maxRefFrames,
      'maxVideoBitDepth': maxVideoBitDepth,
      'requireAvc': requireAvc,
      'deInterlace': deInterlace,
      'requireNonAnamorphic': requireNonAnamorphic,
      'transcodingMaxAudioChannels': transcodingMaxAudioChannels,
      'cpuCoreLimit': cpuCoreLimit,
      'liveStreamId': liveStreamId,
      'enableMpegtsM2TsMode': enableMpegtsM2TsMode,
      'videoCodec': videoCodec,
      'subtitleCodec': subtitleCodec,
      'transcodeReasons': transcodeReasons,
      'audioStreamIndex': audioStreamIndex,
      'videoStreamIndex': videoStreamIndex,
      'context': context,
      'streamOptions': streamOptions,
      'enableAudioVbrEncoding': enableAudioVbrEncoding,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<String, String>($request);
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> _yearsGet({
    int? startIndex,
    int? limit,
    List<Object?>? sortOrder,
    String? parentId,
    List<Object?>? fields,
    List<Object?>? excludeItemTypes,
    List<Object?>? includeItemTypes,
    List<Object?>? mediaTypes,
    List<Object?>? sortBy,
    bool? enableUserData,
    int? imageTypeLimit,
    List<Object?>? enableImageTypes,
    String? userId,
    bool? recursive,
    bool? enableImages,
    SwaggerMetaData swaggerMetaData = const SwaggerMetaData(
      description: '',
      summary: 'Get years.',
      operationId: 'GetYears',
      consumes: [],
      produces: [],
      security: ["CustomAuthentication"],
      tags: ["Years"],
      deprecated: false,
    ),
  }) {
    final Uri $url = Uri.parse('/Years');
    final Map<String, dynamic> $params = <String, dynamic>{
      'startIndex': startIndex,
      'limit': limit,
      'sortOrder': sortOrder,
      'parentId': parentId,
      'fields': fields,
      'excludeItemTypes': excludeItemTypes,
      'includeItemTypes': includeItemTypes,
      'mediaTypes': mediaTypes,
      'sortBy': sortBy,
      'enableUserData': enableUserData,
      'imageTypeLimit': imageTypeLimit,
      'enableImageTypes': enableImageTypes,
      'userId': userId,
      'recursive': recursive,
      'enableImages': enableImages,
    };
    final Request $request = Request(
      'GET',
      $url,
      client.baseUrl,
      parameters: $params,
      tag: swaggerMetaData,
    );
    return client.send<BaseItemDtoQueryResult, BaseItemDtoQueryResult>(
      $request,
    );
  }
}
