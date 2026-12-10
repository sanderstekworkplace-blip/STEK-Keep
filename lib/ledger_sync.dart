part of 'sync.dart';

typedef _Tip = ({int n, String hash, int revision, String writer, String? tag});
// A frame is one of three kinds. A change lists the records one device
// edited. A whole list (`whole`) names every record that exists after an
// ordinary merge: it is published whenever a deletion is, and a record absent
// from it is deleted. A cleanup (`reset`) is the owner's explicit override,
// which also replaces what other devices had not yet sent. The last two start
// the history again: nothing before them is read, and it is erased.
typedef _Frame = ({
  int n,
  String hash,
  int gen,
  String by,
  bool reset,
  bool whole,
  List changes,
});

// A whole list is also published once this many changes have followed the
// last one, so a new device never downloads a long history.
const _longestHistory = 32;
final _address = RegExp(r'^KV3\.[A-Za-z0-9_-]{1,128}\.[A-Za-z0-9_-]{43}$');
dynamic _unwrap(String text) =>
    jsonDecode(utf8.decode(wireBytes(text.substring(4))));
_Tip _tip(dynamic value, [String? tag]) => switch (value) {
  {'n': int n, 'hash': String hash, 'rev': int revision, 'by': String writer}
      when validHead(n, hash) =>
    (n: n, hash: hash, revision: revision, writer: writer, tag: tag),
  _ => throw const FormatException('Invalid vault history head.'),
};

// KV3 replaced the earlier row-oriented exchange with authenticated shared
// history. Membership, signed history, encrypted content and the locally
// persisted witness are different responsibilities; successful transport or
// decryption alone is not proof that a peer's state is current and authorized.
// Treat protocol revisions as paired-device compatibility work. The historical
// comparison and limitations are documented in PROTECTION-AUDIT.md (3.0.20).
extension ProtectedVault on VaultSync {
  Future<void> _tables() async {
    if (_tracked) return;
    await vault.db.writeTransaction((tx) async {
      if (await tx.getOptional(
            "SELECT 1 FROM sqlite_schema WHERE name='ledger_witness'",
          ) !=
          null) {
        // Vaults paired before RC 1.0.17 did not record which key generation
        // sealed a published record. Without it the record is sealed again
        // the first time a whole list is published.
        if (await tx.getOptional(
              "SELECT 1 FROM pragma_table_info('ledger_objects') WHERE name='gen'",
            ) ==
            null) {
          await tx.execute('ALTER TABLE ledger_objects ADD COLUMN gen INTEGER');
        }
        return;
      }
      await tx.executeMultiple(
        '''
        CREATE TABLE sync_rows(kind TEXT,id TEXT,figure TEXT NOT NULL,v INTEGER NOT NULL,writer TEXT NOT NULL,gone INTEGER NOT NULL,dirty INTEGER NOT NULL, PRIMARY KEY(kind,id));
        CREATE TABLE ledger_witness(n INTEGER PRIMARY KEY, hash TEXT NOT NULL);
        CREATE TABLE ledger_publications(hash TEXT PRIMARY KEY, base INTEGER NOT NULL);
        CREATE TABLE ledger_objects(ref TEXT PRIMARY KEY, name TEXT UNIQUE,
          publication TEXT REFERENCES ledger_publications ON DELETE SET NULL, gen INTEGER);''',
      );
      await VaultSync._trackContent(tx);
    });
    _tracked = true;
  }

  Future<({int n, String hash})> _witness() async {
    final last = await vault.db.getOptional(
      'SELECT n,hash FROM ledger_witness ORDER BY n DESC LIMIT 1',
    );
    return (
      n: last?['n'] as int? ?? 0,
      hash: last?['hash'] as String? ?? ledgerGenesis,
    );
  }

  Future<String?> recoveryToShow() async {
    final staged = await _secret('.recovery-stage'), keys = _keys;
    if (staged != null && keys != null) {
      final p = _unwrap(staged) as List;
      final recovery = await SyncDevice.open(keys.roster.recoveryUid, p[1]);
      if (p[0] == _code && recovery.admission == keys.roster.recovery) {
        await _finishRecovery();
      }
    }
    return _secret('.recovery-display');
  }

  Future<void> acknowledgeRecovery() => _drop('.recovery-display');
  String _recoveryText(String address, String seed) =>
      'KR3.${wire64(canonical([address, seed]))}';
  Future<SyncDevice> _recoveryDevice(String seed) async =>
      SyncDevice.open((await _account(seed, register: true))['localId'], seed);

  // A profile's tracked rows belong to one vault history at a time.
  Future<void> _sameHistory(String address) async {
    await _tables();
    final tracked = (await vault.db.get(
      'SELECT epoch FROM sync_meta',
    ))['epoch'];
    if (tracked != null && tracked != address) {
      throw StateError(
        'This profile belongs to a different sync history. Open or retire that pairing first.',
      );
    }
  }

  // Joining, creating or recovering a vault uses its address before the
  // pairing is saved. A failure leaves the profile unpaired.
  Future<T> _tentative<T>(String address, Future<T> Function() action) async {
    _code = address;
    try {
      return await action();
    } catch (_) {
      _code = null;
      _keys = null;
      rethrow;
    }
  }

  // The address carries no secret. A fresh peer additionally pins the inviting
  // device's observed roster and history, so the server cannot present a
  // historical but correctly signed vault to that peer during admission.
  Future<String> inviteForDisplay() => _exclusive(() async {
    await _converge();
    final keys = _keys ?? (throw StateError('Open a protected vault first.'));
    if (_timeUncertain) {
      throw StateError('Check the device clock before creating an invitation.');
    }
    final tip = await _witness();
    var token = await _secret('.invite');
    if (token != null) {
      final locator = commitment(token);
      final current = (await _get('invites/$locator/expires')).body;
      if (current is! int || current <= _trustedNow()) {
        await _request('DELETE', _url('invites/$locator'));
        token = null;
      }
    }
    if (token == null) {
      token = randomId(32);
      final created = await _request(
        'PUT',
        _url('invites/${commitment(token)}'),
        match: 'null_etag',
        body: {'expires': _trustedNow() + 840000},
      );
      if (created.status == 412) throw StateError('Create another invitation.');
      await _keep('.invite', token);
    }
    return 'KI3.${wire64(canonical([_code, _database, _webKey, keys.roster.version, keys.roster.digest, tip.n, tip.hash, token]))}';
  });

