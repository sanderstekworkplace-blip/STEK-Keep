import 'blackflag.dart';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'appearance.dart';
import 'vault.dart';

typedef WeatherPlace = ({String name, double latitude, double longitude});

// Weather is optional context, not a requirement for answering. Cache by the
// actual forecast request and use the observation's age, not the download time.
// The weather service and the inference provider receive different data;
// the latter gets only conditions. Do not turn the selected place into an
// automatic tracking or background-location feature when changing this adapter.
class Weather {
  static final _cache = <String, ({DateTime observed, String line})>{};
  static final _requests = <String, Future<String?>>{};
  static Future<Map> _get(Uri uri) async {
    final client = privateClient()
      ..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await privateRequest(client, 'GET', uri);
      final response = await req.close().timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        throw HttpException('Open-Meteo returned HTTP ${response.statusCode}.');
      }
      return await boundedJson(response, 256 * 1024) as Map;
    } finally {
      client.close(force: true);
    }
  }

  static Future<List<WeatherPlace>> search(String town) async {
    final data = await _get(
      Uri.https('geocoding-api.open-meteo.com', '/v1/search', {
        'name': town,
        'count': '8',
      }),
    );
    return [
      for (final r in data['results'] ?? [])
        (
          name: [
            r['name'],
            r['admin1'],
            r['country'],
          ].whereType<String>().join(', '),
          latitude: (r['latitude'] as num).toDouble(),
          longitude: (r['longitude'] as num).toDouble(),
        ),
    ];
  }

  static Future<WeatherPlace> approximate() async {
    final coordinates = await const MethodChannel(
      'keep/weather',
    ).invokeListMethod<double>('locate');
    if (coordinates == null || coordinates.length != 2) {
      throw StateError('No approximate location available.');
    }
    return (
      name: 'Approximate device location',
      latitude: coordinates.first,
      longitude: coordinates.last,
    );
  }

  // The stored place is Figure-specific. Only fresh current conditions belong
  // in inference. Coordinates and town names identify the forecast request and
  // should stay out of the Actor prompt.
  static Future<String?> conditions(
    Vault vault,
    String id, {
    bool refresh = false,
  }) async {
    final r = await vault.db.getOptional(
      'SELECT * FROM weather WHERE id=? AND enabled=1',
      [id],
    );
    if (r == null) return null;
    final args = {
      'latitude': (r['latitude'] as num).toStringAsFixed(1),
      'longitude': (r['longitude'] as num).toStringAsFixed(1),
      'current': 'temperature_2m,weather_code',
      'timeformat': 'unixtime',
      'temperature_unit': r['unit'] == 'F' ? 'fahrenheit' : 'celsius',
    };
    final uri = Uri.https('api.open-meteo.com', '/v1/forecast', args);
    final key = uri.toString();
    bool fresh(DateTime observed) {
      final age = DateTime.now().difference(observed);
      return !age.isNegative && age < const Duration(hours: 3);
    }

    final cached = _cache[key];
    if (!refresh && cached != null && fresh(cached.observed)) {
      return cached.line;
    }
    final reading = await (_requests[key] ??=
        (() async {
          final data = await _get(uri), current = data['current'];
          if (current is! Map ||
              current['temperature_2m'] is! num ||
              current['time'] is! int) {
            throw const FormatException('Incomplete current conditions.');
          }
          final observed = DateTime.fromMillisecondsSinceEpoch(
            current['time'] * 1000,
            isUtc: true,
          );
          if (!fresh(observed)) return null;
          final condition = switch (current['weather_code']) {
            0 => 'clear',
            1 => 'mostly clear',
            2 => 'partly cloudy',
            3 => 'overcast',
            45 || 48 => 'fog',
            51 || 53 || 55 => 'drizzle',
            56 || 57 => 'freezing drizzle',
            61 || 63 || 65 => 'rain',
            66 || 67 => 'freezing rain',
            71 || 73 || 75 || 77 => 'snow',
            80 || 81 || 82 => 'rain showers',
            85 || 86 => 'snow showers',
            95 => 'thunderstorm',
            96 || 99 => 'thunderstorm with hail',
            _ => null,
          };
          if (condition == null) return null;
          final line = '${current["temperature_2m"]}°${r["unit"]}, $condition';
          _cache[key] = (observed: observed, line: line);
          return line;
        })().whenComplete(() {
          // remove returns the in-flight Future. Returning it from this callback
          // made both platforms wait on the very forecast they were completing.
          _requests.remove(key);
        }));
    // A place or unit edit can finish while the forecast is in flight.
    return await vault.db.getOptional(
              'SELECT id FROM weather WHERE id=? AND enabled=1 AND latitude=? AND longitude=? AND unit=?',
              [id, r['latitude'], r['longitude'], r['unit']],
            ) !=
            null
        ? reading
        : null;
  }
}

