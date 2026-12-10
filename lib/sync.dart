import 'blackflag.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, visibleForTesting;
import 'package:sqlite_async/sqlite_async.dart';
import 'vault.dart';
import 'barghest.dart';

import 'ledger_crypto.dart';

part 'ledger_sync.dart';
part 'live_sync.dart';

// Columns allowed across the network. The Figure's active branch has a small,
// separate row so sending a message never republishes its entire Soul.
final _columns = {
  ...portableRecords,
  'heads': ['id', 'head'],
  'eras': ['id', 'generation'],
};

// Only explicit product choices leave this installation. The same table also
// holds device layout, speech routing, age consent and migration metadata.
const _portableOptions = [
  'room.option.palette',
  'room.option.fitPortrait',
  'room.option.afterDarkPrompt',
  'room.option.replyLanguage',
  'room.option.wandering',
  'room.option.quietStart',
  'room.option.quietEnd',
];
const _portablePrefixes = ['recommend.Actor.', 'recommend.Director.'];

String _portablePreference(String key) =>
    '($key IN (${_portableOptions.map((k) => "'$k'").join(',')}) '
    '${_portablePrefixes.map((p) => "OR $key GLOB '$p*'").join(' ')})';

String _recordKey(String kind) => kind == 'preferences' ? 'key' : 'id';
// A custom endpoint and its credential stay on the device that entered them.
bool _isCustom(String kind, Map row) =>
    (kind == 'routes' || kind == 'directors') &&
    row['endpoint'] != null &&
    !isProviderRef(row['endpoint']);

typedef _Row = Map<String, dynamic>;
typedef _Reply = ({dynamic body, String? tag, int status});
const _stagingKey = String.fromEnvironment('KEEP_STAGING_WEB_KEY');
const _auth = 'https://identitytoolkit.googleapis.com/v1';
const _stagingDatabase =
    'https://sanderstek-keep-rebuild-dev-default-rtdb.firebaseio.com';

enum SyncState { synced, pending, requiresAttention }

class SyncFailure implements Exception {
  final String detail;
  final DateTime observedAt = DateTime.now();

  SyncFailure(this.detail);

  @override
  String toString() => detail;
}

typedef SyncStatus = ({SyncState state, SyncFailure? lastFailure});

// A request Firebase answered and refused. It carries Firebase's own reason,
// which is the only thing that tells a disabled sign-in method from a wrong
// API key or from database rules that are not Keep's.
class SyncRefused extends StateError {
  final int status;
  final String? reason;
  SyncRefused(String method, this.status, this.reason)
    : super(
        'Sync $method failed (HTTP $status${reason == null ? '' : ': $reason'}).',
      );
}

// Firebase Authentication answers {"error":{"message":…}} and the Realtime
// Database answers {"error":"…"}. Neither repeats the key or token it was sent.
@visibleForTesting
String? refusalReason(String body) {
  Object? error;
  try {
    error = (jsonDecode(body) as Map)['error'];
  } catch (_) {
    return null;
  }
  final text = switch (error) {
    String s => s,
    {'message': String s} => s,
    _ => null,
  };
  if (text == null || text.trim().isEmpty) return null;
  final line = text.replaceAll(RegExp(r'[\x00-\x1f\x7f]+'), ' ').trim();
  return line.length > 200 ? line.substring(0, 200) : line;
}