  List _invitation(String supplied) {
    final text = supplied.trim();
    if (!text.startsWith('KI3.') || text.length > 4096) {
      throw const FormatException(
        'Scan or paste a protected vault invitation.',
      );
    }
    final i = _unwrap(text);
    if (i case [String address, String _, String _, int rev, _, int n, _, _]
        when _address.hasMatch(address) &&
            rev >= 1 &&
            validDigest(i[4]) &&
            validHead(n, i[6]) &&
            validSecret(i[7])) {
      return i;
    }
    throw const FormatException('Invalid protected vault invitation.');
  }

  Future<void> useInvitationProject(String text) async {
    final i = _invitation(text);
    await configure(i[1], i[2]);
  }

  String invitationProject(String text) => _invitation(text)[1];

  // The QR is a short-lived rendezvous secret. Anyone with the image can
  // request admission. Only an enrolled member can issue an epoch envelope.
  Future<({bool approved, String fingerprint})> requestAdmission(String text) =>
      _exclusive(() async {
        if (await pairingCode() != null) {
          throw StateError('This vault is already paired.');
        }
        final i = _invitation(text);
        await _credentialsForProject(i[1], i[2]);
        final device = await _identity(), locator = commitment(i[7]);
        _code = i[0];
        try {
          final approved =
              (await _get('control/grants/${device.uid}')).body != null;
          if (!approved) {
            final binding = ['admission', _code, locator, device.uid];
            final box = await sealField(
              deriveKey(i[7], 'invitation'),
              binding,
              device.admission,
            );
            await _request(
              'PUT',
              _url('invites/$locator/request'),
              body: {'by': device.uid, 'box': box},
            );
          }
          return (
            approved: approved,
            fingerprint: admissionFingerprint(device.admission),
          );
        } finally {
          _code = null;
        }
      });

  Future<String?> pendingAdmission() => _exclusive(_pendingAdmission);
  Future<String?> _pendingAdmission() async {
    await _converge();
    final token = await _secret('.invite');
    if (token == null) return null;
    final locator = commitment(token),
        state = (await _get('invites/$locator')).body;
    if (_timeUncertain || state == null || state['expires'] <= _trustedNow()) {
      throw StateError(
        'Show a fresh pairing QR. The invitation has expired or the clock requires attention.',
      );
    }
    final request = state['request'];
    if (request == null) return null;
    final binding = ['admission', _code, locator, request['by']];
    final code =
        await openField(deriveKey(token, 'invitation'), binding, request['box'])
            as String;
    if (admissionFields(code)[1] != request['by']) {
      throw const FormatException(
        'The request identity does not match its device.',
      );
    }
    return code;
  }

  Future<void> approvePending(String admission) => _exclusive(() async {
    // A matching request implies this installation holds the invitation.
    if (await _pendingAdmission() != admission) {
      throw StateError(
        'The request changed. Check the device fingerprint again.',
      );
    }
    if (!_keys!.roster.members.containsValue(admission)) {
      await _changeLedger(add: admission);
    }
    final token = (await _secret('.invite'))!;
    await _request('DELETE', _url('invites/${commitment(token)}'));
    await _drop('.invite');
  });

  // Providers for one paired device. A provider's connection and API key
  // otherwise stay on the device that entered them, so this is an explicit
  // act by the owner on a member device, addressed to another member. The
  // payload is sealed to the recipient's own exchange key, which no other
  // member and not the project holds, and signed by the sender so the
  // recipient can tell a member wrote it: a provider row names where
  // conversations are sent. It waits at one fixed place per recipient under
  // objects, which the published rules already let a member create and
  // delete. History never references it and pruning never visits it. The
  // recipient removes it once the owner has added or discarded it.
  String _providerRef(String address, String uid) =>
      commitment(['providers', address, uid]);

  Future<void> sendProviders(String uid, Map<String, dynamic> accounts) =>
      _exclusive(() async {
        await _converge();
        final keys =
            _keys ?? (throw StateError('Open a protected vault first.'));
        final admission =
            keys.roster.members[uid] ??
            (throw StateError('That device is no longer paired.'));
        final device = await _identity();
        if (uid == device.uid) throw StateError('Choose another device.');
        final sent = await sealTransfer(
          device,
          keys.roster.address,
          admission,
          accounts,
        );
        final ref = _providerRef(keys.roster.address, uid);
        // An object can be created or deleted, never rewritten.
        await _request('DELETE', _url('objects/$ref'));
        await _storeBlob('objects', ref, jsonEncode(sent));
      });

  /// Providers another member sent to this device, or null when none wait.
  Future<({String from, Map<String, dynamic> accounts})?> waitingProviders() =>
      _exclusive(() async {
        await _converge();
        final keys = _keys;
        if (keys == null) return null;
        final device = await _identity();
        final stored = (await _get(
          'objects/${_providerRef(keys.roster.address, device.uid)}',
        )).body;
        if (stored == null) return null;
        final parts = switch (stored) {
          {'parts': List parts}
              when parts.isNotEmpty &&
                  parts.length <= 16 &&
                  parts.every((p) => p is String) =>
            parts,
          _ => throw const FormatException('Invalid provider transfer.'),
        };
        final sent = jsonDecode(parts.join());
        if (sent is! List || sent.isEmpty || sent[0] is! String) {
          throw const FormatException('Invalid provider transfer.');
        }
        final from = sent[0] as String;
        final author =
            keys.roster.members[from] ??
            (throw StateError(
              'These providers were sent by a device that is no longer paired. Discard them.',
            ));
        final opened = await openTransfer(
          device,
          keys.roster.address,
          author,
          sent,
        );
        if (opened is! Map || opened.length > 64) {
          throw const FormatException('Invalid provider transfer.');
        }
        return (from: from, accounts: opened.cast<String, dynamic>());
      });

