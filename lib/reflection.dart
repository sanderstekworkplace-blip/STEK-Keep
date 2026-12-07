part of 'conversation.dart';

typedef ReflectionOutput = ({String? diary, List<String> memories});

// Equal endpoints remove the preference for a time of day; a window may span
// midnight. Shared by away-time writing and the room's thought bubbles.
bool inQuietHours(DateTime time, int start, int end) {
  final minute = time.hour * 60 + time.minute;
  return start == end ||
      (start < end
          ? minute >= start && minute < end
          : minute >= start || minute < end);
}

ReflectionOutput decodeReflection(String text, List<String> fields) {
  const fence = '```';
  // Some endpoints wrap their complete JSON object in a single Markdown fence.
  // Strip only that envelope. Any trailing commentary or partial JSON still fails.
  final lines = text.trim().split('\n');
  if (lines.length > 2 &&
      {fence, '${fence}json'}.contains(lines.first.trimRight()) &&
      lines.last == fence) {
    text = lines.sublist(1, lines.length - 1).join('\n');
  }
  final data = jsonDecode(text);
  if (data is! Map ||
      data.length != fields.length ||
      !fields.every(data.containsKey)) {
    throw const FormatException(
      'The Director response must contain exactly the requested outputs.',
    );
  }
  final diary = data['diary'], learn = data['learn'];
  if (fields.contains('diary') && (diary is! String || diary.trim().isEmpty)) {
    throw const FormatException(
      'The Director returned an empty or invalid diary.',
    );
  }
  if (fields.contains('learn') &&
      (learn is! List || learn.any((v) => v is! String || v.trim().isEmpty))) {
    throw const FormatException(
      'Expected an array of memory strings or an empty array.',
    );
  }
  return (
    diary: diary as String?,
    memories: (learn as List? ?? []).cast<String>(),
  );
}

// The Actor and Director share account admission and evidence collection.
// Only the Director's transaction is allowed to advance reflection coverage.
// Director is a separate at-rest interpretation of completed exchanges, not
// hidden work embedded in an Actor answer. Per-output coverage is the durable
// schedule: diary and learning can be enabled independently and may owe different
// portions of the same history. A daily 'last run' flag cannot encode those gaps.
// Automatic work is intentionally opportunistic while Keep is open/resumed; do
// not quietly introduce a requirement to wake a terminated app or spend at an
// exact hour. See DISPOSITION.md and the live branch-change trial in VERIFICATION.md.
extension DailyReflection on Conversation {
  // Resume and the foreground timer can request away writing together. Share the
  // entire pass, including its per-Figure spending decisions, and release it
  // after failure so a later wake can retry.
  Future<void> runAwayWriting(VaultSync sync) =>
      _away ??= drained(() => _writeWhenAway(sync)).whenComplete(() {
        _away = null;
      });
  Future<void> _writeWhenAway(VaultSync sync) async {
    final device = await writingDevice;
    final now = DateTime.now(), day = now.toIso8601String().split('T').first;
    final rows = await vault.db.getAll(
      "SELECT w.*,m.id AS head,m.created FROM writing w JOIN figures f ON f.id=w.id JOIN messages m ON m.id=f.head WHERE w.writer=? AND f.scenarioTitle IS NULL AND m.role='assistant' AND (w.diary=1 OR w.learn=1) AND NOT EXISTS (SELECT 1 FROM coverage c WHERE c.figure=w.id AND c.day=?)",
      [device, day],
    );
    // A vault with no eligible writer needs no quiet-hours lookup on each wake.
    if (rows.isEmpty) return;
    final prefs = {
      for (final r in await vault.db.getAll(
        "SELECT key,value FROM preferences WHERE key IN ('room.option.quietStart','room.option.quietEnd')",
      ))
        r['key']: int.tryParse(r['value']),
    };
    final start = prefs['room.option.quietStart'] ?? 1320,
        end = prefs['room.option.quietEnd'] ?? 480;
    // Prefer the quiet window and catch up only on material already idle
    // when the last window opened (including windows spanning midnight).
    final quiet = inQuietHours(now, start, end);
    var lastQuiet = DateTime(now.year, now.month, now.day, 0, start);
    if (now.isBefore(lastQuiet)) {
      lastQuiet = DateTime(now.year, now.month, now.day - 1, 0, start);
    }
    Object? failure;
    for (final row in rows) {
      final id = row['id'] as String,
          last = DateTime.fromMicrosecondsSinceEpoch(row['created']);
      if (pendingReplies.isNotEmpty ||
          now.difference(last) < const Duration(minutes: 10) ||
          (!quiet && last.isAfter(lastQuiet)) ||
          now.isBefore(_retryAfter[id] ?? DateTime(0)) ||
          (await vault.directorFor(id)).model.isEmpty) {
        continue;
      }
      try {
        await reflect(id, sync, automatic: true);
        _retryAfter.remove(id);
      } catch (e) {
        _retryAfter[id] = now.add(const Duration(hours: 1));
        failure ??= e;
      }
    }
    if (failure != null) throw failure;
  }

