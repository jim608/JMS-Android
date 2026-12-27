import 'dart:async';
import 'dart:convert';

import 'package:chopper/chopper.dart';
import 'package:crypto/crypto.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:jms/models/last_seen_notifications_model.dart';
import 'package:jms/models/seerr_credentials_model.dart';
import 'package:jms/seerr/seerr_chopper_service.dart';
import 'package:jms/seerr/seerr_json_converter.dart';
import 'package:jms/seerr/seerr_models.dart';
import 'package:jms/util/deep_link_helper.dart';
import 'package:jms/util/http_status_log.dart';

const String updateTaskName = 'nl.jknaapen.fladder.update_notifications_check';
const String updateTaskNameDebug = 'nl.jknaapen.fladder.update_notifications_check_debug';

class NotificationHelpers {
  static String buildDetailsDeepLink(String id, {String? userId, String? serverId}) =>
      buildDeepLink('details', {'id': id, 'userId': userId, 'serverId': serverId});

  static String buildSeerrDeepLink(String mediaType, int? tmdbId, {String? userId, String? serverId}) =>
      buildDeepLink(tmdbId == null ? 'seerr' : 'seerr/$mediaType/$tmdbId', {'userId': userId, 'serverId': serverId});

  static String digest(List<Object?> values) => sha256.convert(utf8.encode(jsonEncode(values))).toString();

  static List<LastSeenModel> replaceOrAppendLastSeen(List<LastSeenModel> servers, LastSeenModel saved) {
    final server = saved.serverId;
    return [
      for (final row in servers)
        if (server == null || row.userId != saved.userId || row.serverId != server) row,
      saved,
    ];
  }

  static SeerrChopperService createSeerrClient(SeerrCredentialsModel credentials) {
    final chopper = ChopperClient(
      baseUrl: Uri.parse(credentials.serverUrl),
      converter: const SeerrJsonConverter(),
      interceptors: [
        _WorkerSeerrAuthInterceptor(
            apiKey: credentials.apiKey.trim(),
            cookie: credentials.sessionCookie.trim(),
            customHeaders: credentials.customHeaders),
        HttpStatusLog.seerr,
      ],
    );

    return SeerrChopperService.create(chopper);
  }

  static const _timeout = Duration(seconds: 15);

  static Future<List<SeerrMediaRequest>> fetchSeerrRequests(
    SeerrChopperService api,
    DateTime since,
    int limit,
    String accountId,
  ) async {
    final me = await api.getMe().timeout(_timeout);
    final userId = me.body?.id;
    if (!me.isSuccessful || userId == null) throw StateError('Seerr user unavailable');
    final linked = me.body?.jellyfinUserId;
    String canonical(String id) => id.replaceAll('-', '').toLowerCase();
    if (linked != null && linked.isNotEmpty && canonical(linked) != canonical(accountId)) {
      throw StateError('Seerr linked account changed');
    }
    final response = await api.getRequests(take: limit, skip: 0).timeout(_timeout);
    final requests = response.body?.results;
    if (!response.isSuccessful || requests == null) throw StateError('Seerr requests unavailable');
    return requests.reversed.where((request) {
      if (request.requestedBy?.id == userId) return false;
      return (request.updatedAt ?? request.createdAt)?.isAfter(since) == true;
    }).toList();
  }

