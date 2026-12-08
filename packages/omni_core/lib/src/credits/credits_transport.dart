// How credits calls reach a hub. HubCreditsClient talks only to the
// [CreditsTransport] interface, so a new route (a remote relay, a test fake,
// a future non-HTTP link) is a new transport, not a change to the client.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../omni_hub_client.dart';
import 'credits_models.dart';

/// One request to a hub's credits API. Implementations never throw: a failure
/// comes back as a [CreditsResult] with a non-ok [CreditsState].
abstract class CreditsTransport {
  const CreditsTransport();

  Future<CreditsResult<Map<String, dynamic>>> request(String method, String path,
      {Map<String, String>? query, Map<String, dynamic>? body});
}

/// The default transport: HTTP to the hub an app already configured as its
/// [OmniHubClient] (host, ipcPort, timeout, bearer token).
class HubHttpCreditsTransport extends CreditsTransport {
  final OmniHubClient hub;

  const HubHttpCreditsTransport(this.hub);

  @override
  Future<CreditsResult<Map<String, dynamic>>> request(String method, String path,
      {Map<String, String>? query, Map<String, dynamic>? body}) async {
    final uri = Uri(scheme: 'http', host: hub.host, port: hub.ipcPort, path: path, queryParameters: query);
    final client = HttpClient()..connectionTimeout = hub.timeout;
    int? code;
    try {
      final req = await (method == 'POST' ? client.postUrl(uri) : client.getUrl(uri)).timeout(hub.timeout);
      final t = hub.token;
      if (t != null && t.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $t');
      }
      if (body != null) {
        req.headers.contentType = ContentType.json;
        // Content-Length, never chunked (see OmniHubClient._post).
        final bytes = utf8.encode(jsonEncode(body));
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close().timeout(hub.timeout);
      code = res.statusCode;
      final text = await res.transform(utf8.decoder).join().timeout(hub.timeout);
      Map<String, dynamic>? json;
      try {
        final d = jsonDecode(text);
        if (d is Map<String, dynamic>) json = d;
      } catch (_) {}
      return CreditsResult.fromHttp(code, json);
    } catch (e) {
      if (code != null) {
        return CreditsResult(CreditsState.error, statusCode: code, message: 'HTTP $code: $e');
      }
      return CreditsResult(CreditsState.unreachable, message: '$e');
    } finally {
      client.close(force: true);
    }
  }
}
