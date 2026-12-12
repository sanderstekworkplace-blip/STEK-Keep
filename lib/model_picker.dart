import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'providers.dart';
import 'vault.dart';
import 'appearance.dart';
import 'keep_menu.dart';
import 'figure_file.dart' show saveExport;

const _configurationType = XTypeGroup(
  label: 'Provider configuration (*.json)',
  extensions: ['json'],
  mimeTypes: ['application/json'],
);
const _templateType = XTypeGroup(
  label: 'Research template (*.txt)',
  extensions: ['txt'],
  mimeTypes: ['text/plain'],
);

Future<void> _export(String name, String body, XTypeGroup type) =>
    saveExport(Uint8List.fromList(utf8.encode(body)), name, type);

const _pretty = JsonEncoder.withIndent('  ');

// Trimmed lines without blanks or repeats, in first-seen order.
String distinctLines(String text) => const LineSplitter()
    .convert(text)
    .map((s) => s.trim())
    .where((s) => s.isNotEmpty)
    .toSet()
    .join('\n');

Future<void> openProviders(BuildContext context, Vault vault) =>
    dialog<void>(context, (_) => ProvidersDialog(vault), name: 'providers');

class ProvidersDialog extends StatefulWidget {
  final Vault vault;
  const ProvidersDialog(this.vault, {super.key});
  @override
  State<ProvidersDialog> createState() => _ProvidersState();
}

class _ProvidersState extends State<ProvidersDialog>
    with PageOperation<ProvidersDialog> {
  late var accounts = load();
  Future<
    ({List<ProviderAccount> providers, List<Map<String, dynamic>> missing})
  >
  load() async {
    final (providers, rows) = await (ProviderAccount.all(), selections).wait;
    final available = providers.map((a) => a.config.ref).toSet();
    return (
      providers: providers,
      missing: [
        for (final row in rows)
          if (!available.contains(row['endpoint'])) row,
      ],
    );
  }

  void refresh() {
    if (mounted) {
      setState(() {
        accounts = load();
      });
    }
  }

  Future<void> edit(ProviderConfig? draft, {ProviderAccount? existing}) async {
    existing ??= (await accounts).providers
        .where((a) => a.config.id == draft?.id)
        .firstOrNull;
    if (!mounted) return;
    final saved = await dialog<bool>(
      context,
      (_) => _ProviderEditor(draft, existing),
    );
    if (saved == true) refresh();
  }

  Future<void> import() async {
    final file = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(
          label: 'Provider JSON',
          extensions: ['json'],
          mimeTypes: ['application/json', 'text/plain'],
        ),
      ],
    );
    if (file == null) return;
    if (await file.length() > 262144) {
      throw const FormatException('Choose a provider JSON file under 256 KiB.');
    }
    await edit(ProviderConfig.parse(await file.readAsString()));
  }

  Future<void> remove(ProviderAccount a) async {
    final yes = await confirm(
      context,
      'Remove ${a.config.name}?',
      action: 'Remove',
      detail:
          'Deletes this device’s connection and credential. Figures keep their model selections for reassignment.',
    );
    if (yes) {
      await ProviderAccount.store(a.config.id, null);
      refresh();
    }
  }

  late final selections = widget.vault.db.getAll(
    """SELECT COALESCE(f.name,'Every Figure') || ' · ' || r.role AS label,r.endpoint,r.model,r.pin FROM (SELECT id,endpoint,model,pin,'Actor' role FROM routes UNION ALL SELECT id,endpoint,model,pin,'Director' FROM directors UNION ALL SELECT id,endpoint,model,pin,'Soul' FROM souls) r LEFT JOIN figures f ON r.id=f.id WHERE r.model IS NOT NULL ORDER BY label""",
  );
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Providers'),
    content: SizedBox(
      width: 540,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            actionRow(
              'Import Provider Configuration',
              task('Importing provider', import),
              icon: Icons.file_open_outlined,
            ),
            actionRow(
              'Export Provider Template',
              task(
                'Exporting provider template',
                () async => _export(
                  'Keep-provider-research-v2.txt',
                  await rootBundle.loadString('assets/provider-research.txt'),
                  _templateType,
                ),
              ),
              icon: Icons.download_outlined,
              detail: 'Give the file and a provider name to a web-enabled AI.',
            ),
            actionRow(
              'Add custom endpoint',
              task('Adding provider', () => edit(null)),
              icon: Icons.add,
            ),
            FutureBuilder(
              future: accounts,
              builder: (c, s) => Column(
                children: [
                  if (s.hasError) Text(s.error.toString()),
                  for (final a in s.data?.providers ?? <ProviderAccount>[])
                    actionRow(
                      a.config.name,
                      task(
                        'Editing provider',
                        () => edit(a.config, existing: a),
                      ),
                      detail: [
                        a.config.endpoint.host,
                        if (a.permissiveHosts case final only?)
                          'permissive hosts: ${only.join(', ')}'
                        else if (a.permissive)
                          'permissive',
                      ].join(' · '),
                      trailing: KeepMenu(
                        key: ValueKey(a.config.id),
                        tooltip: MaterialLocalizations.of(
                          context,
                        ).showMenuTooltip,
                        icon: const Icon(Icons.more_vert),
                        enabled: !busy,
                        sections: [
                          [
                            KeepMenuAction(
                              'Export',
                              Icons.file_download_outlined,
                              task(
                                'Export',
                                () => _export(
                                  '${a.config.id}.keep-provider.json',
                                  _pretty.convert(a.config.json),
                                  _configurationType,
                                ),
                              ),
                            ),
                            KeepMenuAction(
                              'Remove',
                              Icons.delete_outline,
                              task('Remove', () => remove(a)),
                            ),
                          ],
                        ],
                      ),
                    ),
                  for (final row
                      in s.data?.missing ?? const <Map<String, dynamic>>[])
                    actionRow(
                      row['label'],
                      null,
                      icon: Icons.link_off,
                      detail: [
                        'Reassign ${row['model']}',
                        if (row['pin'] != '') row['pin'],
                      ].join(' · '),
                    ),
                ],
              ),
            ),
            if (problem != null) problemText(context, problem!),
          ],
        ),
      ),
    ),
    actions: [dialogButton(context, 'Done')],
  );
}

