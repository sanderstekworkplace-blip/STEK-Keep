import 'dart:convert';
import 'package:sqlite_async/sqlite_async.dart';

Future<void> openRequestStats(SqliteDatabase db) => db.writeTransaction((
  tx,
) async {
  // Rate-only rows cannot recover either readable output or elapsed time.
  // This table belongs only to local diagnostics. Reset it once per vault.
  if (await tx.getOptional(
        "SELECT 1 FROM pragma_table_info('request_stats') WHERE name='rate'",
      ) !=
      null) {
    await tx.execute('DROP TABLE request_stats');
  }
  await tx.executeMultiple('''
        CREATE TABLE IF NOT EXISTS request_stats(
          id INTEGER PRIMARY KEY, provider TEXT NOT NULL, outcome TEXT NOT NULL,
          readable_tokens INTEGER, elapsed_us INTEGER NOT NULL, estimated INTEGER NOT NULL,
          detail TEXT
        );
        CREATE INDEX IF NOT EXISTS stats_provider ON request_stats(provider);
        CREATE INDEX IF NOT EXISTS stats_receipts ON request_stats(provider) WHERE detail IS NOT NULL;
      ''');
});

// Only the newest detail per provider is retained. Replace it in the same
// transaction as the sample so a failed insert cannot erase the previous receipt
// or make that provider's tab disappear.
Future<void> saveRequestStats(
  SqliteDatabase db,
  String provider,
  String outcome,
  int? readableTokens,
  int elapsedUs,
  bool estimated,
  Map<String, Object?> fields,
) => db.writeTransaction((tx) async {
  await tx.execute(
    'UPDATE request_stats SET detail=NULL WHERE provider=? AND detail IS NOT NULL',
    [provider],
  );
  await tx.execute(
    'INSERT INTO request_stats(provider,outcome,readable_tokens,elapsed_us,estimated,detail) VALUES(?,?,?,?,?,?)',
    [
      provider,
      outcome,
      readableTokens,
      elapsedUs,
      estimated ? 1 : 0,
      jsonEncode(fields),
    ],
  );
});

// Keep tabs in first-use order when new measurements arrive.
const requestStatsProviders = r'''
SELECT s.provider, json_extract(s.detail,'$."Last finished request"."Provider"') AS name
FROM request_stats AS s WHERE s.detail IS NOT NULL
ORDER BY (SELECT min(id) FROM request_stats WHERE provider=s.provider)
''';

// Sum tokens and elapsed time before dividing. A 30-second stall in one
// reply must count just as much as 30 seconds spread over several replies.
const requestStatsQuery = '''
WITH totals AS (
  SELECT count(*) AS requests, count(readable_tokens) AS replies, total(estimated) AS estimates,
    total(readable_tokens) AS tokens, sum(elapsed_us) FILTER (WHERE readable_tokens IS NOT NULL) AS elapsed,
    count(*) FILTER (WHERE outcome='Failed') AS failed,
    count(*) FILTER (WHERE outcome='Cancelled') AS cancelled
  FROM request_stats WHERE provider=?1
), block AS (
  SELECT id,readable_tokens,elapsed_us,estimated FROM request_stats
  WHERE provider=?1 AND readable_tokens IS NOT NULL ORDER BY id DESC
  LIMIT (SELECT CASE WHEN replies=0 THEN 0 ELSE 1+(replies-1)%30 END FROM totals)
)
SELECT totals.*, tokens*60000000.0/elapsed AS lifetimeRate,
  (SELECT total(readable_tokens)*60000000.0/sum(elapsed_us) FROM block) AS blockRate,
  (SELECT sum(elapsed_us) FROM block) AS blockElapsed,
  (SELECT json_group_array(readable_tokens*60000000.0/elapsed_us ORDER BY id) FROM block) AS rates,
  (SELECT count(*) FROM block WHERE estimated=1) AS blockEstimates,
  (SELECT detail FROM request_stats WHERE provider=?1 AND detail IS NOT NULL) AS detail
FROM totals
''';
