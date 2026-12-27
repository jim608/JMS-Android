import 'package:chopper/chopper.dart';

/// Keep the status useful without attaching a URL, headers, server text
/// or a live authenticated request to the logger.
enum HttpStatusLog implements Interceptor {
  jellyfin('Jellyfin'),
  seerr('Seerr');

  const HttpStatusLog(this.service);
  final String service;

  @override
  Future<Response<T>> intercept<T>(Chain<T> chain) async {
    final response = await chain.proceed(chain.request);
    final status = '$service ${chain.request.method} ${response.statusCode}';
    if (response.isSuccessful) {
      chopperLogger.info(status);
    } else {
      chopperLogger.warning(status);
    }
    return response;
  }
}