class _ProviderEditor extends StatefulWidget {
  final ProviderConfig? draft;
  final ProviderAccount? previous;
  const _ProviderEditor(this.draft, this.previous);
  @override
  State<_ProviderEditor> createState() => _ProviderEditorState();
}

// Provider imports are configurations to review, not installed accounts.
// Their ID can remain unchanged while the actual destination changes.
// Preserve credential reuse only for the same reviewed destination/auth
// contract; export and import must never treat a secret as part of the
// reusable research template. The 3.0.17 live export/import verified that
// changing the destination required re-entry and Cancel preserved the original.
class _ProviderEditorState extends State<_ProviderEditor>
    with PageOperation<_ProviderEditor> {
  late var config = widget.draft;
  late final values = <String, String>{
    'name': '',
    'url': '',
    'key': '',
    'context': widget.previous?.context?.toString() ?? '',
    'parallel': widget.previous?.parallel?.toString() ?? '',
  };
  int planRevision = 0;
  bool bearer = true;
  // The owner's own knowledge, saved with the account. Keep does not detect it.
  late bool permissive = widget.previous?.permissive ?? false;
  late final hosts = {...?widget.previous?.hosts};

  Widget field(
    String label,
    String key, {
    bool secret = false,
    bool numeric = false,
    String? hint,
  }) => TextFormField(
    key: ValueKey((
      key,
      numeric ? planRevision : 0,
      secret ? config?.destinations : null,
      secret ? config?.json['auth'] : null,
    )),
    initialValue: values[key],
    onChanged: (v) => values[key] = v,
    obscureText: secret,
    enableSuggestions: !secret,
    autocorrect: false,
    enableIMEPersonalizedLearning: !secret,
    keyboardType: numeric ? TextInputType.number : null,
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      floatingLabelBehavior: FloatingLabelBehavior.always,
    ),
  );
  // An imported definition may retain the provider ID but send discovery or
  // chat to a different host. Reusing a stored bearer requires the same destinations.
  bool get canKeepKey =>
      config != null &&
      widget.previous?.config.destinations == config!.destinations &&
      widget.previous!.config.json['auth'] == config!.json['auth'] &&
      widget.previous!.config.needsCredential;
  Future<void> jsonEditor() async {
    final changed = await editText(
      context,
      'Edit configuration',
      _pretty.convert(config!.json),
      (source) {
        final p = ProviderConfig.parse(source);
        if (p.id != config!.id) {
          throw const FormatException('Keep the provider ID when editing.');
        }
        return p;
      },
      action: 'Review',
      identifier: null,
      style: technical,
      minLines: 6,
      maxLines: 18,
      width: 550,
    );
    if (changed != null && mounted) {
      setState(() {
        if (config!.destinations != changed.destinations ||
            config!.json['auth'] != changed.json['auth']) {
          values['key'] = '';
        }
        config = changed;
      });
    }
  }

  Future<void> save() => attempt(() async {
    var p = config;
    if (p == null) {
      final endpoint = checkedEndpoint(values['url']!.trim());
      final id = values['name']!.trim().toLowerCase().replaceAll(
        RegExp(r'[^a-z0-9]+'),
        '-',
      );
      p = ProviderConfig({
        'version': 1,
        'id': id,
        'name': values['name']!.trim(),
        'endpoint': endpoint.toString(),
        'researched': DateTime.now().toUtc().toIso8601String().split('T').first,
        'sources': [
          'https://platform.openai.com/docs/api-reference/chat/create',
        ],
        'protocol': 'chat-completions',
        'auth': bearer ? 'bearer' : 'none',
        'stream': 'sse',
        'parameters': ['max_tokens', 'temperature'],
      });
      if ((await ProviderAccount.all()).any((a) => a.config.id == id)) {
        throw const FormatException(
          'This provider exists. Edit its connection or choose a different name.',
        );
      }
    }
    int? limit(String key) {
      final input = values[key]!.trim();
      if (input.isEmpty) return null;
      return positive(input) ??
          (throw const FormatException(
            'Account limits must be positive whole numbers.',
          ));
    }

    final entered = values['key']!.trim();
    final key = p.needsCredential
        ? (entered.isNotEmpty
              ? entered
              : canKeepKey
              ? widget.previous!.key
              : '')
        : '';
    if (p.needsCredential &&
        (key.isEmpty || RegExp(r'[\s\x00-\x1f\x7f]').hasMatch(key))) {
      throw const FormatException(
        'Enter a valid API credential for the displayed destination.',
      );
    }
    // A router's switch means nothing without hosts, and a new connection has
    // not shown its host list yet.
    if (p.router && permissive && hosts.isEmpty) {
      throw FormatException(
        config == null
            ? 'Save this connection with Permissive off, then open it to choose its permissive hosts.'
            : 'Choose at least one permissive host, or turn the switch off.',
      );
    }
    await ProviderAccount.store(
      p.id,
      ProviderAccount(
        p,
        key,
        limit('context'),
        limit('parallel'),
        permissive: permissive,
        hosts: p.router ? (hosts.toList()..sort()) : const [],
      ),
    );
    return true;
  });

  @override
  Widget build(BuildContext context) {
    final p = config;
    return editorDialog(
      context,
      title: p?.name ?? 'Add custom endpoint',
      width: 530,
      save: busy ? null : save,
      action: 'Save provider',
      spacing: controlGap,
      problem: problem,
      fields: [
        if (p == null) ...[
          field('Provider name', 'name'),
          field(
            'Chat completions URL',
            'url',
            hint: 'http://localhost:8080/v1/chat/completions',
          ),
          switchRow(
            'Bearer authentication',
            bearer,
            (v) => setState(() => bearer = v),
          ),
        ] else ...[
          Text(
            p.needsCredential ? 'Credential destination' : 'Connection',
            style: technical,
          ),
          SelectableText(p.destinations),
          if (p.json['billing'] != null) Text('Billing · ${p.json['billing']}'),
          if (p.json['cache'] != null)
            Text('Prompt cache · ${p.json['cache']}'),
          if (widget.previous != null &&
              widget.previous!.config.destinations != p.destinations)
            const Text(
              'Destination changed. Enter the credential again to approve it.',
            ),
        ],
        if (p?.needsCredential ?? bearer)
          field(
            'API credential',
            'key',
            secret: true,
            hint: canKeepKey
                ? 'Leave blank to keep the saved credential'
                : null,
          ),
        if (p?.json['plans'] case final List plans)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final plan in plans)
                ActionChip(
                  label: Text(plan['name']),
                  tooltip: plan['priority']?.toString(),
                  onPressed: () => setState(() {
                    for (final key in ['context', 'parallel']) {
                      values[key] = plan[key]?.toString() ?? '';
                    }
                    planRevision++;
                  }),
                ),
            ],
          ),
        for (final (label, c) in [
          ('Account context limit', 'context'),
          ('Concurrent requests', 'parallel'),
        ])
          field(label, c, numeric: true, hint: 'Unknown'),
        if (p != null && p.router) ...[
          identifiedControl(
            'keep.provider.permissive',
            switchRow(
              'Permissive hosts only',
              permissive,
              // The file's marks are where the owner starts. They are chosen
              // once, when the limit is first turned on with nothing picked.
              (v) => setState(() {
                permissive = v;
                if (v && hosts.isEmpty) hosts.addAll(p.marked);
              }),
              detail: p.marked.isEmpty
                  ? 'Send requests only to the hosts you choose and list only the models they serve.'
                  : 'Send requests only to the hosts you choose and list only the models they serve. This file marks ${p.marked.length} hosts as permissive. They are listed first and chosen to start with: try them and keep the ones that write for you.',
            ),
          ),
          if (permissive)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final host in [
                  ...p.marked,
                  ...p.companies.where((c) => !p.marked.contains(c)),
                ])
                  identifiedControl(
                    'keep.provider.host.$host',
                    FilterChip(
                      label: Text(host),
                      selected: hosts.contains(host),
                      onSelected: (on) => setState(
                        () => on ? hosts.add(host) : hosts.remove(host),
                      ),
                    ),
                  ),
              ],
            ),
        ] else
          identifiedControl(
            'keep.provider.permissive',
            switchRow(
              'Permissive',
              permissive,
              (v) => setState(() => permissive = v),
              detail:
                  'Your own note that this provider writes adult fiction without refusing. Keep shows it where you choose a model.',
            ),
          ),
        if (p != null)
          ExpansionTile(
            title: const Text('Research and configuration'),
            children: [
              SelectableText(
                [
                  p.json['researched'],
                  ...?p.json['sources'],
                  ?p.json['notes'],
                ].join('\n'),
              ),
              actionButton('Edit configuration JSON', jsonEditor),
            ],
          ),
      ],
    );
  }
}

