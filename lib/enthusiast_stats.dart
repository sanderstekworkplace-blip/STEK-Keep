import 'dart:convert';
import 'dart:math';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'appearance.dart';
import 'request_stats.dart';
import 'vault.dart';

// request_stats.dart owns the rate calculation. The chart plots individual
// replies in completion order. Each summary divides the sum of readable
// tokens by the sum of elapsed time, so a long stall carries its full weight.
// Token estimates are labeled. These measurements belong to this device.
class EnthusiastStats extends StatelessWidget {
  final Vault vault;
  const EnthusiastStats(this.vault, {super.key});

  @override
  Widget build(BuildContext context) => ReadingPage(
    appBar: PageBar(title: const Text('Enthusiast stats')),
    body: watchData(
      vault.db.watch(
        requestStatsProviders,
        triggerOnTables: const ['request_stats'],
      ),
      (providers) {
        if (providers.isEmpty) {
          return const Center(
            child: Text('Send a message to see the first request.'),
          );
        }
        final names = [
          for (final row in providers)
            (row['name'] ?? row['provider']) as String,
        ];
        // Two accounts can advertise the same display name. Disambiguate the
        // labels only on collision and keep tab identity tied to the stored
        // provider ID.
        final seen = <String>{};
        final duplicateNames = {
          for (final name in names)
            if (!seen.add(name)) name,
        };
        String label(int index) {
          final id = providers[index]['provider'];
          final name = names[index];
          return duplicateNames.contains(name) ? '$name ($id)' : name;
        }

        return DefaultTabController(
          length: providers.length,
          child: Column(
            children: [
              TabBar(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [
                  for (var i = 0; i < providers.length; i++)
                    Tab(text: label(i)),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    for (final row in providers)
                      _ProviderStats(
                        vault,
                        row['provider'] as String,
                        key: ValueKey(row['provider']),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

class _ProviderStats extends StatelessWidget {
  final Vault vault;
  final String provider;
  const _ProviderStats(this.vault, this.provider, {super.key});

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    Widget copy(String label, String value) =>
        actionIcon('Copy $label', Icons.copy_outlined, () async {
          try {
            await Clipboard.setData(ClipboardData(text: value));
            if (context.mounted) notify(context, 'Copied $label');
          } catch (e) {
            if (context.mounted) notify(context, e);
          }
        }, size: 17);
    Widget meter(
      String label,
      num? rate,
      int? elapsedUs,
      int estimates,
      String sample,
    ) {
      final value = rate == null
          ? '—'
          : '${estimates > 0 ? '≈ ' : ''}${rate.toStringAsFixed(1)}';
      final time = Duration(microseconds: elapsedUs ?? 0);
      final wait = time.inMinutes > 0
          ? '${time.inMinutes}m ${time.inSeconds % 60}s'
          : '${(time.inMilliseconds / 1000).toStringAsFixed(1)}s';
      final coverage = '$sample · $wait total · $estimates estimated';
      return Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text(label, style: technical)),
                  copy(
                    '$label throughput',
                    rate == null ? 'No measured replies' : '$value tok/min',
                  ),
                ],
              ),
              Text(
                value,
                style: technical.copyWith(
                  fontSize: 30,
                  color: accent,
                  height: 1.1,
                ),
              ),
              const Text('readable tok/min', style: technical),
              Row(
                children: [
                  Expanded(child: Text(coverage, style: technical)),
                  copy('$label sample', coverage),
                ],
              ),
            ],
          ),
        ),
      );
    }

    Widget section(String title, Map<String, dynamic> fields) => formSection(
      [
        Text(title, style: technical.copyWith(color: accent)),
        Card(
          child: Column(
            children: ListTile.divideTiles(
              color: edge,
              tiles: [
                for (final entry in fields.entries)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: 14,
                      end: 4,
                    ),
                    child: Row(
                      children: [
                        Expanded(child: Text(entry.key)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${entry.value ?? '—'}',
                            textAlign: TextAlign.end,
                            style: technical.copyWith(
                              color: entry.value == null ? muted : paper,
                            ),
                          ),
                        ),
                        copy(entry.key, '${entry.value ?? 'Unavailable'}'),
                      ],
                    ),
                  ),
              ],
            ).toList(),
          ),
        ),
      ],
      spacing: 4,
      align: CrossAxisAlignment.stretch,
    );
    return watchData(
      vault.db.watch(
        requestStatsQuery,
        parameters: [provider],
        triggerOnTables: const ['request_stats'],
      ),
      (rows) {
        final row = rows.single;
        final rates = (jsonDecode(row['rates']) as List).cast<num>();
        final n = rates.length;
        final peak = rates.fold<num>(1, max);
        final last = row['detail'] == null
            ? null
            : jsonDecode(row['detail']) as Map<String, dynamic>;
        final cards = [
          meter(
            'Current block',
            row['blockRate'],
            row['blockElapsed'],
            row['blockEstimates'],
            '$n / 30 replies',
          ),
          meter(
            'Lifetime',
            row['lifetimeRate'],
            row['elapsed'],
            (row['estimates'] as num).toInt(),
            '${row['replies']} ${row['replies'] == 1 ? 'reply' : 'replies'}',
          ),
        ];
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            LayoutBuilder(
              builder: (_, box) => box.maxWidth >= 520
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: cards.first),
                        const SizedBox(width: 8),
                        Expanded(child: cards.last),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: cards,
                    ),
            ),
            if (n > 0) ...[
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Reply throughput · oldest first',
                      style: technical,
                    ),
                  ),
                  copy(
                    'block rates',
                    '${rates.map((v) => v.toStringAsFixed(1)).join(', ')} tok/min',
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Semantics(
                  label: 'Throughput in reply order for the current block',
                  child: SizedBox(
                    height: 36,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        for (var i = 0; i < 30; i++)
                          Expanded(
                            child: Container(
                              margin: const EdgeInsets.symmetric(horizontal: 1),
                              height: i < n
                                  ? max(2.0, 36 * rates[i] / peak)
                                  : 1,
                              color: i < n ? accent : edge,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12, horizontal: 6),
              child: Text(
                'Readable reply tokens divided by total time from Send to saved reply, including queueing and pauses. ≈ includes estimates from the delivered text.',
                style: technical,
              ),
            ),
            section('Request totals', {
              'Requests': row['requests'],
              'Failed': row['failed'],
              'Cancelled': row['cancelled'],
            }),
            const SizedBox(height: 16),
            if (last == null)
              const Text(
                'Send a message to see the first request.',
                style: technical,
              )
            else
              for (final part in last.entries) ...[
                section(part.key, part.value as Map<String, dynamic>),
                const SizedBox(height: 16),
              ],
          ],
        );
      },
    );
  }
}