  static Future<List<dto.BaseItemDto>> fetchLatestItems(
    String baseUrl,
    String userId,
    String token,
    int limit, {
    bool includeHiddenViews = false,
    required DateTime since,
  }) async {
    final trimmed = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final api = dto.JellyfinOpenApi.create(baseUrl: Uri.parse(trimmed), interceptors: [_WorkerAuthInterceptor(token)]);
    try {
      final parents = <String?>{};
      if (includeHiddenViews) {
        final response = await api.userViewsGet(userId: userId, includeHidden: true).timeout(_timeout);
        final views = response.body?.items;
        if (!response.isSuccessful ||
            views == null ||
            (response.body?.startIndex ?? 0) != 0 ||
            (response.body?.totalRecordCount ?? views.length) != views.length) {
          throw StateError('Incomplete Jellyfin views');
        }
        for (final view in views) {
          if (view.collectionType == dto.CollectionType.livetv) continue;
          if (view.id?.isNotEmpty != true) throw StateError('Invalid Jellyfin view');
          parents.add(view.id);
        }
      }
      if (parents.isEmpty) parents.add(null);

      // A partial view must never advance the watermark for an entire server.
      // Latest is bounded per library so an active view can fill its own window.
      final unique = <String, dto.BaseItemDto>{};
      DateTime? added(dto.BaseItemDto item) => item.dateLastMediaAdded ?? item.dateCreated;
      Future<List<dto.BaseItemDto>> latest(String? parent, int take) async {
        final response = await api
            .usersUserIdItemsLatestGet(
              userId: userId,
              parentId: parent,
              enableUserData: false,
              enableImages: false,
              imageTypeLimit: 0,
              fields: const [
                dto.ItemFields.originaltitle,
                dto.ItemFields.datecreated,
                dto.ItemFields.datelastmediaadded,
                dto.ItemFields.datelastrefreshed,
                dto.ItemFields.datelastsaved,
              ],
              limit: take,
            )
            .timeout(_timeout);
        final items = response.body;
        if (!response.isSuccessful || items == null) throw StateError('Incomplete Jellyfin arrivals');
        return items;
      }

      final window = limit.clamp(1, 100);
      final share = (window / parents.length).ceil();
      for (final parent in parents) {
        var items = await latest(parent, share);
        // Only expand a full recent page. Inactive libraries share the original budget.
        if (share < window && items.length == share && items.every((item) => added(item)?.isAfter(since) == true)) {
          items = await latest(parent, window);
        }
        for (final item in items) {
          final id = item.id;
          final date = added(item);
          if (_isLiveTvItem(item) || date == null || !date.isAfter(since)) continue;
          if (id == null || id.isEmpty) throw StateError('Invalid Jellyfin arrival');
          final previous = unique[id];
          if (previous == null || date.isAfter(added(previous)!)) unique[id] = item;
        }
      }
      return unique.values.toList()..sort((a, b) => added(a)!.compareTo(added(b)!));
    } finally {
      api.client.dispose();
    }
  }
}

const _liveTvItemKinds = {
  dto.BaseItemKind.channel,
  dto.BaseItemKind.livetvchannel,
  dto.BaseItemKind.livetvprogram,
  dto.BaseItemKind.program,
  dto.BaseItemKind.recording,
};

bool _isLiveTvItem(dto.BaseItemDto item) => _liveTvItemKinds.contains(item.type) || item.channelId != null;

class _WorkerAuthInterceptor implements Interceptor {
  _WorkerAuthInterceptor(this.token);

  final String token;

  @override
  FutureOr<Response<BodyType>> intercept<BodyType>(Chain<BodyType> chain) {
    final headers = <String, String>{...chain.request.headers};
    headers['Authorization'] = 'MediaBrowser Token="$token"';
    final request = chain.request.copyWith(headers: headers);
    return chain.proceed(request);
  }
}

class _WorkerSeerrAuthInterceptor implements Interceptor {
  _WorkerSeerrAuthInterceptor({required this.apiKey, required this.cookie, required this.customHeaders});

  final String apiKey;
  final String cookie;
  final Map<String, String> customHeaders;

  @override
  FutureOr<Response<BodyType>> intercept<BodyType>(Chain<BodyType> chain) {
    final headers = <String, String>{...chain.request.headers};
    if (apiKey.isNotEmpty) {
      headers['X-Api-Key'] = apiKey;
    } else if (cookie.isNotEmpty) {
      headers['Cookie'] = cookie;
    }
    headers.addAll(customHeaders);
    final request = chain.request.copyWith(headers: headers);
    return chain.proceed(request);
  }
}