// Ordering is editorial data keyed by provider and role. An owner can save an
// empty list. Only a missing preference inherits the shipped list, and
// refreshing the live catalog never rewrites either list.
String _recommendationKey(String provider, ModelRole role) =>
    'recommend.${role.label}.$provider';

Stream<List<String>> recommendations(
  Vault vault,
  String provider,
  ModelRole role,
) => vault.db
    .watch(
      'SELECT value FROM preferences WHERE key=?',
      parameters: [_recommendationKey(provider, role)],
    )
    .asyncMap((rows) async {
      final saved = rows.firstOrNull?['value'] as String?;
      if (saved != null) return const LineSplitter().convert(saved);
      final data = await rootBundle.loadString(
        'assets/model-recommendations.tsv',
      );
      return [
        for (final line in const LineSplitter().convert(data))
          if (line.startsWith('${role.label}\t$provider\t'))
            line.split('\t').last,
      ];
    });

// Index a catalog once when discovery completes. Query changes filter that
// snapshot without sorting popularity or folding every model name again.
class _Catalog {
  final List<CatalogModel> models;
  _Catalog(this.models);
  late final available = {
    for (final m in models)
      if (m.available != false) m.id: m,
  };
  late final search = {
    for (final m in models)
      m: '${m.id} ${m.category ?? ''} ${m.group ?? ''}'.toLowerCase(),
  };
  late final popular =
      (available.values.where((m) => (m.tokens ?? 0) > 0).toList()
            ..sort((a, b) {
              final count = b.tokens!.compareTo(a.tokens!);
              return count != 0 ? count : a.id.compareTo(b.id);
            }))
          .take(12)
          .toList();
}