  /// Removes the transfer addressed to [uid], or to this device.
  Future<void> clearProviders([String? uid]) => _exclusive(() async {
    await _converge();
    final keys = _keys;
    if (keys == null) return;
    final ref = _providerRef(
      keys.roster.address,
      uid ?? (await _identity()).uid,
    );
    await _request('DELETE', _url('objects/$ref'));
  });

  Future<void> _credentialsForProject(String url, String key) async {
    if (await project() == url && _webKey == key) return;
    if (_database.isNotEmpty && _database != url) {
      throw StateError(
        'This invite names a different Firebase project. Review the project before joining.',
      );
    }
    await _configure(url, key);
  }

  Future<String> _pairLedger(String? supplied) async {
    final invitation = supplied == null ? null : _invitation(supplied);
    if (invitation != null) {
      await _credentialsForProject(invitation[1], invitation[2]);
    }
    final device = await _identity();
    final address =
        invitation?[0] as String? ?? 'KV3.${device.uid}.${device.publicSign}';
    await _sameHistory(address);
    await _tentative(address, () async {
      if (invitation == null) {
        // Retain the one-time code until the owner acknowledges saving it. An
        // interrupted create can retry the same root without replacing a vault.
        final recovery =
            await recoveryToShow() ??
            await _keep(
              '.recovery-display',
              _recoveryText(address, randomId(32)),
            );
        final encoded = _unwrap(recovery) as List;
        if (encoded[0] != address) {
          throw StateError(
            'Resolve the earlier recovery code before creating another vault.',
          );
        }
        final rescue = await _recoveryDevice(encoded[1]);
        final keys = await LedgerKeys.change(
          address,
          [],
          device,
          'create',
          device.admission,
          rescue.admission,
          [randomId(32)],
          0,
          ledgerGenesis,
        );
        final rev = keys.roster.version;
        final write = await _request(
          'PUT',
          _url('control'),
          match: 'null_etag',
          body: {
            'rev': rev,
            'digest': keys.roster.digest,
            'rescue': rescue.uid,
            'grants': await keys.grants(),
            'head': {
              'n': 0,
              'hash': ledgerGenesis,
              'rev': rev,
              'by': device.uid,
            },
          },
        );
        if (write.status == 412 &&
            (await _loadKeys(device)).roster.recovery != rescue.admission) {
          throw StateError(
            'An existing vault has a different recovery authority.',
          );
        }
      }
      await _loadKeys(
        device,
        anchor: invitation == null ? null : [invitation[3], invitation[4]],
      );
      await _pullLedger(invitation: invitation);
      await vault.db.execute('UPDATE sync_meta SET paired=1');
    });
    await _converge();
    return address;
  }

  Future<LedgerKeys> _loadKeys(
    SyncDevice device, {
    List? anchor,
    String? token,
  }) async {
    await _tables();
    final grant = (await _get(
      'control/grants/${device.uid}',
      auth: token,
    )).body;
    if (grant is! List) {
      throw StateError(
        'This device needs approval from a member of the protected vault.',
      );
    }
    final held = await LedgerKeys.open(
      device,
      _code!,
      grant,
      pinned: await _pinnedRoster() ?? anchor,
    );
    // A local roster witness can be newer than the inviter's. Verify the chain
    // against the local pin and independently check that its prefix still
    // contains the exact invitation revision.
    if (anchor != null &&
        (held.roster.version < anchor[0] ||
            commitment(held.roster.chain[(anchor[0] as int) - 1]) !=
                anchor[1])) {
      throw StateError('Invitation and server membership witnesses disagree.');
    }
    return _keys = held;
  }

  Future<String> _readBlob(String collection, String hash) async {
    if (!validDigest(hash)) {
      throw const FormatException('Invalid vault object reference.');
    }
    final chunks = switch ((await _get('$collection/$hash')).body) {
      {'parts': List parts} => parts,
      _ => throw StateError(
        'An authenticated vault object is missing. Local data is preserved.',
      ),
    };
    if (chunks.isEmpty ||
        chunks.length > 90 ||
        chunks.any((p) => p is! String || p.length > 4 * 1024 * 1024)) {
      throw const FormatException('Invalid vault object size.');
    }
    final text = chunks.join();
    if (commitment(text) != hash) {
      throw const FormatException(
        'The vault object differs from its signed commitment.',
      );
    }
    return text;
  }

  Future<void> _storeBlob(String collection, String hash, String data) async {
    const size = 4 * 1024 * 1024;
    await _request(
      'PUT',
      _url('$collection/$hash'),
      body: {
        'parts': [
          for (var i = 0; i < data.length; i += size)
            data.substring(i, (i + size).clamp(0, data.length)),
        ],
      },
    );
  }

