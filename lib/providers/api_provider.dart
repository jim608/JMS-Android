import 'dart:async';
import 'dart:developer';
import 'dart:io';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:http/http.dart' as http;
import 'package:punycoder/punycoder.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:jms/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:jms/providers/auth_provider.dart';
import 'package:jms/providers/connectivity_provider.dart';
import 'package:jms/providers/service_provider.dart';
import 'package:jms/providers/user_provider.dart';
import 'package:jms/util/seerr_http_client.dart'
    if (dart.library.html) 'package:jms/util/seerr_http_client_web.dart';
part 'api_provider.g.dart';

final serverUrlProvider = StateProvider<String?>((ref) {
  final userCredentials = ref.watch(userProvider.select((value) => value?.credentials));
  final tempUrl = ref.watch(authProvider.select((value) => value.serverLoginModel?.tempCredentials.url));
  String? newUrl;

  if (userCredentials?.url.isNotEmpty == true) {
    newUrl = userCredentials?.url;
  } else if (tempUrl?.isNotEmpty == true) {
    newUrl = tempUrl;
  } else {
    newUrl = null;
  }

  return normalizeUrl(newUrl ?? "");
});

@Riverpod(keepAlive: true)
class JellyApi extends _$JellyApi {
  @override
  JellyService build() {
    final api = JellyfinOpenApi.create(interceptors: JellyRequest.forSession(ref));
    ref.onDispose(api.client.dispose);
    return JellyService(ref, api);
  }
}

// Each captured session owns its own transport. Tests can supply a local
// client on Web as well as native without changing the browser cookie policy.
final jellyfinPrivateClientFactoryProvider =
    Provider<http.Client Function()>((ref) => createJellyfinHttpClient);

JellyfinOpenApi createJellyfinApiForAccount(Ref ref, String baseUrl, Map<String, String> headers,
    {bool privateLink = false}) {
  return JellyfinOpenApi.create(
    httpClient: privateLink ? ref.read(jellyfinPrivateClientFactoryProvider)() : null,
    interceptors: [
      _TempJellyRequest(baseUrl: baseUrl, headers: headers),
      if (!privateLink) JellyResponse(ref),
      if (!privateLink) HttpLoggingInterceptor(level: Level.basic),
    ],
  );
}

class _TempJellyRequest implements Interceptor {
  _TempJellyRequest({required this.baseUrl, required this.headers});

  final String baseUrl;
  final Map<String, String> headers;

  @override
  FutureOr<Response<BodyType>> intercept<BodyType>(Chain<BodyType> chain) async {
    if (baseUrl.isEmpty) throw const HttpException('No server URL provided for temp request');

    final request = applyHeaders(chain.request.copyWith(baseUri: Uri.parse(baseUrl)), headers);
    return chain.proceed(request);
  }
}

final int _maxRetries = 3;

bool _isConnectionError(Object e) {
  return e is IOException || e is TimeoutException;
}

class JellyRequest implements Interceptor {
  JellyRequest._(this.ref, this._active);

  final Ref ref;
  final bool Function() _active;

  static List<Interceptor> forSession(Ref ref) {
    // Chopper snapshots the interceptor list synchronously, then awaits query
    // conversion. Rotate the request guard even for A -> B -> A in one event.
    var generation = 0;
    JellyRequest guard(int origin) => JellyRequest._(ref, () => generation == origin);
    final stages = <Interceptor>[guard(generation), JellyResponse(ref), HttpLoggingInterceptor(level: Level.basic)];
    void retire() => stages.first = guard(++generation);

    ref.listen(userProvider.select((user) => (user?.id, user?.credentials)), (_, _) => retire());
    ref.listen(authProvider.select((auth) => auth.serverLoginModel?.tempCredentials), (_, _) {
      if (ref.read(userProvider) == null) retire();
    });
    return stages;
  }

  void _checkSession([String? url]) {
    if (!_active() || !ref.mounted || (url != null && ref.read(serverUrlProvider) != url)) {
      throw StateError('Jellyfin request session changed');
    }
  }