/// What a refused step of [VaultSync.checkProject] means, as the change to
/// make in the Firebase console. [step] is `sign-in`, `vault` (the read Keep's
/// rules allow) or `outside` (the read they refuse, which [status] 200 shows
/// was allowed).
@visibleForTesting
String projectProblem(
  String step,
  int status,
  String? reason, {
  String? signedInto,
  String? database,
}) {
  final said = reason == null ? 'HTTP $status' : '$reason, HTTP $status';
  if (step == 'sign-in') {
    final r = reason ?? '';
    if (r.contains('API key not valid') || r.contains('API_KEY_INVALID')) {
      return 'Firebase does not recognize this web API key. Copy it again from the project’s settings.';
    }
    if (r.contains('CONFIGURATION_NOT_FOUND')) {
      return 'This Firebase project has no Authentication yet. Open Authentication, choose Get started and enable Email/Password.';
    }
    if (r.contains('OPERATION_NOT_ALLOWED') ||
        r.contains('PASSWORD_LOGIN_DISABLED')) {
      return 'Email/Password sign-in is off in this Firebase project. Enable it under Authentication → Sign-in method.';
    }
    if (r.contains('ADMIN_ONLY_OPERATION')) {
      return 'This Firebase project does not let a device create its own login. Under Authentication → Settings → User actions, allow sign-up.';
    }
    return 'Firebase refused this device’s sign-in ($said). Check the web API key and that Email/Password sign-in is enabled.';
  }
  if (step == 'outside') {
    return 'This database’s rules let a signed-in device read outside its own vault. In the database’s Rules tab, replace everything with Keep’s rules file and choose Publish.';
  }
  if (status == 404) {
    return 'Firebase has no Realtime Database at this URL. Create one under Build → Realtime Database, or copy the URL again from its Data tab.';
  }
  if (status == 401 || status == 403) {
    if (reason != 'Permission denied') {
      return 'The database refused this project’s sign-in ($said). The web API key and the database must belong to the same Firebase project.';
    }
    // A database answers a login from another project exactly as it answers
    // rules that are not Keep's. Its name tells the two apart only when it is
    // the project's own default name.
    const rules =
        'In the database’s Rules tab, replace everything with Keep’s rules file and choose Publish.';
    if (signedInto == null ||
        database == null ||
        database == signedInto ||
        database.startsWith('$signedInto-')) {
      return 'This database’s rules are not Keep’s. $rules';
    }
    return 'The web API key belongs to the Firebase project $signedInto, and the database $database refused its sign-in. If the database is in another project, copy the web API key from that project’s settings. If it is in $signedInto, its rules are not Keep’s. $rules';
  }
  return 'The database refused Keep’s check ($said).';
}

/// The Firebase project that issued a sign-in token: its `aud` claim.
@visibleForTesting
String? tokenProject(String token) {
  try {
    final parts = token.split('.');
    final claims = jsonDecode(
      utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
    );
    final aud = (claims as Map)['aud'];
    return aud is String && RegExp(r'^[a-z0-9-]{1,64}$').hasMatch(aud)
        ? aud
        : null;
  } catch (_) {
    return null;
  }
}

// One coordinator per open vault. Sync serializes membership changes, pulls,
// publications and writing leases; the room and Device sync page share it.
// A second independent coordinator could start a conflicting operation against
// the same local profile. The database owns durable pairing and content; this
// object's transport cache and status are not the source of persisted truth.
class VaultSync {
  final Vault vault;
  final _status = ValueNotifier<SyncStatus?>(null);
  ValueListenable<SyncStatus?> get status => _status;
  String? _code, _token, _uid;
  HttpClient? _client;
  void close() {
    automatic.close();
    _client?.close(force: true);
    _client = null;
    _changes.dispose();
    _status.dispose();
  }

  String _database = _stagingKey.isEmpty ? '' : _stagingDatabase,
      _webKey = _stagingKey;
  bool _loadedProject = false;
  Future<String> project() async {
    if (!_loadedProject) {
      final saved = await _secret('.project');
      if (saved != null) {
        final p = jsonDecode(saved);
        _database = p['url'];
        _webKey = p['key'];
      }
      _loadedProject = true;
    }
    return _database;
  }

  Future<void> configure(String address, String webKey) =>
      _exclusive(() => _configure(address, webKey));

  Future<void> _configure(String address, String webKey) async {
    if (await pairingCode() != null) {
      throw StateError('Change the project in an unpaired vault.');
    }
    final uri = Uri.parse(address.trim()), key = webKey.trim();
    if (uri.scheme != 'https' ||
        uri.hasPort ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        !(uri.host.endsWith('.firebaseio.com') ||
            uri.host.endsWith('.firebasedatabase.app')) ||
        key.isEmpty) {
      throw const FormatException(
        'Enter a Firebase Realtime Database HTTPS URL and its web API key.',
      );
    }
    await _keep('.project', jsonEncode({'url': uri.origin, 'key': key}));
    _database = uri.origin;
    _webKey = key;
    _loadedProject = true;
    _token = _uid = null;
    _device = null;
    _serverOffset = null;
    _timeUncertain = true;
  }