  // Walk backward to this installation's durable witness, or to the newest
  // whole list or cleanup if that comes first, before touching any content.
  // Fold forward through verified frames to find the current blobs. Content
  // the history no longer names is erased from the project, and so are the
  // frames under a whole list or cleanup: a long-offline or newly recovered
  // device starts from that list, which a member signed.
  // Pull has two phases: verify the remote history and materialize its selected
  // content, then apply that state with the witness in one local transaction.
  // If validation or application fails, keep the previously witnessed state.
  // A successful network read must not advance the local witness ahead of
  // committed rows, because subsequent pulls would consider those rows seen.
  // Cleanup/checkpoint behavior is intentionally different from ordinary merge.
  Future<_Tip> _pullLedger({
    List? invitation,
    bool retry = true,
    bool apply = true,
  }) async {
    final device = await _identity();
    final remote = await _get('control/head', etag: true);
    final head = _tip(remote.body, remote.tag);
    var keys = _keys;
    final rev = (await _get('control/rev')).body;
    if (keys == null || keys.roster.version != rev) {
      keys = await _loadKeys(device);
    }
    final roster = keys.roster;
    if (rev != roster.version ||
        (await _get('control/digest')).body != roster.digest ||
        head.revision > roster.version) {
      throw StateError('Vault membership changed during the read. Retry.');
    }
    final local = await _witness();
    if (head.n < local.n) {
      throw StateError(
        'The server returned an older history than this device witnessed.',
      );
    }
    // Clean up publishes this vault as the authoritative checkpoint on the
    // current head. Unseen peer frames are superseded, not applied: applying
    // them first would adopt the very deletions the owner is overriding. The
    // head must still descend from this witness before anything is published.
    var hash = head.hash;
    final frames = <_Frame>[];
    // The newest whole list or cleanup is where this history starts. What
    // preceded it has been erased from the project, so nothing older is read.
    var based = false;
    for (var n = head.n; n > local.n && !based; n--) {
      final List frame;
      try {
        frame = jsonDecode(await _readBlob('frames', hash)) as List;
      } on StateError {
        // A whole list published during this read erases the frames under it.
        if (retry &&
            _tip((await _get('control/head')).body).hash != head.hash) {
          return _pullLedger(
            invitation: invitation,
            retry: false,
            apply: apply,
          );
        }
        rethrow;
      }
      if (frame.length != 7 || frame[0] != n || !validHead(n - 1, frame[1])) {
        throw const FormatException('Broken vault history sequence.');
      }
      final epoch = roster.upTo(frame[2], sequence: n),
          signer = epoch.members[frame[3]];
      if (signer == null || frame[4] != epoch.generation) {
        throw const FormatException(
          'Unauthorized vault history author or epoch.',
        );
      }
      final binding = ['frame', _code, ...frame.take(5)];
      await verifyRecord(admissionFields(signer)[2], [
        ...binding,
        commitment(frame[5]),
      ], frame[6]);
      final (reset, whole, changes) = switch (await openField(
        keys.key(epoch.generation, 'frames'),
        binding,
        frame[5],
      )) {
        [bool reset, List changes] => (reset, false, changes),
        ['whole', List changes] => (false, true, changes),
        _ => throw const FormatException('Invalid signed vault changes.'),
      };
      if (n == head.n &&
          (frame[3] != head.writer || frame[2] != head.revision)) {
        throw const FormatException(
          'Vault head does not match its signed author or membership.',
        );
      }
      frames.add((
        n: n,
        hash: hash,
        gen: frame[4],
        by: frame[3],
        reset: reset,
        whole: whole,
        changes: changes,
      ));
      based = reset || whole;
      hash = frame[1];
    }
    if (!based && hash != local.hash) {
      throw StateError('The signed history forks from this device’s witness.');
    }
    // Every membership boundary and the invitation name a head this history
    // must contain. A boundary older than the start of the history cannot be
    // read any more. The frame that starts the history was signed by a device
    // that was a member at that position, which is what the boundary proved.
    final fresh = {for (final f in frames) f.n: f.hash};
    final start = based
        ? frames.last.n
        : (await vault.db.get('SELECT min(n) AS n FROM ledger_witness'))['n']
                  as int? ??
              0;
    if (invitation != null && invitation[5] < start) {
      throw StateError(
        'The vault changed after this invitation was shown. Show a fresh pairing QR.',
      );
    }
    for (final [n, expected] in [
      for (final cert in roster.chain) (cert[0] as List).sublist(7, 9),
      if (invitation != null) invitation.sublist(5, 7),
    ]) {
      if (n != 0 && n < start) continue;
      final actual = n == 0
          ? ledgerGenesis
          : fresh[n] ??
                (await vault.db.getOptional(
                  'SELECT hash FROM ledger_witness WHERE n=?',
                  [n],
                ))?['hash'];
      if (actual != expected) {
        throw StateError(
          'The vault history omits or contradicts a membership or device witness.',
        );
      }
    }
    if (!apply) {
      // A cleanup replaces frames this device has read and will not apply.
      // They are journalled like a publication of its own that lost: erased
      // once the cleanup stands, left alone if this device applies them later.
      // The content they name goes with them.
      await vault.db.writeTransaction((tx) async {
        await tx.executeBatch(
          'INSERT OR IGNORE INTO ledger_publications VALUES(?,?)',
          [
            for (final f in frames) [f.hash, f.n - 1],
          ],
        );
        await tx.executeBatch(
          'INSERT OR IGNORE INTO ledger_objects(ref,publication) VALUES(?,?)',
          [
            for (final f in frames)
              for (final item in f.changes)
                if (item case [
                  String _,
                  String ref,
                  int _,
                ] when validDigest(ref))
                  [ref, f.hash],
          ],
        );
      });
      return head;
    }
    final refs = <String, ({String ref, int gen})>{};
    final obsolete = <String>{}, seenNames = <String>{};
    // A list or cleanup this device signed and still holds in its journal is
    // its own publication: its records here are that list or newer. Frames it
    // only read ahead of a cleanup are journalled too, under other signers.
    var reset = false, whole = false, own = false;
    for (final frame in frames.reversed) {
      if (frame.reset || frame.whole) {
        obsolete.addAll(refs.values.map((p) => p.ref));
        refs.clear();
        reset = frame.reset;
        whole = frame.whole;
        own =
            frame.by == device.uid &&
            await vault.db.getOptional(
                  'SELECT hash FROM ledger_publications WHERE hash=?',
                  [frame.hash],
                ) !=
                null;
      }
      for (final item in frame.changes) {
        if (item case [
          String name,
          String ref,
          int gen,
        ] when validDigest(ref) && gen >= 1 && gen <= frame.gen) {
          seenNames.add(name);
          final previous = refs[name];
          if (previous != null) obsolete.add(previous.ref);
          refs[name] = (ref: ref, gen: gen);
        } else {
          throw const FormatException('Invalid signed record reference.');
        }
      }
    }
    // A whole list repeats the reference of every record that did not change.
    // A record this device already applied from the same reference is not
    // downloaded again. A cleanup seals everything afresh, so it reads all.
    final held = {
      if (!reset)
        for (final row in await vault.db.getAll(
          'SELECT name,ref FROM ledger_objects WHERE name IS NOT NULL',
        ))
          row['name'] as String: row['ref'] as String,
    };
    final wanted = [
      for (final e in refs.entries)
        if (held[e.key] != e.value.ref) e,
    ];
    final rows = <String, _Row>{};
    final opener = keys;
    try {
      for (var i = 0; i < wanted.length; i += _together) {
        await Future.wait([
          for (final MapEntry(key: name, value: (:ref, :gen))
              in wanted.skip(i).take(_together))
            () async {
              final box = await _readBlob('objects', ref);
              rows[name] = Map.from(
                await openField(opener.key(gen, 'objects'), [
                  'row',
                  _code,
                  name,
                ], box),
              );
            }(),
        ]);
      }
    } on StateError {
      // Another writer can supersede and prune a blob while this reader is
      // downloading. Retry only if the authenticated history actually advanced.
      if (retry && _tip((await _get('control/head')).body).hash != head.hash) {
        return _pullLedger(invitation: invitation, retry: false);
      }
      rethrow;
    }
    // The frames under the start of the history are erased from the project
    // before this device forgets their names. Erasing is repeatable, so a
    // pull that stops after this point erases them again on its next attempt.
    if (based) {
      await _erase('frames', [
        for (final row in await vault.db.getAll(
          'SELECT hash FROM ledger_witness WHERE n<?',
          [start],
        ))
          row['hash'] as String,
      ]);
    }
    var changed = 0;
    await vault.db.writeTransaction((tx) async {
      await tx.execute('UPDATE sync_meta SET pulling=1');
      await tx.execute('PRAGMA defer_foreign_keys=ON');
      if (whole) {
        // A record this device has seen published and the list itself does
        // not name was deleted on another device. It goes with its revision,
        // so the same record made again by a later change arrives as new. A
        // record this device made and has not sent yet is in neither set and
        // stays. The publisher deletes nothing: what it holds is the list, or
        // something it made while the list was on its way.
        final listed = {for (final item in frames.last.changes) item[0]};
        final published = [
          for (final row in await tx.getAll(
            'SELECT name FROM ledger_objects WHERE name IS NOT NULL',
          ))
            row['name'] as String,
        ];
        await tx.execute(
          'UPDATE ledger_objects SET name=NULL WHERE name IS NOT NULL',
        );
        for (final name in own ? const <String>[] : published) {
          if (listed.contains(name)) continue;
          final cut = name.indexOf('_'),
              kind = name.substring(0, cut),
              id = name.substring(cut + 1);
          if (kind != 'heads' && _columns.containsKey(kind)) {
            final removed = await tx.execute(
              'DELETE FROM $kind WHERE ${_recordKey(kind)}=? RETURNING 1',
              [id],
            );
            changed += removed.length;
          }
          await tx.execute('DELETE FROM sync_rows WHERE kind=? AND id=?', [
            kind,
            id,
          ]);
        }
        // A deletion waiting here for a record the list already lacks has
        // nothing left to send.
        for (final row in await tx.getAll(
          'SELECT kind,id FROM sync_rows WHERE gone=1',
        )) {
          if (!listed.contains('${row['kind']}_${row['id']}')) {
            await tx.execute('DELETE FROM sync_rows WHERE kind=? AND id=?', [
              row['kind'],
              row['id'],
            ]);
          }
        }
      } else if (reset) {
        // A checkpoint replaces replicated records. Preserve private drafts,
        // session identifiers and files of surviving Figures. The publisher
        // can also have newer local edits made during the network round trip.
        await tx.execute(
          'UPDATE ledger_objects SET name=NULL WHERE name IS NOT NULL',
        );
        if (!own) {
          // A first admission merges the joining profile. Only names present
          // in signed history are subject to its earlier cleanup. An already
          // enrolled replica instead adopts the explicitly authoritative set.
          final freshProfile =
              (await tx.get('SELECT epoch FROM sync_meta'))['epoch'] == null;
          final prior = await tx.getAll('SELECT kind,id,figure FROM sync_rows');
          for (final item in prior) {
            final kind = item['kind'] as String,
                id = item['id'] as String,
                name = '${kind}_$id',
                owner = 'figures_${item['figure']}';
            if (freshProfile &&
                !seenNames.contains(name) &&
                !(seenNames.contains(owner) && !rows.containsKey(owner))) {
              continue;
            }
            if (kind != 'heads' &&
                _columns.containsKey(kind) &&
                !rows.containsKey(name)) {
              final removed = await tx.execute(
                'DELETE FROM $kind WHERE ${_recordKey(kind)}=? RETURNING 1',
                [id],
              );
              changed += removed.length;
            }
            await tx.execute('DELETE FROM sync_rows WHERE kind=? AND id=?', [
              kind,
              id,
            ]);
          }
        }
      }
      final ordered = refs.keys.toList()
        ..sort((a, b) => _order(a).compareTo(_order(b)));
      for (final name in ordered) {
        final row = rows[name];
        if (row != null && await _accept(tx, name, row)) changed++;
        final (:ref, :gen) = refs[name]!;
        await tx.execute(
          'UPDATE ledger_objects SET name=NULL WHERE name=? AND ref!=?',
          [name, ref],
        );
        await tx.execute(
          'INSERT OR REPLACE INTO ledger_objects(name,ref,gen) VALUES(?,?,?)',
          [name, ref, gen],
        );
      }
      if (based || ordered.isNotEmpty) {
        await VaultSync._settleReferences(tx, checkpoint: based);
      }
      if (whole || own) {
        // Deleted here and absent from what was published: nothing is left to
        // send, and no marker of the record is kept. Deleted here and still
        // published (a deletion made while the list was on its way, or of a
        // record that arrived with it): it goes out with the next whole list
        // this device publishes.
        for (final row in await tx.getAll(
          'SELECT kind,id FROM sync_rows WHERE gone=1',
        )) {
          if (!refs.containsKey('${row['kind']}_${row['id']}')) {
            await tx.execute('DELETE FROM sync_rows WHERE kind=? AND id=?', [
              row['kind'],
              row['id'],
            ]);
          }
        }
      }
      await tx.executeBatch(
        'INSERT OR IGNORE INTO ledger_objects(ref) VALUES(?)',
        [
          for (final ref in obsolete) [ref],
        ],
      );
      if (based) {
        await tx.execute('DELETE FROM ledger_witness WHERE n<?', [start]);
      }
      await tx.executeBatch('INSERT INTO ledger_witness VALUES(?,?)', [
        for (final f in frames.reversed) [f.n, f.hash],
      ]);
      await tx.execute(
        'UPDATE sync_meta SET pulling=0,epoch=?,rev=?,digest=?',
        [_code, roster.version, roster.digest],
      );
    });
    if (changed != 0) _changes.value += changed;
    return head;
  }

