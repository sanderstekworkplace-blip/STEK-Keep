import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:keep/vault.dart';
import 'package:keep/sync.dart';

// Device sync between several vaults in one process. The exchange, its
// signatures and its encryption are the application's own. Only the network
// is replaced: every request is answered from the in-memory project below,
// which also shows exactly what a Firebase project would be left holding.
//
// The device keys are native. Run with keep-sodium.dll beside the test
// runner (flutter_tester.exe); without it these tests are skipped.
//
// With KEEP_LEDGER_DATABASE and KEEP_LEDGER_WEB_KEY set, the same tests run
// against that Firebase project over the network, under its real rules, and
// retire each vault they made.

class _Paths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  final String root;
  _Paths(this.root);
  @override
  Future<String?> getApplicationSupportPath() async => '$root/support';
  @override
  Future<String?> getTemporaryPath() async => '$root/temp';
}

class _Store extends FlutterSecureStoragePlatform
    with MockPlatformInterfaceMixin {
  final values = <String, String>{};
  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async => values[key] = value;
  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) async => values[key];
  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) async => values.remove(key);
  @override
  Future<Map<String, String>> readAll({
    required Map<String, String> options,
  }) async => Map.of(values);
  @override
  Future<void> deleteAll({required Map<String, String> options}) async =>
      values.clear();
  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) async => values.containsKey(key);
}

final _liveDatabase = Platform.environment['KEEP_LEDGER_DATABASE'] ?? '',
    _liveKey = Platform.environment['KEEP_LEDGER_WEB_KEY'] ?? '';
final _live = _liveDatabase.isNotEmpty && _liveKey.isNotEmpty;
final _database = _live
    ? _liveDatabase
    : 'https://unit-default-rtdb.firebaseio.com';

/// Sign-in and a Realtime Database tree, with conditional writes. An empty
/// node does not exist, as in Firebase. Security rules are not modelled.
class _Project {
  final accounts = <String, ({String password, String uid})>{};
  final tree = <String, dynamic>{};
  final requests = <String>[];

  /// Runs before a request is answered: what the owner does on a device
  /// while that device's request is on its way.
  Future<void> Function(String request)? during;

  Map<String, dynamic> get vault =>
      ((tree['islands3'] as Map?)?.values.single as Map).cast();
  Set<String> keys(String node) =>
      ((vault[node] as Map?)?.keys ?? const <String>[]).cast<String>().toSet();
  int count(String method, String part) => requests
      .where((r) => r.startsWith('$method ') && r.contains(part))
      .length;