  /// Tries the saved project the way pairing will use it, before a vault
  /// depends on it. This device signs in with the login pairing would create
  /// anyway, then makes one read Keep's rules allow and one they refuse. It
  /// writes nothing to the database. The first step that fails throws what to
  /// change in the Firebase console.
  Future<void> checkProject() => _exclusive(() async {
    if (await pairingCode() != null) {
      throw StateError('This vault is already paired through its project.');
    }
    Future<_Reply?> step(String name, Future<_Reply> Function() call) async {
      try {
        return await call();
      } on SyncRefused catch (e) {
        if (name == 'outside') return null;
        throw StateError(
          projectProblem(
            name,
            e.status,
            e.reason,
            signedInto: _token == null ? null : tokenProject(_token!),
            database: Uri.parse(_database).host.split('.').first,
          ),
        );
      } on SocketException {
        throw StateError(
          name == 'sign-in'
              ? 'Could not reach Firebase to sign in. Check this device’s connection.'
              : 'Could not reach ${Uri.parse(_database).host}. Check the Realtime Database URL and this device’s connection.',
        );
      }
    }

    SyncDevice? device;
    await step('sign-in', () async {
      device = await _identity();
      return (body: null, tag: null, status: 200);
    });
    Uri at(String path, [Map<String, String> more = const {}]) => Uri.parse(
      '$_database/$path.json',
    ).replace(queryParameters: {'auth': _token!, ...more});
    // Keep's rules let a device look for its own vault before creating it.
    await step(
      'vault',
      () => _request('GET', at('islands3/${device!.uid}/control')),
    );
    // They refuse every read outside a vault. Rules left open answer it.
    final open = await step(
      'outside',
      () => _request('GET', at('', {'shallow': 'true'})),
    );
    if (open != null) throw StateError(projectProblem('outside', 200, null));
  });

  int _expiresAtTick = 0;
  Future<void> _tail = Future<void>.value();
  Future<void> get settled => _tail;

  // UI commands, resume sync and reflection share a single local identity,
  // witness and outbox. Serialize their complete operations, including an
  // admission mailbox or recovery token temporarily used before pairing.
  // A failed operation reaches its own caller without poisoning the next one.
  Future<T> _exclusive<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  final _changes = ValueNotifier<int>(0);
  int get remoteChanges => _changes.value;
  ValueListenable<int> get changes => _changes;
  late final automatic = _AutomaticSync(this);
  bool _tracked = false;
  String get _slot => _slotFor(vault.profile);
  static String _slotFor(String profile) => 'keep.vaults.sync.$profile';

  // Secure storage entries that belong to the current pairing. The saved
  // project survives leaving a vault.
  static const _pairingSecrets = [
    '.invite',
    '.recovery-stage',
    '.recovery-display',
    '.retiring',
  ];
  Future<String?> _secret(String suffix) => secure.read(key: '$_slot$suffix');
  Future<void> _drop(String suffix) => secure.delete(key: '$_slot$suffix');
  Future<String> _keep(String suffix, String value) async {
    await secure.write(key: '$_slot$suffix', value: value);
    return value;
  }

  static Future<void> removeLocalRestoreCredentials(String profile) async {
    for (final suffix in [..._pairingSecrets, '.project']) {
      await secure.delete(key: '${_slotFor(profile)}$suffix');
    }
  }

  VaultSync(this.vault);
  Future<String?> pairingCode() async => (await vault.db.getOptional(
    'SELECT epoch FROM sync_meta WHERE paired=1',
  ))?['epoch'];

  SyncDevice? _device;
  LedgerKeys? _keys;
  final _clock = Stopwatch()..start();
  int? _serverOffset;
  bool _timeUncertain = true;

  /// This installation's member ID once it has signed in to the project.
  String? get deviceId => _uid;
  Iterable<String> get otherMembers =>
      (_keys?.roster.members.keys ?? const <String>[]).where(
        (uid) => uid != _uid,
      );

  Future<SyncDevice> _identity() async {
    // A profile can inspect invitations from different projects before it
    // joins. Do not expose the same signing key or Firebase login to both.
    if (_device != null &&
        _token != null &&
        _clock.elapsedMilliseconds < _expiresAtTick) {
      return _device!;
    }
    final url = await project();
    if (_webKey.isEmpty) {
      throw StateError(
        'Enter the Firebase project’s database URL and web API key.',
      );
    }
    final seed = wire64(
      deriveKey(
        (await vault.db.get('SELECT seed FROM sync_meta'))['seed'],
        'project/$url',
      ),
    );
    final result = await _account(seed, register: true);
    _token = result['idToken'];
    _uid = result['localId'];
    _expiresAtTick =
        _clock.elapsedMilliseconds + const Duration(minutes: 50).inMilliseconds;
    return _device ??= await SyncDevice.open(_uid!, seed);
  }