  Future<void> _exchangeLedger({bool replace = false}) async {
    await _tables();
    for (var attempt = 0; attempt < 5; attempt++) {
      final head = await _pullLedger(apply: !replace);
      await _prunePublications();
      if (await _publishLedger(head, replace: replace)) return;
    }
    throw StateError(
      'The vault is changing on another device. Pending edits remain saved.',
    );
  }

  // Requests that do not depend on each other go out this many at a time.
  static const _together = 8;

  Future<void> _erase(String collection, List<String> refs) async {
    for (var i = 0; i < refs.length; i += _together) {
      await Future.wait([
        for (final ref in refs.skip(i).take(_together))
          _request('DELETE', _url('$collection/$ref')),
      ]);
    }
  }

  // The shared conditional head orders publication. The local snapshot is
  // taken before remote exchange; new local edits remain pending, not part
  // of an already assembled frame. Do not mark all rows clean merely because
  // a request succeeded. A successful publication and acknowledgement of the
  // exact local revision are distinct events. A competing publisher causes
  // another pull/rebase, not blind replacement of its history.
  //
  // A deletion is never published as a marker. The device publishes a whole
  // list without the record, and every reader then erases the history, the
  // content and any older marker that the list replaced. The project is left
  // holding nothing that names the record. Records that did not change keep
  // their stored content: the list repeats their references.
  Future<bool> _publishLedger(_Tip base, {required bool replace}) async {
    final device = await _identity(), keys = _keys!;
    final gen = keys.roster.generation, rev = keys.roster.version;
    final staged = <String, String>{}, pointers = <List>[];
    var whole = false;
    await vault.db.readTransaction((tx) async {
      final start =
          (await tx.get('SELECT min(n) AS n FROM ledger_witness'))['n']
              as int? ??
          0;
      whole =
          !replace &&
          !VaultSync.publishAsBefore &&
          (base.n - start >= _longestHistory ||
              await tx.getOptional('SELECT 1 FROM sync_rows WHERE gone=1') !=
                  null ||
              // A publication of this device's own that is still unresolved
              // after the pull was aimed at this head and has not landed.
              // Its frame and content stay in the project until a successor
              // takes its place, and may hold a record deleted since. The
              // list is that successor, whether or not anything else changed.
              await tx.getOptional('SELECT 1 FROM ledger_publications') !=
                  null);
      final stored = {
        if (whole)
          for (final row in await tx.getAll(
            'SELECT name,ref,gen FROM ledger_objects WHERE name IS NOT NULL AND gen IS NOT NULL',
          ))
            row['name'] as String: [row['ref'], row['gen']],
      };
      final items = await tx.getAll(
        'SELECT * FROM sync_rows WHERE ${replace || whole ? 'gone=0' : 'dirty=1'}',
      );
      for (final item in items) {
        final name = '${item['kind']}_${item['id']}';
        final kept = item['dirty'] == 0 ? stored[name] : null;
        if (kept != null) {
          pointers.add([name, ...kept]);
          continue;
        }
        final box = await sealField(keys.key(gen, 'objects'), [
          'row',
          _code,
          name,
        ], await _pack(tx, item));
        final ref = commitment(box);
        staged[ref] = box;
        pointers.add([name, ref, gen]);
      }
    });
    if (pointers.isEmpty && !replace && !whole) return true;
    final prefix = [base.n + 1, base.hash, rev, device.uid, gen];
    final binding = ['frame', _code, ...prefix];
    final box = await sealField(keys.key(gen, 'frames'), binding, [
      whole ? 'whole' : replace,
      pointers,
    ]);
    final frame = jsonEncode([
      ...prefix,
      box,
      await signRecord(device, [...binding, commitment(box)]),
    ]);
    final hash = commitment(frame);
    await vault.db.writeTransaction((tx) async {
      await tx.execute('INSERT INTO ledger_publications VALUES(?,?)', [
        hash,
        base.n,
      ]);
      await tx.executeBatch(
        'INSERT INTO ledger_objects(ref,publication) VALUES(?,?)',
        [
          for (final ref in staged.keys) [ref, hash],
        ],
      );
    });
    final uploads = staged.entries.toList();
    for (var i = 0; i < uploads.length; i += _together) {
      await Future.wait([
        for (final e in uploads.skip(i).take(_together))
          _storeBlob('objects', e.key, e.value),
      ]);
    }
    await _storeBlob('frames', hash, frame);
    final saved = await _request(
      'PUT',
      _url('control/head'),
      match: base.tag!,
      body: {'n': base.n + 1, 'hash': hash, 'rev': rev, 'by': device.uid},
    );
    if (saved.status == 412) return false;
    // Pull the signed result through the ordinary reader before marking its
    // local revisions clean. An ambiguous network result is safe to replay.
    await _pullLedger();
    await _prunePublications();
    return await vault.db.getOptional(
          'SELECT id FROM sync_rows WHERE dirty=1 LIMIT 1',
        ) ==
        null;
  }