// Catalog discovery is optional. A provider without a catalog may still
// accept an explicit model ID; filtering and popularity are presentation,
// not the authority for a selected model's availability or credentials.
// Keep browse separate from saving a route so loading or refreshing the
// catalog never silently selects a new backend.
class ModelPicker extends StatefulWidget {
  final ProviderAccount account;
  final Vault vault;
  final ModelRole role;
  const ModelPicker(this.account, this.vault, this.role, {super.key});
  @override
  State<ModelPicker> createState() => _PickerState();
}

class _PickerState extends State<ModelPicker> {
  late var catalog = loadCatalog();
  late final key = _recommendationKey(widget.account.config.id, widget.role);
  late final preferred = recommendations(
    widget.vault,
    widget.account.config.id,
    widget.role,
  );

  // An account limited to permissive hosts lists only what those hosts serve.
  Future<_Catalog> loadCatalog({bool refresh = false}) async => _Catalog([
    for (final m in await widget.account.models(refresh: refresh))
      if (widget.account.offers(m.id)) m,
  ]);

  String get listName => switch (widget.role) {
    ModelRole.actor => 'Fabulous Five',
    ModelRole.director => 'Studious Several',
    ModelRole.soul => 'Soul Shortlist',
  };
  Future<void> editList(List<String> selections) async {
    final draft = await editText(
      context,
      listName,
      selections.join('\n'),
      (v) => v,
      label: 'Model IDs in preference order',
    );
    if (draft == null) return;
    await widget.vault.db.execute(
      'INSERT OR REPLACE INTO preferences VALUES(?,?)',
      [key, distinctLines(draft)],
    );
  }