  Future<String> pair([String? invitation]) => _exclusive(() async {
    if (await pairingCode() != null) {
      throw StateError('This vault is already paired.');
    }
    return _pairLedger(invitation);
  });

  Future<Map> _account(String identity, {required bool register}) async {
    final body = {
      'email':
          '${base64Url.encode(deriveKey(identity, 'account')).substring(0, 32)}@keep.invalid',
      'password': base64Url.encode(deriveKey(identity, 'login')),
      'returnSecureToken': true,
    };
    Future<Map> auth(String action) async => (await _request(
      'POST',
      Uri.parse('$_auth/accounts:$action?key=$_webKey'),
      body: body,
    )).body;
    try {
      return await auth('signInWithPassword');
    } on StateError catch (e) {
      if (!register || !e.message.contains('HTTP 400')) rethrow;
      return auth('signUp');
    }
  }

  /// Tests answer every request from an in-memory project. The exchange,
  /// its signatures and its encryption run unchanged above this point.
  @visibleForTesting
  static Future<({int status, String body, String? etag, DateTime date})>
  Function(String method, Uri url, String? body, String? match)?
  wire;

  /// Tests publish a deletion the way RC 1.0.16 and earlier did, as a marker
  /// with no whole list, to build the history that an upgraded vault holds.
  @visibleForTesting
  static bool publishAsBefore = false;

  /// The names the project holds under `frames` or `objects` for this vault.
  @visibleForTesting
  Future<Set<String>> stored(String collection) => _exclusive(() async {
    await _identity();
    final held = (await _get(collection)).body as Map? ?? const {};
    return held.keys.cast<String>().toSet();
  });

  // A recovery reads and writes with the recovery account's own token.
  Uri _url(String path, [String? auth]) => Uri.parse(
    '$_database/islands3/${_code!.split('.')[1]}${path.isEmpty ? '' : '/$path'}.json',
  ).replace(queryParameters: {'auth': auth ?? _token!});
  Future<_Reply> _request(
    String method,
    Uri url, {
    Object? body,
    String? match,
    bool tag = false,
  }) async {
    if (_interrupted) throw TimeoutException('Sync paused by Android.');
    final answer = wire;
    if (answer != null) {
      final res = await answer(
        method,
        url,
        body == null ? null : jsonEncode(body),
        match,
      );
      if (url.origin == _database && res.status == 200) _observeTime(res.date);
      if (res.status != 412 && (res.status < 200 || res.status >= 300)) {
        throw SyncRefused(method, res.status, refusalReason(res.body));
      }
      return (
        body: res.body.isEmpty ? null : jsonDecode(res.body),
        tag: res.etag,
        status: res.status,
      );
    }
    final client = _client ??= (privateClient()
      ..connectionTimeout = const Duration(seconds: 8));
    try {
      Future<_Reply> call() async {
        final req = await privateRequest(
          client,
          method,
          url,
          json: body != null,
          etag: tag,
          match: match,
        );
        if (body != null) req.add(utf8.encode(jsonEncode(body)));
        final res = await req.close();
        final date = res.headers.date;
        if (date != null && url.origin == _database && res.statusCode == 200) {
          _observeTime(date);
        }
        final bytes = BytesBuilder(copy: false);
        await for (final part in res) {
          if (bytes.length + part.length > 96 * 1024 * 1024) {
            throw const FormatException(
              'Sync response exceeds the supported size.',
            );
          }
          bytes.add(part);
        }
        final raw = utf8.decode(bytes.takeBytes());
        if (res.statusCode != 412 &&
            (res.statusCode < 200 || res.statusCode >= 300)) {
          throw SyncRefused(method, res.statusCode, refusalReason(raw));
        }
        if (tag && res.statusCode == 200 && res.headers.value('etag') == null) {
          throw StateError(
            'The sync server did not provide a conditional write token.',
          );
        }
        return (
          body: raw.isEmpty ? null : jsonDecode(raw),
          tag: res.headers.value('etag'),
          status: res.statusCode,
        );
      }

      return await call().timeout(const Duration(minutes: 2));
    } on HttpException catch (e) {
      throw HttpException(
        'Sync transport failed for ${url.host}: ${e.message.split('?').first}',
      );
    } on TimeoutException {
      client.close(force: true);
      if (identical(_client, client)) _client = null;
      rethrow;
    }
  }