  Future<void> _prunePublications() async {
    // A lost response can leave the server processing a conditional head
    // write after a restart. An unaccepted publication's blobs are garbage
    // only once a verified successor makes that base ETag permanently
    // obsolete. Deleting that journal entry releases staged objects via FK.
    // A publication whose position now lies under the start of the history
    // lost as well, or won and was replaced: its frame is erased either way.
    final jobs = await vault.db.getAll('''
      SELECT p.hash, w.hash AS winner FROM ledger_publications p
      LEFT JOIN ledger_witness w ON w.n=p.base+1
      WHERE w.n IS NOT NULL
        OR p.base+1<(SELECT coalesce(min(n),0) FROM ledger_witness)''');
    for (final job in jobs) {
      if (job['hash'] != job['winner']) {
        await _request('DELETE', _url('frames/${job['hash']}'));
      }
      await vault.db.execute('DELETE FROM ledger_publications WHERE hash=?', [
        job['hash'],
      ]);
    }
    // Any surviving member can finish erasing superseded ciphertext if its
    // publisher dies just after committing a deletion. Fresh nonces prevent
    // later writes reusing old blobs.
    // Ledger exchanges are serialized on this vault handle. Resolve all live
    // references in one read and retain each pending row until deletion succeeds.
    final garbage = [
      for (final row in await vault.db.getAll(
        'SELECT ref FROM ledger_objects WHERE name IS NULL AND publication IS NULL',
      ))
        row['ref'] as String,
    ];
    for (var i = 0; i < garbage.length; i += _together) {
      final refs = garbage.skip(i).take(_together).toList();
      await _erase('objects', refs);
      await vault.db.executeBatch('DELETE FROM ledger_objects WHERE ref=?', [
        for (final ref in refs) [ref],
      ]);
    }
  }