  void cancelReflection(String id) => _reflections[id]?.cancel();

  Future<String> reflect(
    String id,
    VaultSync sync, {
    bool automatic = false,
    bool memoryOnly = false,
  }) => drained(() async {
    if (_reflections.containsKey(id)) return 'Reflection is already running.';
    final flight = _reflections[id] = _Flight(
      automatic ? Priority.maintenance : Priority.requested,
    );
    _reflectionChanged();
    String? lease;
    try {
      final f = await vault.figure(id);
      final route = await vault.directorFor(id);
      if (route.model.isEmpty) {
        throw StateError('Choose a Director model in Models & providers.');
      }
      final settings = await vault.db.getOptional(
        'SELECT * FROM writing WHERE id=?',
        [id],
      );
      final device = await writingDevice;
      if (automatic && settings?['writer'] != device) {
        return 'Assigned to another device.';
      }
      final diary =
          !memoryOnly &&
          (settings?['diary'] == 1 || !automatic && settings?['learn'] != 1);
      final learn = memoryOnly || settings?['learn'] == 1;
      final history = await includedHistory(
        vault,
        id,
        await vault.history(id, f.head),
      );
      final done = {
        for (final r in await vault.db.getAll(
          'SELECT id FROM coverage WHERE figure=?',
          [id],
        ))
          r['id'],
      };
      final day = DateTime.now().toIso8601String().split('T').first;
      final pairs = [
        for (var i = 1; i < history.length; i++)
          if (history[i].role == 'assistant' &&
              history[i - 1].role == 'user' &&
              history[i].parent == history[i - 1].id)
            (
              owner: history[i - 1],
              reply: history[i],
              owed: [
                if (diary && !done.contains('${history[i].id}-diary')) 'diary',
                if (learn && !done.contains('${history[i].id}-learn')) 'learn',
              ],
            ),
      ];
      // A single head or daily timestamp cannot say which output saw which
      // exchange. Start at the oldest outstanding gap and keep the requested output
      // set constant for the whole call. An empty memories array can still
      // account for those source IDs.
      final start = pairs.indexWhere((p) => p.owed.isNotEmpty);
      if (start < 0) return 'No outstanding exchanges.';
      final outputs = pairs[start].owed;
      final group = pairs
          .skip(start)
          .takeWhile((p) => listEquals(p.owed, outputs));
      final documents = await vault.attachmentContextFor(f, [
        for (final p in group) ...[p.owner, p.reply],
      ]);
      final account = await ProviderAccount.forRoute(route);
      final limit = account.capacity(route) - route.budget;
      final identity = figureIdentity(f, actor: false);
      final directive = [
        'Reflect privately on the supplied exchanges. Return one JSON object with this exact shape: '
            '${jsonEncode({if (outputs.contains('diary')) 'diary': 'your entry', if (outputs.contains('learn')) 'learn': <String>[]})}.',
        if (outputs.contains('diary'))
          'diary: a nonempty first-person diary entry. Distinguish impressions from events.',
        if (outputs.contains('learn'))
          'learn: an array of short memory strings with accurate speaker attribution. Return an empty array when nothing merits remembering.',
      ].join('\n\n');
      final source = <String>[], exchanges = <String>[];
      final passages = <String>[];
      var used = estimateTokens(_sourcePrompt(identity, '', directive));
      for (final pair in group) {
        final passage = attributedText(f, [
          pair.owner,
          pair.reply,
        ], documents: documents);
        final cost =
            (utf8Length(passage + (passages.isEmpty ? '' : '\n\n')) / 3).ceil();
        if (used + cost > limit) {
          if (source.isEmpty) {
            throw StateError(
              'Exchange ${pair.reply.id} needs about ${used + cost} input tokens. The Director model allows $limit after reserving ${route.budget} for reasoning and output.',
            );
          }
          break;
        }
        passages.add(passage);
        source.addAll([pair.owner.id, pair.reply.id]);
        exchanges.add(pair.reply.id);
        used += cost;
      }
      lease = await sync.writingLease(id);
      if (lease == null) return 'Another device is reflecting.';
      final deadline = DateTime.now().add(const Duration(minutes: 9));
      final ids = jsonEncode(source),
          exchangeIds = jsonEncode(exchanges),
          outputNames = jsonEncode(outputs);
      Future<void> check(SqliteReadContext tx) async {
        if (flight.cancelled ||
            lease != 'local' && !DateTime.now().isBefore(deadline)) {
          throw StateError('Reflection cancelled or reservation expired.');
        }
        final live = await tx.getOptional(
          'SELECT f.head,w.* FROM figures f LEFT JOIN writing w ON w.id=f.id WHERE f.id=?',
          [id],
        );
        if (live?['head'] != f.head ||
            (automatic &&
                (live?['writer'] != device ||
                    outputs.any((o) => live?[o] != 1)))) {
          throw StateError('The branch or writing assignment changed.');
        }
        if (await tx.getOptional(
              '''SELECT 1 FROM omissions WHERE figure=? AND id IN (SELECT value FROM json_each(?))
             UNION ALL
             SELECT 1 FROM coverage WHERE figure=? AND ((exchange IN (SELECT value FROM json_each(?))
               AND output IN (SELECT value FROM json_each(?))) OR (? AND day=?)) LIMIT 1''',
              [id, ids, id, exchangeIds, outputNames, automatic ? 1 : 0, day],
            ) !=
            null) {
          throw StateError('The selected sources or their coverage changed.');
        }
      }

      final result = await infer(
        f,
        'Daily reflection',
        _sourcePrompt(identity, passages.join('\n\n'), directive),
        // The quoted exchanges are stable across diary and memory requests.
        // Only the Director task following the quotes may change independently.
        sourceBoundary: 1,
        account: account,
        selected: route,
        // A queue wait can outlive the selected branch or the hosted lease.
        beforeDispatch: () => check(vault.db),
        inputTokens: used,
      );
      try {
        // Earlier away-time writing recorded a day before inference succeeded.
        // Parse, revalidate ownership and branch, then commit the output and
        // its coverage in one SQLite transaction. Losing a lease or cancelling
        // leaves that interval available.
        final output = decodeReflection(result.visible!, outputs);
        await vault.db.writeTransaction((tx) async {
          await check(tx);
          if (output.diary != null) {
            await tx.execute(
              'INSERT INTO diaries(id,figure,body,created,sources) VALUES(?,?,?,?,?)',
              [
                randomId(),
                id,
                output.diary,
                DateTime.now().millisecondsSinceEpoch,
                ids,
              ],
            );
          }
          // Director output adds interpretations. Coverage consolidates work
          // by exchange without editing, retiring or deleting owner pins.
          for (final body in output.memories) {
            await tx.execute(
              "INSERT INTO memories(id,figure,kind,body,pinned,sources) VALUES(?,?,'Figure interpretation',?,0,?)",
              [randomId(), id, body, ids],
            );
          }
          await tx.execute(
            '''INSERT INTO coverage(id,figure,exchange,output,day)
               SELECT e.value||'-'||o.value,?,e.value,o.value,?
               FROM json_each(?) e CROSS JOIN json_each(?) o''',
            [id, day, exchangeIds, outputNames],
          );
        });
      } catch (e) {
        result.error = e.toString();
        rethrow;
      }
      // A context limit can split one owed group across requests. Report
      // remaining work from the number actually committed, including later
      // groups with different requested outputs.
      final more = pairs
          .skip(start + exchanges.length)
          .any((p) => p.owed.isNotEmpty);
      return 'Covered through ${exchanges.last}. ${more ? "More exchanges remain." : "Up to date."}';
    } finally {
      try {
        if (lease != null && lease != 'local') {
          await sync.writingLease(id, release: lease);
        }
      } finally {
        _reflections.remove(id);
        _reflectionChanged();
      }
    }
  });
}