  Future<_Reply> _get(String path, {bool etag = false, String? auth}) =>
      _request('GET', _url(path, auth), tag: etag);

  // Capture changes at the storage boundary so editor saves, cascades, restore
  // operations and ordinary turns share one replication mechanism. Tracking
  // the UI's Save actions instead would omit dependent deletes and every
  // writer outside that UI. The record column list determines the update
  // trigger's scope: the active head & Figure identity remain separate edits.
  // See a9723c5 and a1e8402 for the move to deletion settlement and the unified
  // ledger; paired schemas and triggers need inspection when fields change.
  @visibleForTesting
  static Future<void> trackContent(SqliteWriteContext tx) => _trackContent(tx);

  static Future<void> _trackContent(SqliteWriteContext tx) async {
    for (final MapEntry(key: kind, value: cols) in _columns.entries) {
      final table = kind == 'heads' ? 'figures' : kind, key = _recordKey(kind);
      // Child rows carry their Figure in a foreign key. Singleton records
      // carry their owner in the primary key. The receiver checks this same
      // rule against the payload in _accept.
      final owner = cols.contains('figure') ? 'figure' : key;
      String portable(String column) =>
          kind == 'preferences' ? _portablePreference(column) : '1';
      final updated = cols.where((c) => c != key).join(',');
      for (final event in ['INSERT', 'UPDATE OF $updated', 'DELETE']) {
        final deleted = event == 'DELETE', ref = deleted ? 'OLD' : 'NEW';
        // Applied peer rows are not local edits. Deletions are always
        // stamped: a pull's cascades and settled references remove rows the
        // peer never saw, and _accept then overwrites the applied row's stamp.
        final gate = deleted ? '1' : '(SELECT pulling FROM sync_meta)=0';
        await tx.execute(
          """CREATE TRIGGER sync_${kind}_${event.split(' ').first} AFTER $event ON $table
            WHEN $gate AND ${portable('$ref.$key')} BEGIN
            INSERT INTO sync_rows VALUES('$kind',$ref.$key,$ref.$owner,1,(SELECT device FROM sync_meta),${deleted ? 1 : 0},1)
            ON CONFLICT(kind,id) DO UPDATE SET v=v+1,writer=excluded.writer,gone=excluded.gone,dirty=1; END""",
        );
      }
      await tx.execute(
        "INSERT OR IGNORE INTO sync_rows SELECT ?,$key,$owner,1,(SELECT device FROM sync_meta),0,1 FROM $table WHERE ${portable(key)}",
        [kind],
      );
    }
  }

  // The hosted slot serializes writers, including manual writers on different
  // devices. Only the vault transaction owns completion. An expired lease lets
  // another device retry after a process dies between inference and commit.
  Future<String?> writingLease(String id, {String? release}) =>
      _exclusive(() async {
        if (await pairingCode() == null) return 'local';
        await _converge();
        return _reportFailure(() => _ledgerLease(id, release));
      });

  bool _interrupted = false, _syncing = false;

  // The OS may withdraw a background job's network window. Stop its
  // HTTP operation without advancing a witness or discarding pending edits.
  void interruptSync() {
    if (!_syncing) return;
    _interrupted = true;
    _client?.close(force: true);
    _client = null;
  }

  Future<void> sync() => _exclusive(() async {
    _syncing = true;
    _interrupted = false;
    try {
      await _converge();
    } finally {
      _syncing = _interrupted = false;
    }
  });
  Future<T> _reportFailure<T>(Future<T> Function() action) async {
    try {
      return await action();
    } catch (e, stack) {
      // Dart reports a connect deadline as a SocketException. TLS, server
      // rejection and Barghest verification failures need separate attention.
      final state =
          _interrupted || e is SocketException || e is TimeoutException
          ? SyncState.pending
          : SyncState.requiresAttention;
      var detail = e.toString();
      for (final secret in [_token, _webKey]) {
        if (secret != null && secret.isNotEmpty) {
          detail = detail.replaceAll(secret, '[credential redacted]');
        }
      }
      final failure = SyncFailure(detail);
      _status.value = (state: state, lastFailure: failure);
      Error.throwWithStackTrace(failure, stack);
    }
  }