  @override
  FutureOr<Response<BodyType>> intercept<BodyType>(Chain<BodyType> chain) async {
    _checkSession();
    final connectivityNotifier = ref.read(connectivityStatusProvider.notifier);
    final serverUrl = ref.read(serverUrlProvider);

    if (serverUrl == null || serverUrl.isEmpty) {
      throw const HttpException('No server URL provided');
    }

    final loginModel = ref.read(userProvider)?.credentials ?? ref.read(authProvider).serverLoginModel?.tempCredentials;
    if (loginModel == null) {
      throw UnimplementedError();
    }

    await connectivityNotifier.waitForProbe();
    _checkSession(serverUrl);
    final request = applyHeaders(chain.request.copyWith(baseUri: Uri.parse(serverUrl)), loginModel.header(ref));
    final generation = connectivityNotifier.requestGeneration;

    for (var attempt = 0; attempt <= _maxRetries; attempt++) {
      _checkSession(serverUrl);
      try {
        final response = await chain.proceed(request);
        _checkSession(serverUrl);
        final body = response.body;
        if (body is BaseItemDtoQueryResult &&
            body.totalRecordCount != null &&
            response.isSuccessful &&
            chain.request.method == 'GET' &&
            response.headers['content-type']?.split(';').first.trim().toLowerCase() == 'application/json') {
          connectivityNotifier.confirmLibraryResponse(generation, serverUrl);
        }
        unawaited(connectivityNotifier.checkConnectivityThrottled());
        return response;
      } catch (e) {
        _checkSession(serverUrl);
        if (!_isConnectionError(e) || attempt == _maxRetries) {
          unawaited(connectivityNotifier.checkConnectivity(immediate: true));
          rethrow;
        }

        final delay = Duration(milliseconds: 200 * (attempt + 1));
        log('Connection failed (attempt ${attempt + 1}/$_maxRetries), retrying in ${delay.inMilliseconds}ms: $e');
        await Future.delayed(delay);
      }
    }
    throw StateError('Unexpected state in JellyRequest.intercept');
  }
}

/// Whether [url] already carries an http or https scheme.
/// Uses toLowerCase() because users may type mixed-case schemes (e.g. Https://, HTTP://).
bool hasHttpScheme(String url) {
  final lower = url.toLowerCase();
  return lower.startsWith('http://') || lower.startsWith('https://');
}

String normalizeUrl(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return '';

  final withScheme = hasHttpScheme(trimmed) ? trimmed : 'http://$trimmed';
  final parsed = Uri.parse(withScheme);

  // Only punycode non-ASCII hostnames. IP addresses are always ASCII, so no special handling needed.
  final host = parsed.host;
  final hasNonAscii = host.runes.any((c) => c > 0x7F);

  if (!hasNonAscii) return parsed.toString();

  try {
    final encodedHost = const PunycodeCodec().encode(host);
    return parsed.replace(host: encodedHost).toString();
  } catch (_) {
    return parsed.toString();
  }
}

Future<String?> _probeUrl(String baseUrl, String endpoint) async {
  try {
    await http.head(Uri.parse('$baseUrl$endpoint')).timeout(const Duration(seconds: 5));
    // Any HTTP response (including 4xx/5xx) means the server is reachable at this URL.
    // This only acts as scheme detection, not as health check.
    return baseUrl;
  } catch (e) {
    log('Probe failed for $baseUrl$endpoint: $e');
  }
  return null;
}

/// Probes a Seerr server URL by hitting /api/v1/status.
Future<String?> probeSeerrUrl(String baseUrl) => _probeUrl(baseUrl, '/api/v1/status');

/// Probes a Jellyfin server URL by hitting /System/Info/Public.
Future<String?> probeJellyfinUrl(String baseUrl) => _probeUrl(baseUrl, '/System/Info/Public');

/// Result of [probeAndNormalizeUrl]: the resolved URL and whether a probe succeeded.
typedef ProbeResult = ({String url, bool probed});

