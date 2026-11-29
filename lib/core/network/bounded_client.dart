import 'dart:async';

import 'package:http/http.dart' as http;

/// Bounds connection/header and body inactivity without retrying mutations.
class BoundedClient extends http.BaseClient {
  BoundedClient(this.inner, {this.deadline = const Duration(seconds: 15)});
  final http.Client inner;
  final Duration deadline;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await inner.send(request).timeout(deadline);
    return http.StreamedResponse(
      response.stream.timeout(deadline),
      response.statusCode,
      headers: response.headers,
      contentLength: response.contentLength,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
      request: response.request,
    );
  }

  @override
  void close() => inner.close();
}