class WeatherPage extends StatefulWidget {
  const WeatherPage(this.vault, this.figure, {super.key});
  final Vault vault;
  final Figure figure;
  @override
  State<WeatherPage> createState() => _WeatherPageState();
}

class _WeatherPageState extends State<WeatherPage>
    with PageOperation<WeatherPage> {
  final town = TextEditingController();
  List<WeatherPlace> matches = [];
  late final rows = widget.vault.db.watch(
    'SELECT * FROM weather WHERE id=?',
    parameters: [widget.figure.id],
  );
  @override
  void dispose() {
    town.dispose();
    super.dispose();
  }

  Future<void> choose(WeatherPlace place) async {
    await widget.vault.db.execute(
      "INSERT INTO weather(id,name,latitude,longitude,unit,enabled) VALUES(?,?,?,?,'C',1) ON CONFLICT(id) DO UPDATE SET name=excluded.name,latitude=excluded.latitude,longitude=excluded.longitude,enabled=1",
      [widget.figure.id, place.name, place.latitude, place.longitude],
    );
    matches = [];
    await refresh();
  }

  Future<void> refresh() async {
    problem =
        await Weather.conditions(
          widget.vault,
          widget.figure.id,
          refresh: true,
        ) ??
        'No fresh reading.';
  }

  @override
  Widget build(BuildContext context) => ReadingPage(
    appBar: PageBar(title: Text('${widget.figure.name} · Weather')),
    body: StreamBuilder(
      stream: rows,
      builder: (_, s) {
        final r = s.data?.firstOrNull;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: town,
              decoration: const InputDecoration(labelText: 'Town or city'),
              onSubmitted: (_) => run('Finding town', search),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                actionButton('Find town', task('Finding town', search)),
                if (Platform.isAndroid)
                  actionButton(
                    'Use approximate location',
                    task(
                      'Locating',
                      () async => choose(await Weather.approximate()),
                    ),
                  ),
              ],
            ),
            for (final p in matches)
              actionRow(p.name, task('Selecting town', () => choose(p))),
            if (r != null) ...[
              const SizedBox(height: controlGap),
              SwitchListTile(
                title: Text(r['name']),
                subtitle: const Text(
                  'Include fresh temperature and conditions in this Figure’s requests.',
                ),
                value: r['enabled'] == 1,
                onChanged: (v) => run('Updating weather', () async {
                  await widget.vault.db.execute(
                    'UPDATE weather SET enabled=? WHERE id=?',
                    [v ? 1 : 0, widget.figure.id],
                  );
                }),
              ),
              DropdownButton<String>(
                value: r['unit'],
                items: [
                  for (final u in ['C', 'F'])
                    DropdownMenuItem(value: u, child: Text('°$u')),
                ],
                onChanged: (u) => run('Updating weather', () async {
                  await widget.vault.db.execute(
                    'UPDATE weather SET unit=? WHERE id=?',
                    [u, widget.figure.id],
                  );
                  await refresh();
                }),
              ),
              actionButton(
                'Read now',
                busy || r['enabled'] != 1
                    ? null
                    : task('Reading weather', refresh),
              ),
            ],
            if (busy) const LinearProgressIndicator(),
            if (problem != null) SelectableText(problem!),
          ],
        );
      },
    ),
  );
  Future<void> search() async {
    matches = await Weather.search(town.text.trim());
    if (matches.isEmpty) problem = 'No matching towns.';
  }
}