  Future<({int status, String body, String? etag, DateTime date})> answer(
    String method,
    Uri url,
    String? body,
    String? match,
  ) async {
    await null;
    ({int status, String body, String? etag, DateTime date}) reply(
      int status,
      Object? value, [
      String? etag,
    ]) => (
      status: status,
      body: jsonEncode(value),
      etag: etag,
      date: DateTime.now(),
    );
    if (url.host == 'identitytoolkit.googleapis.com') {
      final sent = jsonDecode(body!) as Map;
      final email = sent['email'] as String, password = sent['password'];
      final known = accounts[email];
      if (url.path.endsWith(':signUp')) {
        if (known != null) {
          return reply(400, {
            'error': {'message': 'EMAIL_EXISTS'},
          });
        }
        accounts[email] = (
          password: password,
          uid: 'uid${accounts.length + 1}x${email.substring(0, 6)}',
        );
      } else if (known == null || known.password != password) {
        return reply(400, {
          'error': {'message': 'INVALID_LOGIN_CREDENTIALS'},
        });
      }
      final uid = accounts[email]!.uid;
      return reply(200, {'idToken': 'token-$uid', 'localId': uid});
    }
    expect(url.origin, _database);
    expect(url.path, endsWith('.json'));
    final path = url.path
        .substring(1, url.path.length - 5)
        .split('/')
        .where((s) => s.isNotEmpty)
        .toList();
    requests.add('$method ${path.join('/')}');
    await during?.call(requests.last);
    dynamic read() {
      dynamic node = tree;
      for (final key in path) {
        node = switch (node) {
          Map m => m[key],
          List l when int.tryParse(key) != null && int.parse(key) < l.length =>
            l[int.parse(key)],
          _ => null,
        };
      }
      return node;
    }

    String tag(dynamic node) =>
        node == null ? 'null_etag' : 'e${jsonEncode(node).hashCode}';
    void write(dynamic value) {
      final parents = <Map>[tree];
      for (final key in path.take(path.length - 1)) {
        parents.add(parents.last.putIfAbsent(key, () => <String, dynamic>{}));
      }
      if (value == null) {
        parents.last.remove(path.last);
      } else {
        parents.last[path.last] = value;
      }
      for (var i = parents.length - 1; i > 0; i--) {
        if (parents[i].isEmpty) parents[i - 1].remove(path[i - 1]);
      }
    }

    final now = read();
    switch (method) {
      case 'GET':
        return reply(200, now, tag(now));
      case 'PUT':
        if (match != null && match != tag(now)) return reply(412, now);
        write(jsonDecode(body!));
        return reply(200, read());
      case 'DELETE':
        write(null);
        return reply(200, null);
    }
    return reply(405, {'error': 'unsupported'});
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final native = File(
    '${File(Platform.resolvedExecutable).parent.path}/keep-sodium.dll',
  ).existsSync();
  late Directory root;
  late _Project project;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('keep-ledger-');
    await Directory('${root.path}/support').create(recursive: true);
    await Directory('${root.path}/temp').create(recursive: true);
    PathProviderPlatform.instance = _Paths(root.path);
    FlutterSecureStoragePlatform.instance = _Store();
    project = _Project();
    VaultSync.wire = _live ? null : project.answer;
    if (_live) HttpOverrides.global = null;
    VaultSync.publishAsBefore = false;
  });
  tearDown(() async {
    VaultSync.wire = null;
    VaultSync.publishAsBefore = false;
    await root.delete(recursive: true);
  });

  Future<VaultSync> device(String profile) async {
    final vault = await Vault.open(profile: profile);
    final sync = VaultSync(vault);
    addTearDown(() async {
      await sync.settled;
      // A live run retires the vault it made. The devices close newest
      // first, and the first that is still a member retires it; the rest are
      // refused, which is the expected answer.
      if (_live && await sync.pairingCode() != null) {
        try {
          await sync.retire();
        } on Object {
          // Removed from the vault, or the vault is already retired.
        }
      }
      sync.close();
      await vault.close();
    });
    await sync.configure(_database, _live ? _liveKey : 'web-key');
    return sync;
  }

  Future<void> join(VaultSync member, VaultSync joiner) async {
    final invite = await member.inviteForDisplay();
    expect((await joiner.requestAdmission(invite)).approved, isFalse);
    await member.approvePending((await member.pendingAdmission())!);
    await joiner.pair(invite);
  }

  Future<void> figure(VaultSync d, String id) => d.vault.db.writeTransaction(
    (tx) => Figure(id: id, name: 'Figure $id', soul: 'Soul.').insert(tx),
  );
  Future<String> say(VaultSync d, String figure, String body) async {
    final head =
        (await d.vault.db.get('SELECT head FROM figures WHERE id=?', [
              figure,
            ]))['head']
            as String?;
    return d.vault.append(figure, head, head, 'user', body);
  }

  // The owner's own deletions: take back the newest message, or Erase.
  Future<void> takeBack(VaultSync d, String figure) async {
    final head =
        (await d.vault.db.get('SELECT head FROM figures WHERE id=?', [
              figure,
            ]))['head']
            as String;
    expect(await d.vault.unsay(figure, head), isNotNull);
  }

  Future<List<String>> bodies(VaultSync d) async => [
    for (final row in await d.vault.db.getAll(
      'SELECT body FROM messages ORDER BY body',
    ))
      row['body'] as String,
  ];
  Future<List<String>> figures(VaultSync d) async => [
    for (final row in await d.vault.db.getAll(
      'SELECT id FROM figures ORDER BY id',
    ))
      row['id'] as String,
  ];
  // A record with a fixed name, which can be deleted and made again.
  const palette = 'room.option.palette';
  Future<void> prefer(VaultSync d, String value) => d.vault.db.execute(
    'INSERT INTO preferences VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value',
    [palette, value],
  );
  Future<void> unprefer(VaultSync d) =>
      d.vault.db.execute('DELETE FROM preferences WHERE key=?', [palette]);
  Future<String?> preferred(VaultSync d) async =>
      (await d.vault.db.getOptional(
            'SELECT value FROM preferences WHERE key=?',
            [palette],
          ))?['value']
          as String?;

  Future<int> scalar(VaultSync d, String sql) async =>
      (await d.vault.db.get(sql)).values.single as int;
  Future<int> live(VaultSync d) =>
      scalar(d, 'SELECT count(*) FROM sync_rows WHERE gone=0');
  Future<int> markers(VaultSync d) =>
      scalar(d, 'SELECT count(*) FROM sync_rows WHERE gone=1');

  // The project holds one frame, and one object for each record that exists.
  Future<void> holdsOnlyWhatExists(VaultSync d) async {
    expect(await d.stored('frames'), hasLength(1));
    expect(await d.stored('objects'), hasLength(await live(d)));
    expect(await markers(d), 0);
    expect(await scalar(d, 'SELECT count(*) FROM ledger_witness'), 1);
    expect(
      await scalar(d, 'SELECT count(*) FROM ledger_objects WHERE name IS NULL'),
      0,
    );
  }

  group('device sync', skip: native ? null : 'keep-sodium.dll is absent', () {
    test('a deleted record leaves nothing in the project', () async {
      final a = await device('a');
      await figure(a, 'f1');
      await figure(a, 'f2');
      await say(a, 'f1', 'one');
      await say(a, 'f1', 'two');
      await say(a, 'f2', 'other room');
      await a.pair();
      final b = await device('b');
      await join(a, b);
      await a.sync();
      await b.sync();
      expect(await bodies(b), ['one', 'other room', 'two']);
      final before = (await a.stored('objects'));

      await a.vault.eraseHistory('f1');
      await a.sync();
      await holdsOnlyWhatExists(a);
      expect(await bodies(a), ['other room']);
      // The content of both deleted messages is among what was erased.
      expect(
        before.difference((await a.stored('objects'))).length,
        greaterThan(1),
      );

      await b.sync();
      expect(await bodies(b), ['other room']);
      await holdsOnlyWhatExists(b);

      await a.vault.db.execute("DELETE FROM figures WHERE id='f2'");
      await a.sync();
      await b.sync();
      expect(await figures(b), ['f1']);
      expect(await bodies(b), isEmpty);
      await holdsOnlyWhatExists(a);
      await holdsOnlyWhatExists(b);
    });

    test('a device that was away keeps what it had not sent', () async {
      final a = await device('a');
      await figure(a, 'f1');
      await figure(a, 'f2');
      await say(a, 'f1', 'kept');
      await say(a, 'f2', 'deleted on a');
      await a.pair();
      final b = await device('b');
      await join(a, b);
      await a.sync();
      await b.sync();

      // B is away: it writes in one room, edits and deletes in the other.
      await say(b, 'f1', 'written on b');
      await figure(b, 'f3');
      await say(b, 'f3', 'new room on b');
      await takeBack(a, 'f2');
      await say(a, 'f1', 'written on a');
      await a.sync();

      await b.sync();
      await a.sync();
      await b.sync();
      const all = ['kept', 'new room on b', 'written on a', 'written on b'];
      expect(await bodies(a), all);
      expect(await bodies(b), all);
      expect(await figures(a), ['f1', 'f2', 'f3']);
      expect(await markers(a), 0);
      expect(await markers(b), 0);
      expect((await a.stored('objects')), hasLength(await live(a)));
      expect(await live(a), await live(b));
    });

    test('a record deleted on one device and edited on another stays '
        'deleted', () async {
      final a = await device('a');
      await figure(a, 'f1');
      await figure(a, 'f2');
      await a.pair();
      final b = await device('b');
      await join(a, b);
      await a.sync();
      await b.sync();
      await b.vault.db.execute(
        "UPDATE figures SET name='Renamed' WHERE id='f2'",
      );
      await say(b, 'f2', 'said to a deleted Figure');
      await a.vault.db.execute("DELETE FROM figures WHERE id='f2'");
      await a.sync();
      await b.sync();
      await a.sync();
      expect(await figures(a), ['f1']);
      expect(await figures(b), ['f1']);
      expect(await bodies(b), isEmpty);
      await b.sync();
      await holdsOnlyWhatExists(a);
      await holdsOnlyWhatExists(b);
    });

    test('a new device downloads what exists, not a history', () async {
      final a = await device('a');
      await figure(a, 'f1');
      await a.pair();
      for (var i = 0; i < 80; i++) {
        await say(a, 'f1', 'line ${i.toString().padLeft(2, '0')}');
        await a.sync();
        expect((await a.stored('frames')).length, lessThanOrEqualTo(33));
      }
      final b = await device('b');
      project.requests.clear();
      await join(a, b);
      if (!_live) {
        expect(project.count('GET', '/frames/'), lessThanOrEqualTo(33));
      }
      expect(await bodies(b), await bodies(a));
      expect(await bodies(b), hasLength(80));
      // Unchanged records are not sealed and uploaded again for a list.
      expect((await a.stored('objects')), hasLength(await live(a)));
    });

    test('a vault paired before this version is cleared by the first sync '
        'after the update', () async {
      VaultSync.publishAsBefore = true;
      final a = await device('a');
      await figure(a, 'f1');
      await figure(a, 'f2');
      await a.pair();
      final b = await device('b');
      await join(a, b);
      for (var i = 0; i < 40; i++) {
        await say(a, 'f1', 'line ${i.toString().padLeft(2, '0')}');
        await a.sync();
      }
      for (var i = 0; i < 30; i++) {
        await takeBack(a, 'f1');
        await a.sync();
      }
      await b.vault.db.execute("DELETE FROM figures WHERE id='f2'");
      await b.sync();
      await a.sync();
      // What RC 1.0.16 left behind: every frame, and a marker per deletion.
      expect((await a.stored('frames')).length, greaterThan(70));
      expect(await markers(a), greaterThan(30));
      expect(
        (await a.stored('objects')).length,
        greaterThan(await live(a) + 30),
      );
      for (final d in [a, b]) {
        await d.vault.db.execute('UPDATE ledger_objects SET gen=NULL');
      }

      VaultSync.publishAsBefore = false;
      await a.sync();
      await holdsOnlyWhatExists(a);
      expect(await bodies(a), hasLength(10));
      await b.sync();
      await holdsOnlyWhatExists(b);
      expect(await bodies(b), await bodies(a));
      expect(await figures(b), ['f1']);

      final c = await device('c');
      await join(a, c);
      expect(await bodies(c), await bodies(a));
      expect(await markers(c), 0);
    });

    test('an invitation from before a deletion asks for a fresh one', () async {
      final a = await device('a');
      await figure(a, 'f1');
      await say(a, 'f1', 'one');
      await a.pair();
      await a.sync();
      final b = await device('b');
      final invite = await a.inviteForDisplay();
      await b.requestAdmission(invite);
      await a.approvePending((await a.pendingAdmission())!);
      await takeBack(a, 'f1');
      await a.sync();
      await expectLater(
        b.pair(invite),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Show a fresh pairing QR'),
          ),
        ),
      );
      expect(await b.pairingCode(), isNull);
      await b.pair(await a.inviteForDisplay());
      expect(await figures(b), ['f1']);
      expect(await bodies(b), isEmpty);
    });

    test('removing a device and later deletions leave the others in '
        'step', () async {
      final a = await device('a');
      await figure(a, 'f1');
      await a.pair();
      final b = await device('b'), c = await device('c');
      await join(a, b);
      await join(a, c);
      await say(a, 'f1', 'one');
      await a.sync();
      await c.sync();
      await a.changeMember(remove: c.deviceId);
      await say(b, 'f1', 'after the removal');
      await b.sync();
      await a.sync();
      await a.vault.eraseHistory('f1');
      await a.sync();
      await b.sync();
      expect(await bodies(a), isEmpty);
      expect(await bodies(b), isEmpty);
      await holdsOnlyWhatExists(a);
      await say(b, 'f1', 'later');
      await b.sync();
      await a.sync();
      expect(await bodies(a), ['later']);
      final d = await device('d');
      await join(b, d);
      expect(await bodies(d), ['later']);
    });

    test('a record deleted and made again reaches a device that was away for '
        'both', () async {
      final a = await device('a');
      await figure(a, 'f1');
      for (final value in ['one', 'two', 'three']) {
        await prefer(a, value);
      }
      await a.pair();
      await a.sync();
      final b = await device('b');
      await join(a, b);
      await b.sync();
      expect(await preferred(b), 'three');
      await unprefer(a);
      await a.sync();
      await holdsOnlyWhatExists(a);
      await prefer(a, 'again');
      await a.sync();
      await b.sync();
      expect(await preferred(b), 'again');
      await prefer(b, 'from b');
      await b.sync();
      await a.sync();
      expect(await preferred(a), 'from b');
      expect(await markers(a) + await markers(b), 0);
    });

    test('a record deleted on two devices and made again on one exists on '
        'both', () async {
      final a = await device('a');
      await figure(a, 'f1');
      await prefer(a, 'one');
      await a.pair();
      await a.sync();
      final b = await device('b');
      await join(a, b);
      await b.sync();
      await unprefer(b);
      await unprefer(a);
      await a.sync();
      await prefer(a, 'again');
      await a.sync();
      await b.sync();
      await a.sync();
      expect(await preferred(a), 'again');
      expect(await preferred(b), 'again');
      expect(await markers(a) + await markers(b), 0);
    });

    test(
      'a record made again while its deletion is on its way is kept',
      skip: _live ? 'needs a request held in flight' : null,
      () async {
        final a = await device('a');
        await figure(a, 'f1');
        await prefer(a, 'one');
        await a.pair();
        await a.sync();
        final b = await device('b');
        await join(a, b);
        await b.sync();
        await unprefer(a);
        var done = false;
        project.during = (request) async {
          if (!done &&
              request.startsWith('PUT ') &&
              request.endsWith('/control/head')) {
            done = true;
            await prefer(a, 'again');
          }
        };
        await a.sync();
        expect(done, isTrue);
        expect(await preferred(a), 'again');
        await a.sync();
        await b.sync();
        expect(await preferred(b), 'again');
        expect(await markers(a) + await markers(b), 0);
      },
    );

    test(
      'a replacement that did not go through leaves this device taking a '
      'deletion made elsewhere',
      skip: _live ? 'needs a request that fails' : null,
      () async {
        final a = await device('a');
        await figure(a, 'f1');
        await say(a, 'f1', 'one');
        await say(a, 'f1', 'two');
        await a.pair();
        await a.sync();
        final b = await device('b');
        await join(a, b);
        await b.sync();
        await takeBack(b, 'f1');
        await b.sync();
        project.during = (request) async {
          if (request.startsWith('PUT ') && request.endsWith('/control/head')) {
            throw const SocketException('The connection dropped.');
          }
        };
        await expectLater(a.cleanup(), throwsA(anything));
        project.during = null;
        expect(await bodies(a), ['one', 'two']);
        await a.sync();
        expect(await bodies(a), ['one']);
        await b.sync();
        expect(await bodies(b), ['one']);
        await holdsOnlyWhatExists(a);
      },
    );

    test('Replace synced vault makes this device the vault and leaves one '
        'frame', () async {
      final a = await device('a');
      await figure(a, 'f1');
      await say(a, 'f1', 'one');
      await a.pair();
      final b = await device('b');
      await join(a, b);
      await say(b, 'f1', 'not yet seen by a');
      await b.sync();
      await a.cleanup();
      await holdsOnlyWhatExists(a);
      await b.sync();
      expect(await bodies(b), ['one']);
      await holdsOnlyWhatExists(b);
    });

    test('the recovery code opens a vault whose history was erased', () async {
      final a = await device('a');
      await figure(a, 'f1');
      await say(a, 'f1', 'one');
      await say(a, 'f1', 'two');
      await a.pair();
      final code = (await a.recoveryToShow())!;
      await a.sync();
      await takeBack(a, 'f1');
      await a.sync();
      await holdsOnlyWhatExists(a);
      final b = await device('b');
      await b.recoverProtected(code);
      await b.sync();
      expect(await bodies(b), ['one']);
    });
  });
}