  String query = '';
  bool all = false;
  void refresh() => setState(() {
    catalog = loadCatalog(refresh: true);
  });

  Widget modelTile(CatalogModel model) => ListTile(
    title: Text(model.id, style: technical),
    subtitle: Text(model.details),
    onTap: () => Navigator.pop(context, model),
    trailing: model.firstMs == null && model.totalMs == null
        ? null
        : Tooltip(
            message:
                'Provider average · ${model.group ?? model.id}\nFirst token (includes reasoning): ${model.firstMs ?? "?"} ms\nCompletion: ${model.totalMs ?? "?"} ms',
            triggerMode: TooltipTriggerMode.tap,
            child: const Icon(Icons.info_outline, size: 18),
          ),
  );

  Widget browse(_Catalog catalog, AsyncSnapshot<List<String>> preferences) {
    final selections = preferences.data ?? const <String>[];
    final featured = [for (final id in selections) ?catalog.available[id]];
    final shortlist = featured.isEmpty ? catalog.popular : featured;
    final shortLabel = featured.isEmpty ? 'Popular' : listName;
    final short = !all && shortlist.isNotEmpty && query.isEmpty;
    final rows = short
        ? shortlist
        : query.isEmpty
        ? catalog.models
        : [
            for (final entry in catalog.search.entries)
              if (entry.value.contains(query)) entry.key,
          ];
    return Column(
      children: [
        if (preferences.hasError)
          problemText(context, preferences.error.toString()),
        Row(
          children: [
            Expanded(
              child: Text(
                short
                    ? (featured.isEmpty ? 'Popular · past 48 hours' : listName)
                    : '${rows.length} models',
                style: technical,
              ),
            ),
            actionIcon(
              'Edit $listName',
              Icons.edit_outlined,
              preferences.hasData ? () => editList(selections) : null,
            ),
            if (query.isEmpty && shortlist.isNotEmpty)
              actionButton(
                short ? 'All ${catalog.models.length}' : shortLabel,
                () => setState(() => all = !all),
              ),
          ],
        ),
        Expanded(
          child: rows.isEmpty
              ? const Center(
                  child: Text('No matches. Enter a model ID in the editor.'),
                )
              : ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (_, i) => modelTile(rows[i]),
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final contents = Column(
      spacing: 8,
      children: [
        identifiedControl(
          'keep.model.search',
          TextField(
            decoration: const InputDecoration(
              labelText: 'Search models or categories',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
          ),
        ),
        Expanded(
          child: StreamBuilder(
            stream: preferred,
            builder: (_, picks) => FutureBuilder(
              future: catalog,
              builder: (_, s) {
                if (s.hasError) {
                  return Center(child: SelectableText(s.error.toString()));
                }
                return s.hasData
                    ? browse(s.requireData, picks)
                    : const Center(child: CircularProgressIndicator());
              },
            ),
          ),
        ),
      ],
    );
    return adaptiveDialog(
      context,
      widget.account.config.name,
      contents,
      [
        actionButton('Refresh', refresh, icon: Icons.refresh),
        dialogButton(context, 'Close'),
      ],
      width: 550,
      height: 450,
      full: Platform.isAndroid || MediaQuery.sizeOf(context).width < 600,
      back: true,
    );
  }
}
