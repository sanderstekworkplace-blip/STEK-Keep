import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:keep/sync.dart';

void main() {
  test('a refusal keeps the reason Firebase gave', () {
    expect(
      refusalReason(
        '{"error":{"code":400,"message":"OPERATION_NOT_ALLOWED","errors":[]}}',
      ),
      'OPERATION_NOT_ALLOWED',
    );
    expect(refusalReason('{"error":"Permission denied"}'), 'Permission denied');
    expect(refusalReason('{"error" : "a\\nb"}'), 'a b');
    expect(refusalReason(''), isNull);
    expect(refusalReason('<html>502</html>'), isNull);
    expect(refusalReason('{"error":{}}'), isNull);
    expect(refusalReason('{"error":"${'x' * 500}"}'), hasLength(200));
    expect(
      SyncRefused('POST', 400, 'OPERATION_NOT_ALLOWED').message,
      'Sync POST failed (HTTP 400: OPERATION_NOT_ALLOWED).',
    );
    // Sign-in falls back to sign-up on this text.
    expect(SyncRefused('POST', 400, null).message, contains('HTTP 400'));
  });

  test('each missed console step is named', () {
    String signIn(String reason) => projectProblem('sign-in', 400, reason);
    expect(
      signIn('API key not valid. Please pass a valid API key.'),
      contains('does not recognize this web API key'),
    );
    expect(signIn('CONFIGURATION_NOT_FOUND'), contains('no Authentication'));
    expect(signIn('OPERATION_NOT_ALLOWED'), contains('Email/Password'));
    expect(signIn('PASSWORD_LOGIN_DISABLED'), contains('Email/Password'));
    expect(signIn('ADMIN_ONLY_OPERATION'), contains('allow sign-up'));
    expect(
      projectProblem('sign-in', 403, 'Something new'),
      contains('Something new, HTTP 403'),
    );

    expect(
      projectProblem('vault', 401, 'Permission denied'),
      contains('rules are not Keep’s'),
    );
    expect(
      projectProblem('vault', 401, 'Invalid token in path'),
      contains('must belong to the same Firebase project'),
    );
    // Firebase answers a login from another project with the same refusal.
    String refused(String database) => projectProblem(
      'vault',
      401,
      'Permission denied',
      signedInto: 'my-keep',
      database: database,
    );
    expect(
      refused('my-keep-default-rtdb'),
      startsWith('This database’s rules'),
    );
    expect(refused('my-keep'), startsWith('This database’s rules'));
    expect(
      refused('other-default-rtdb'),
      allOf(
        contains('belongs to the Firebase project my-keep'),
        contains('the database other-default-rtdb refused'),
        contains('Keep’s rules file'),
      ),
    );
    String claims(Object value) =>
        'h.${base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '')}.s';
    expect(tokenProject(claims({'aud': 'my-keep', 'sub': 'u'})), 'my-keep');
    expect(tokenProject(claims({'aud': 'Not A Project'})), isNull);
    expect(tokenProject(claims(['aud'])), isNull);
    expect(tokenProject('not a token'), isNull);
    expect(
      projectProblem('vault', 404, null),
      allOf(
        contains('no Realtime Database at this URL'),
        contains('Create one'),
      ),
    );
    expect(projectProblem('vault', 423, null), contains('HTTP 423'));
    expect(
      projectProblem('outside', 200, null),
      contains('read outside its own vault'),
    );
  });
}
