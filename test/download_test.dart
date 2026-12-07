import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keep/blackflag.dart';

// Exercise each wait independently with Flutter's virtual clock. The installer's
// force-close of the real client owns socket cleanup after either timeout.
class _Client extends Fake implements HttpClient {
  final _Request request;
  _Client(this.request);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async => request;
}

class _Request extends Fake implements HttpClientRequest {
  final Future<HttpClientResponse> response;
  _Request(this.response);

  @override
  set followRedirects(bool _) {}

  @override
  Future<HttpClientResponse> close() => response;
}

class _Redirect extends Fake implements HttpClientResponse {
  @override
  bool get isRedirect => true;
  @override
  HttpHeaders get headers => _Location();
  @override
  Future<T> drain<T>([T? futureValue]) => Completer<T>().future;
}

class _Location extends Fake implements HttpHeaders {
  @override
  String? value(String name) =>
      name == HttpHeaders.locationHeader ? '/asset' : null;
}

void main() {
  for (final phase in ['response headers', 'redirect body']) {
    testWidgets('model download times out waiting for $phase', (tester) async {
      final response = phase == 'response headers'
          ? Completer<HttpClientResponse>().future
          : Future<HttpClientResponse>.value(_Redirect());
      final result = publicDownload(
        _Client(_Request(response)),
        Uri.https('example.org', '/model'),
      );
      final checked = expectLater(result, throwsA(isA<TimeoutException>()));
      await tester.pump();
      await tester.pump(const Duration(minutes: 2));
      await checked;
    });
  }
}