  // Server time is held as an offset from a monotonic clock.
  int _trustedNow() =>
      (_serverOffset ??
          (throw StateError(
            'A trusted server time is required. Check the device clock and retry.',
          ))) +
      _clock.elapsedMilliseconds;

  void _observeTime(DateTime date) {
    final tick = _clock.elapsedMilliseconds,
        offset = date.millisecondsSinceEpoch - tick,
        expected =
            _serverOffset ?? DateTime.now().millisecondsSinceEpoch - tick;
    // A remote clock jump cannot expire an invitation or someone else's
    // writing lease. Ordinary data ordering uses signed sequence numbers.
    _timeUncertain =
        (offset - expected).abs() > const Duration(minutes: 10).inMilliseconds;
    if (!_timeUncertain) _serverOffset = offset;
  }

  Future<void> _changeLedger({
    String? add,
    String? remove,
    String? action,
    SyncDevice? rescueDevice,
    String? rescueToken,
    String? replacementRecovery,
  }) async {
    final device = await _identity(), signer = rescueDevice ?? device;
    final first = await _get('control', etag: true, auth: rescueToken);
    final state = Map<String, dynamic>.from(first.body);
    final grant = state['grants']?[signer.uid];
    if (grant is! List) {
      throw StateError(
        'The recovery code or device grant is no longer current.',
      );
    }
    final old = await LedgerKeys.open(
      signer,
      _code!,
      grant,
      pinned: await _pinnedRoster(),
    );
    final head = _tip(state['head']);
    // Verify the signed history named by this conditional membership write.
    // Recovery temporarily reads using its own grant. Neither signer may
    // promote a replacement over a head different from the verified one.
    final previousToken = _token;
    try {
      _keys = old;
      _token = rescueToken ?? previousToken;
      final observed = await _pullLedger();
      if (observed.hash != head.hash ||
          _keys!.roster.digest != old.roster.digest) {
        throw StateError('The vault changed. Sync and retry.');
      }
    } finally {
      _token = previousToken;
    }
    final op = action ?? (add != null ? 'add' : 'remove');
    final keys = await LedgerKeys.change(
      _code!,
      old.roster.chain,
      signer,
      op,
      add ?? remove ?? '',
      replacementRecovery ?? old.roster.recovery,
      [...old.epochs, if (op != 'add') randomId(32)],
      head.n,
      head.hash,
    );
    // Membership, the recovery grant and every surviving device's epoch
    // envelope change under one ETag. The head inside the same object binds
    // the exact last commit accepted from a removed signer.
    state.addAll({
      'rev': keys.roster.version,
      'digest': keys.roster.digest,
      'grants': await keys.grants(),
      'rescue': keys.roster.recoveryUid,
    });
    final result = await _request(
      'PUT',
      _url('control', rescueToken),
      match: first.tag,
      body: state,
    );
    if (result.status == 412) {
      throw StateError('Another device changed this vault. Sync and retry.');
    }
    _keys = null;
    await _loadKeys(device);
    await _pullLedger();
  }

  Future<List?> _pinnedRoster() async {
    final row = await vault.db.getOptional(
      'SELECT rev,digest FROM sync_meta WHERE rev IS NOT NULL',
    );
    return row == null ? null : [row['rev'], row['digest']];
  }

  Future<void> replaceRecovery() => _exclusive(() async {
    await _converge();
    await _changeLedger(
      action: 'replace-recovery',
      replacementRecovery: await _stageRecovery(),
    );
    await _finishRecovery();
  });