  Future<void> _converge() => _reportFailure(() async {
    // A scanned invitation uses this client for its admission mailbox before
    // the owner consents to merge. Background sync only follows a saved pair.
    final saved = await pairingCode();
    if (saved == null) {
      _status.value = null;
      return;
    }
    _code = saved;
    await _exchangeLedger();
    _status.value = (
      state: SyncState.synced,
      lastFailure: _status.value?.lastFailure,
    );
  });

  int _order(String key) {
    if (key.startsWith('figures_')) return 0;
    if (key.startsWith('portraitCrops_') || key.startsWith('heads_')) return 2;
    return 1;
  }

  // A deletion always outranks content. Concurrent edits use (revision, device) as the tie-break.
  int _compare(_Row a, _Row b) {
    if (a['gone'] != b['gone']) return a['gone'] == true ? 1 : -1;
    final rev = (a['v'] as int).compareTo(b['v'] as int);
    return rev != 0
        ? rev
        : (a['writer'] as String).compareTo(b['writer'] as String);
  }

  _Row _stamp(Map row) => {
    'v': row['v'],
    'writer': row['writer'],
    'gone': row['gone'] == 1,
    'figure': row['figure'],
  };
  // Apply verified record state, using the same conflict rule regardless of
  // arrival order. A deletion waiting here is not a reversible visibility
  // toggle; an edit from elsewhere cannot restore the record. Draft
  // route settings and private credentials are not equivalent to portable
  // route changes. Preserve the distinction so receiving a redacted route
  // cannot overwrite the recipient's own local endpoint configuration.
  Future<bool> _accept(SqliteWriteContext tx, String key, _Row r) async {
    final cut = key.indexOf('_');
    if (cut < 1) throw const FormatException('Invalid sync record.');
    final kind = key.substring(0, cut), id = key.substring(cut + 1);
    final cols =
        _columns[kind] ?? (throw const FormatException('Unknown sync record.'));
    final primary = _recordKey(kind);
    if (kind == 'preferences' &&
        (r['figure'] != id ||
            !_portableOptions.contains(id) &&
                !_portablePrefixes.any(id.startsWith))) {
      throw const FormatException('Device-local preference in sync record.');
    }
    final old = await tx.getOptional(
      'SELECT * FROM sync_rows WHERE kind=? AND id=?',
      [kind, id],
    );
    final owner = r['figure'] as String;
    if (old != null) {
      if (old['figure'] != owner) {
        throw const FormatException('Sync record changed its owning Figure.');
      }
      final order = _compare(r, _stamp(old));
      if (order <= 0) {
        // A signed frame carrying our current revision acknowledges the edit
        // even if the app quit before its publisher saw the HTTP success.
        if (order == 0 && old['dirty'] == 1) {
          await tx.execute(
            'UPDATE sync_rows SET dirty=0 WHERE kind=? AND id=?',
            [kind, id],
          );
        }
        return false;
      }
    }
    final row = r['gone'] == true
        ? null
        : Map<String, dynamic>.from(r['fields'] as Map);
    if (row != null && (row[primary] != id || (row['figure'] ?? id) != owner)) {
      throw const FormatException('Sync record identity mismatch.');
    }
    if (row != null && row.containsKey('body64')) {
      row['body'] = base64Decode(row.remove('body64'));
    }
    // A record of a deleted Figure is dead on arrival. References stranded
    // by other peer deletions are settled once per pull (_settleReferences).
    final orphan =
        kind != 'figures' &&
        kind != 'preferences' &&
        (await tx.getOptional(
              "SELECT gone FROM sync_rows WHERE kind='figures' AND id=?",
              [owner],
            ))?['gone'] ==
            1;
    if (row == null || orphan) {
      if (kind != 'heads') {
        await tx.execute('DELETE FROM $kind WHERE $primary=?', [id]);
      }
    } else if (kind == 'heads') {
      await tx.execute('UPDATE figures SET head=? WHERE id=?', [
        row['head'],
        id,
      ]);
    } else {
      if (_isCustom(kind, row)) {
        final local = await tx.getOptional(
          "SELECT * FROM $kind WHERE id=? AND endpoint!=''",
          [id],
        );
        row.addAll(
          local != null && !isProviderRef(local['endpoint'])
              ? ModelSettings.from(local).fields
              : privateModel,
        );
      }
      final writable = [
        for (final c in cols)
          if (row.containsKey(c) && !(kind == 'recollections' && c == 'id')) c,
      ];
      final update = writable
          .where((c) => c != primary)
          .map((c) => '$c=excluded.$c')
          .join(',');
      await tx.execute(
        'INSERT INTO $kind(${writable.join(',')}) VALUES(${List.filled(writable.length, '?').join(',')}) ON CONFLICT($primary) DO UPDATE SET $update',
        [for (final c in writable) row[c]],
      );
    }
    // An orphaned record is stored as deleted here. The next whole list this
    // device publishes leaves it out.
    await tx.execute('INSERT OR REPLACE INTO sync_rows VALUES(?,?,?,?,?,?,?)', [
      kind,
      id,
      owner,
      r['v'],
      r['writer'],
      row == null || orphan ? 1 : 0,
      row != null && orphan ? 1 : 0,
    ]);
    return true;
  }

