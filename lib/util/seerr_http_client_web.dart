import 'package:http/browser_client.dart';
import 'package:http/http.dart' as http;

import 'package:fladder/util/seerr_http_client.dart' show SeerrHttpClient;

http.Client createSeerrHttpClient() {
  return SeerrHttpClient(BrowserClient()..withCredentials = true);
}

http.Client createJellyfinHttpClient() {
  // Jellyfin authenticates with explicit account headers, not cross-site
  // browser cookies. Including cookies also rejects wildcard CORS responses.
  return SeerrHttpClient(BrowserClient()..withCredentials = false);
}