  // Keep the new code in sealed storage before the conditional network
  // change. On restart an already-admitted device resumes without needing
  // the now-invalid previous code or a previous device.
  Future<String> _stageRecovery() async {
    final seed = randomId(32), recovery = await _recoveryDevice(seed);
    await _keep('.recovery-stage', _recoveryText(_code!, seed));
    return recovery.admission;
  }

  Future<void> _finishRecovery() async {
    final staged = await _secret('.recovery-stage');
    if (staged == null) return;
    await _keep('.recovery-display', staged);
    await _drop('.recovery-stage');
  }

  Future<String> recoverProtected(String code) => _exclusive(() async {
    if (await pairingCode() != null) {
      throw StateError('Recover into an unpaired vault.');
    }
    if (!code.startsWith('KR3.') || code.length > 2048) {
      throw const FormatException('Enter a protected vault recovery code.');
    }
    final p = _unwrap(code) as List;
    if (p.length != 2 || !_address.hasMatch(p[0]) || !validSecret(p[1])) {
      throw const FormatException('Invalid recovery code.');
    }
    await _sameHistory(p[0]);
    final device = await _identity(),
        account = await _account(p[1], register: false);
    final recovery = await SyncDevice.open(account['localId'], p[1]);
    return _tentative(p[0], () async {
      final saved = await _secret('.recovery-stage');
      var resumed = false;
      if (saved != null) {
        final stage = _unwrap(saved) as List;
        if (stage[0] != _code) {
          throw StateError('Finish the pending recovery for the other vault.');
        }
        try {
          await _loadKeys(device);
          final active = await _account(stage[1], register: false);
          if (_keys!.roster.recoveryUid == active['localId']) {
            await _pullLedger();
            resumed = true;
          }
        } on StateError {
          /* A previous attempt can have stopped before its conditional write. */
        }
      }
      if (!resumed) {
        // Confirm possession and a current signed recovery grant before
        // journaling a replacement. An obsolete code must leave this fresh
        // profile free to recover the correct vault.
        await _loadKeys(recovery, token: account['idToken']);
        await _changeLedger(
          action: 'recover',
          add: device.admission,
          rescueDevice: recovery,
          rescueToken: account['idToken'],
          replacementRecovery: await _stageRecovery(),
        );
      }
      await vault.db.execute('UPDATE sync_meta SET paired=1');
      await _finishRecovery();
      return _code!;
    });
  });

  Future<String?> _ledgerLease(String id, String? release) async {
    final keys = _keys!, d = await _identity(), version = keys.roster.version;
    // A reservation outlives a membership edit. Its opaque slot stays stable so
    // two members cannot independently pay for the same outstanding work.
    final alias = wire64(deriveKey(keys.epochs.first, 'reflection/$id')),
        path = 'leases/$alias',
        binding = ['lease', _code, alias];
    final prior = await _get(path, etag: true);
    if (_timeUncertain) {
      throw StateError(
        'The server and device clocks disagree. Reflection remains pending.',
      );
    }
    final now = _trustedNow();
    if (prior.body != null) {
      final packet = prior.body as Map,
          uid = packet['by'] as String,
          rev = packet['rev'];
      final then = keys.roster.upTo(rev), owner = then.members[uid];
      if (owner == null) {
        throw StateError(
          'The existing reservation has a different membership.',
        );
      }
      await verifyRecord(admissionFields(owner)[2], [
        ...binding,
        rev,
        packet['box'],
      ], packet['sig']);
      final value =
          await openField(
                keys.key(then.generation, 'leases'),
                binding,
                packet['box'],
              )
              as List;
      if (release == null
          ? value[1] > now
          : release != value[0] || uid != d.uid) {
        return null;
      }
    } else if (release != null) {
      return null;
    }
    // Release is conditional on the writer and nonce. A delayed completion
    // cannot release a replacement writer's lease after its own one expired.
    final token = release ?? randomId();
    final box = await sealField(
      keys.key(keys.roster.generation, 'leases'),
      binding,
      [token, release == null ? now + 600000 : 0],
    );
    final sig = await signRecord(d, [...binding, version, box]);
    final saved = await _request(
      'PUT',
      _url(path),
      match: prior.tag,
      body: {'by': d.uid, 'rev': version, 'box': box, 'sig': sig},
    );
    return saved.status == 412 ? null : token;
  }

  Future<void> _forgetLedger() async {
    await _tables();
    for (final suffix in VaultSync._pairingSecrets) {
      await _drop(suffix);
    }
    await vault.db.writeTransaction((tx) async {
      await tx.executeMultiple('''
        DELETE FROM ledger_witness;
        DELETE FROM ledger_objects;
        DELETE FROM ledger_publications;
        DELETE FROM sync_rows WHERE gone=1;
        UPDATE sync_rows SET dirty=1;''');
      await tx.execute(
        'UPDATE sync_meta SET paired=0,epoch=NULL,rev=NULL,digest=NULL,seed=?',
        [randomId(32)],
      );
    });
    _keys = null;
    _device = null;
    _code = _token = _uid = null;
    _status.value = null;
  }

  Future<void> _retireLedger() async {
    final device = await _identity();
    if (await _secret('.retiring') == _code) {
      try {
        if ((await _get('retired')).body == true) {
          await _forgetLedger();
          return;
        }
      } on StateError {
        /* A live vault can keep this marker private. */
      }
    }
    final tip = await _pullLedger();
    if (!_keys!.roster.members.containsKey(device.uid)) {
      throw StateError('Only an admitted device can retire the vault.');
    }
    await _keep('.retiring', _code!);
    // Rules compare the exact reviewed head and roster *during* replacement.
    // An ETag on the root would require downloading every vault blob first.
    await _request(
      'PUT',
      _url(''),
      body: {
        'retired': true,
        'finalHead': tip.hash,
        'finalRev': _keys!.roster.version,
      },
    );
    await _forgetLedger();
  }
}