/// Tries https and http in parallel using [probeFn] if no scheme is provided.
/// Always returns a usable URL (falls back to https when both probes fail).
/// If a scheme is already present, returns the normalized URL without probing.
Future<ProbeResult> probeAndNormalizeUrl(String url, Future<String?> Function(String) probeFn) async {
  if (!hasHttpScheme(url)) {
    final httpsUrl = normalizeUrl('https://$url');
    final httpUrl = normalizeUrl('http://$url');
    final httpFuture = probeFn(httpUrl);
    final httpsResult = await probeFn(httpsUrl);
    if (httpsResult != null) return (url: httpsResult, probed: true);
    final httpResult = await httpFuture;
    return (url: httpResult ?? httpsUrl, probed: httpResult != null);
  }
  return (url: normalizeUrl(url), probed: true);
}

Uri? tryParseServerBaseUri(String? url) {
  if (url == null) return null;
  final trimmed = url.trim();
  if (trimmed.isEmpty) return null;

  final parsed = Uri.tryParse(trimmed);
  if (parsed == null || parsed.scheme.isEmpty || parsed.host.isEmpty) return null;
  return parsed;
}

Uri? serverBaseUri(Ref ref) => tryParseServerBaseUri(ref.read(serverUrlProvider));

Uri? buildServerUriFromBase(
  String baseUrl, {
  List<String> pathSegments = const [],
  String? relativeUrl,
  Map<String, String?>? queryParameters,
}) {
  final base = tryParseServerBaseUri(baseUrl);
  if (base == null) return null;

  Uri? relative;
  if (relativeUrl != null && relativeUrl.trim().isNotEmpty) {
    relative = Uri.tryParse(relativeUrl.trim());
  }

  if (relative?.hasScheme == true && relative?.host.isNotEmpty == true) {
    return relative;
  }

  final baseSegments = base.pathSegments.where((s) => s.isNotEmpty).toList(growable: false);
  final relSegments = (relative?.pathSegments ?? const <String>[]).where((s) => s.isNotEmpty).toList(growable: false);
  final extraSegments = pathSegments.where((s) => s.isNotEmpty).toList(growable: false);

  final mergedSegments = <String>[...baseSegments, ...relSegments, ...extraSegments];

  final mergedQuery = <String, String>{...?(relative?.queryParameters)};
  if (queryParameters != null) {
    for (final entry in queryParameters.entries) {
      final value = entry.value;
      if (value == null) continue;
      mergedQuery[entry.key] = value;
    }
  }

  return Uri(
    scheme: base.scheme,
    userInfo: base.userInfo,
    host: base.host,
    port: base.hasPort ? base.port : null,
    pathSegments: mergedSegments,
    queryParameters: mergedQuery.isNotEmpty ? mergedQuery : null,
    fragment: relative?.hasFragment == true ? relative!.fragment : null,
  );
}

Uri? buildServerUri(
  Ref ref, {
  List<String> pathSegments = const [],
  String? relativeUrl,
  Map<String, String?>? queryParameters,
}) {
  final baseUrl = ref.read(serverUrlProvider);
  if (baseUrl == null || baseUrl.isEmpty) return null;
  return buildServerUriFromBase(
    baseUrl,
    pathSegments: pathSegments,
    relativeUrl: relativeUrl,
    queryParameters: queryParameters,
  );
}

String buildServerUrl(
  Ref ref, {
  List<String> pathSegments = const [],
  String? relativeUrl,
  Map<String, String?>? queryParameters,
}) {
  return buildServerUri(
        ref,
        pathSegments: pathSegments,
        relativeUrl: relativeUrl,
        queryParameters: queryParameters,
      )?.toString() ??
      '';
}

class JellyResponse implements Interceptor {
  JellyResponse(this.ref);

  final Ref ref;

  @override
  FutureOr<Response<BodyType>> intercept<BodyType>(Chain<BodyType> chain) async {
    final Response<BodyType> response = await chain.proceed(chain.request);

    if (!response.isSuccessful) {
      log('x- ${response.base.statusCode} - ${response.base.reasonPhrase} - ${response.error} - ${response.base.request?.method} ${response.base.request?.url.toString()}');
    }
    if (response.statusCode == 404) {
      chopperLogger.severe('404 NOT FOUND');
    }

    return response;
  }
}