  // A peer's deletion can strand local references the peer never saw: an
  // offline reply under an erased or withdrawn message, a crop of a deleted
  // photo, an attachment of a deleted turn, a What If room whose parent was
  // deleted or has not been sent. Settle them with each foreign key's own
  // action: the room detaches (SET NULL); any other record is deleted and its
  // DELETE trigger marks it for the next whole list. A deleted reply strands
  // its own replies, so repeat until nothing is stranded. Without this the
  // deferred constraint fails the pull's commit on every later attempt.
  static Future<void> _settleReferences(
    SqliteWriteContext tx, {
    required bool checkpoint,
  }) async {
    for (;;) {
      final stranded = await tx.getAll(
        '''SELECT s."table",s.rowid,s.parent,f."from" AS link
        FROM pragma_foreign_key_check s JOIN pragma_foreign_key_list(s."table") f
        ON f.id=s.fkid AND (f."to" IS NULL OR f."to"='id')''',
      );
      if (stranded.isEmpty) return;
      for (final s in stranded) {
        final table = s['table'], parent = s['parent'], link = s['link'];
        if (table != 'figures' && !checkpoint) {
          // An omitted parent is not proof of a deletion. The transaction
          // must retain local rows and its old witness on incomplete history.
          final row = await tx.getOptional(
            'SELECT EXISTS(SELECT 1 FROM sync_rows '
            'WHERE kind=? AND id=child."$link" AND gone=1) AS removed '
            'FROM "$table" child WHERE child.rowid=?',
            [parent, s['rowid']],
          );
          // An earlier deletion can already have cascaded to this row.
          if (row == null) continue;
          if (row['removed'] != 1) {
            throw FormatException(
              'Missing $parent for $table in signed history.',
            );
          }
        }
        await tx.execute(
          table == 'figures'
              ? 'UPDATE figures SET "$link"=NULL WHERE rowid=?'
              : 'DELETE FROM "$table" WHERE rowid=?',
          [s['rowid']],
        );
      }
    }
  }

  Future<_Row> _pack(SqliteReadContext tx, Map local) async {
    final r = _stamp(local), kind = local['kind'] as String;
    if (r['gone'] != true) {
      final row = {
        ...await tx.get(
          'SELECT ${_columns[kind]!.join(',')} FROM ${kind == 'heads' ? 'figures' : kind} WHERE ${_recordKey(kind)}=?',
          [local['id']],
        ),
      };
      if (_isCustom(kind, row)) row.addAll(privateModel);
      if (row['body'] is Uint8List) {
        row['body64'] = base64Encode(row.remove('body'));
      }
      r['fields'] = row;
    }
    return r;
  }

  Future<void> changeMember({String? add, String? remove}) =>
      _exclusive(() async {
        await _changeLedger(add: add, remove: remove);
        // Providers still waiting for a removed device go with it.
        final keys = _keys;
        if (remove != null && keys != null) {
          await _request(
            'DELETE',
            _url('objects/${_providerRef(keys.roster.address, remove)}'),
          );
        }
      });

  Future<void> leave() => _exclusive(() async {
    _code ??= await pairingCode();
    await _forgetLedger();
  });

  Future<void> retire() => _exclusive(() async {
    _code ??= await pairingCode();
    if (_code != null) await _retireLedger();
  });

  Future<void> cleanup() => _exclusive(() async {
    _code ??= await pairingCode();
    if (_code == null) throw StateError('Pair this vault first.');
    await _exchangeLedger(replace: true);
  });
}
