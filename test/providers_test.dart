import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keep/providers.dart';
import 'package:keep/router_offers.dart';
import 'package:keep/vault.dart';

ProviderConfig _config(String endpoint, {Map<String, Object?>? routerHosts}) =>
    ProviderConfig({
      'version': 1,
      'id': 'lab',
      'name': 'Lab',
      'endpoint': endpoint,
      'researched': '2026-12-07',
      'sources': ['https://example.com/docs'],
      'protocol': 'chat-completions',
      'auth': 'bearer',
      'stream': 'sse',
      'parameters': ['max_tokens', 'temperature'],
      'routerHosts': ?routerHosts,
    });

const _router = 'https://openrouter.ai/api/v1/chat/completions';
const _direct = 'https://api.arliai.com/v1/chat/completions';
const _model = 'deepseek/deepseek-v4-flash';
const _messages = [
  {'role': 'user', 'content': 'Which knot holds a fender?'},
];

Map<String, Object?> _envelope(
  ProviderConfig config,
  String model, {
  List<String>? permissiveHosts,
}) => modelEnvelope(
  config,
  model,
  const {'max_tokens': 64},
  _messages,
  null,
  session: config.router ? 'session-1' : null,
  permissiveHosts: permissiveHosts,
);

void main() {
  test('reviewed companies come from the reviewed tags', () {
    expect(routerCompany('deepinfra/fp8'), 'deepinfra');
    expect(routerCompany('cloudflare'), 'cloudflare');
    expect(reviewedRouterCompanies, containsAll(['deepinfra', 'wafer']));
    expect(reviewedRouterCompanies, isNot(contains('deepinfra/fp8')));
    expect(
      reviewedRouterCompanies.toSet().length,
      reviewedRouterCompanies.length,
    );
  });

  test('a router request without the limit keeps every reviewed tag', () {
    final body = _envelope(_config(_router), _model);
    final provider = body['provider'] as Map;
    expect(provider['only'], reviewedRouterOffers[_model]);
    expect(provider['allow_fallbacks'], false);
    expect(provider['zdr'], true);
    expect(provider['data_collection'], 'deny');
  });

  test('permissive hosts narrow the reviewed tags and nothing else', () {
    final plain = _envelope(_config(_router), _model);
    final narrowed = _envelope(
      _config(_router),
      _model,
      permissiveHosts: ['deepinfra', 'wafer'],
    );
    expect((narrowed['provider'] as Map)['only'], [
      'deepinfra/fp8',
      'wafer/mxfp4',
    ]);
    // Everything except the host list is the request Keep sent before.
    final a = {...plain}..remove('provider');
    final b = {...narrowed}..remove('provider');
    expect(b, a);
    expect(
      {...narrowed['provider'] as Map}..remove('only'),
      {...plain['provider'] as Map}..remove('only'),
    );
  });

  test('a host that was not reviewed for the model is never added', () {
    final body = _envelope(
      _config(_router),
      'google/gemma-3-27b-it',
      permissiveHosts: ['deepinfra', 'wafer', 'aionlabs'],
    );
    expect((body['provider'] as Map)['only'], ['deepinfra/fp8']);
  });

  test('a model none of the permissive hosts serves is refused locally', () {
    expect(
      () => _envelope(
        _config(_router),
        'mistralai/mistral-saba',
        permissiveHosts: ['deepinfra'],
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('None of your permissive hosts'),
        ),
      ),
    );
    expect(
      () => _envelope(_config(_router), _model, permissiveHosts: const []),
      throwsStateError,
    );
  });

  test('an unreviewed router model is still refused first', () {
    expect(
      () => _envelope(
        _config(_router),
        'lab/unreviewed-model',
        permissiveHosts: ['deepinfra'],
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('no matching reviewed'),
        ),
      ),
    );
  });

  test('the permissive hosts apply inside a configuration that narrows', () {
    final config = _config(
      _router,
      routerHosts: {
        _model: ['mancer/fp8', 'wafer/mxfp4'],
      },
    );
    expect(
      (_envelope(config, _model, permissiveHosts: ['wafer'])['provider']
          as Map)['only'],
      ['wafer/mxfp4'],
    );
    expect(
      () => _envelope(config, _model, permissiveHosts: ['deepinfra']),
      throwsStateError,
    );
  });

  test('a direct provider sends the same request with or without the note', () {
    final config = _config(_direct);
    expect(
      _envelope(config, 'some-model', permissiveHosts: ['deepinfra']),
      _envelope(config, 'some-model'),
    );
    expect(_envelope(config, 'some-model').containsKey('provider'), false);
  });

  test('an account limits a router only when the switch is on', () {
    final router = _config(_router), direct = _config(_direct);
    const hosts = ['deepinfra'];
    final off = ProviderAccount(router, 'k', null, null, hosts: hosts);
    final on = ProviderAccount(
      router,
      'k',
      null,
      null,
      permissive: true,
      hosts: hosts,
    );
    final marked = ProviderAccount(direct, 'k', null, null, permissive: true);
    expect(off.permissiveHosts, isNull);
    expect(on.permissiveHosts, hosts);
    expect(marked.permissiveHosts, isNull);

    expect(off.offers('mistralai/mistral-saba'), true);
    expect(on.offers('mistralai/mistral-saba'), false);
    expect(on.offers(_model), true);
    expect(on.offers('lab/unreviewed-model'), false);
    expect(marked.offers('anything'), true);

    expect(off.label, 'Lab');
    expect(on.label, 'Lab · permissive hosts');
    expect(marked.label, 'Lab · permissive');
    expect(ProviderAccount(direct, 'k', null, null).label, 'Lab');
  });

  group('catalog capabilities', () {
    Map<String, dynamic> file(int version, Map<String, Object?> discovery) => {
      'version': version,
      'id': 'lab',
      'name': 'Lab',
      'endpoint': _direct,
      'researched': '2026-12-08',
      'sources': ['https://example.com/docs'],
      'protocol': 'chat-completions',
      'auth': 'bearer',
      'stream': 'sse',
      'parameters': ['max_tokens'],
      'discovery': {
        'path': '/v1/models',
        'auth': 'none',
        'id': 'id',
        ...discovery,
      },
    };
    const listed = {'field': 'architecture.input_modalities', 'has': 'image'};

    // Rows cut down from the public catalogs as they answered on 2026-12-08.
    test('a boolean property is read as the provider states it', () {
      expect(catalogCapability({'vlm': true}, 'vlm'), true);
      expect(catalogCapability({'vlm': false}, 'vlm'), false);
    });

    test('a nested boolean is read through its path', () {
      const venice = {
        'model_spec': {
          'capabilities': {'supportsVision': true, 'supportsReasoning': false},
        },
      };
      const path = 'model_spec.capabilities.supportsVision';
      expect(catalogCapability(venice, path), true);
      expect(
        catalogCapability(venice, 'model_spec.capabilities.supportsReasoning'),
        false,
      );
      expect(
        catalogCapability({
          'capabilities': {'vision': true},
        }, 'capabilities.vision'),
        true,
      );
    });

    test('a list states the capability only by the exact word', () {
      const vision = {
        'architecture': {
          'modality': 'text+image+video->text',
          'input_modalities': ['text', 'image', 'video'],
        },
      };
      const text = {
        'architecture': {
          'modality': 'text->text',
          'input_modalities': ['text'],
        },
      };
      expect(catalogCapability(vision, listed), true);
      expect(catalogCapability(text, listed), false);
      expect(
        catalogCapability(
          {
            'input_modalities': ['text', 'image'],
          },
          {'field': 'input_modalities', 'has': 'image'},
        ),
        true,
      );
      const tags = {
        'metadata': {
          'tags': ['chat', 'vlm', 'vision', 'reasoning_effort'],
        },
      };
      expect(
        catalogCapability(tags, {'field': 'metadata.tags', 'has': 'vision'}),
        true,
      );
      // Another spelling, another case or a longer word is not the word.
      for (final other in ['Image', 'images', 'image_generation', 'vis']) {
        expect(
          catalogCapability(
            {
              'input_modalities': ['text', other],
            },
            {'field': 'input_modalities', 'has': 'image'},
          ),
          false,
        );
      }
    });

    test('anything else leaves the capability unknown', () {
      const described = {
        'id': 'lab/sees-vl',
        'name': 'Vision model',
        'description': 'Accepts text and images.',
        'vlm': 'true',
        'modality': 'text+image->text',
        'architecture': {'input_modalities': 'text,image'},
        'mixed': ['image', 1],
      };
      expect(catalogCapability(described, 'vlm'), isNull);
      expect(catalogCapability(described, 'missing'), isNull);
      expect(catalogCapability(described, 'name.length'), isNull);
      expect(catalogCapability(described, null), isNull);
      expect(catalogCapability(described, listed), isNull);
      expect(
        catalogCapability(described, {'field': 'modality', 'has': 'image'}),
        isNull,
      );
      expect(
        catalogCapability(described, {'field': 'mixed', 'has': 'image'}),
        isNull,
      );
      expect(
        catalogCapability(described, {'field': 'missing', 'has': 'image'}),
        isNull,
      );
    });

    test('a path reaches the other catalog fields too', () {
      const row = {
        'id': 'm',
        'top_provider': {'context_length': 262144},
      };
      expect(catalogValue(row, 'top_provider.context_length'), 262144);
      expect(catalogValue(row, 'id'), 'm');
      expect(catalogValue(row, 'id.more'), isNull);
    });

    test('version 2 accepts paths and the list form', () {
      ProviderConfig(
        file(2, {
          'context': 'top_provider.context_length',
          'vision': listed,
          'thinking': 'model_spec.capabilities.supportsReasoning',
        }),
      );
      ProviderConfig(file(2, {'vision': 'vlm'}));
    });

    test('version 1 keeps its single-property rule', () {
      ProviderConfig(file(1, {'vision': 'vlm'}));
      expect(
        () => ProviderConfig(file(1, {'vision': listed})),
        throwsFormatException,
      );
      expect(
        () => ProviderConfig(file(1, {'vision': 'capabilities.vision'})),
        throwsFormatException,
      );
      expect(() => ProviderConfig(file(3, {})), throwsFormatException);
    });

    test('version 2 refuses anything that is not a literal path', () {
      for (final bad in <Object>[
        'a.b.c.d.e',
        'a..b',
        '.a',
        'a.',
        'tags[0]',
        'a.*',
        r'$.a',
        {'field': 'tags'},
        {'has': 'image'},
        {'field': 'tags', 'has': ''},
        {'field': 'tags', 'has': 'image', 'any': true},
        {'field': 'tags[0]', 'has': 'image'},
        {
          'field': 'tags',
          'has': ['image'],
        },
      ]) {
        expect(
          () => ProviderConfig(file(2, {'vision': bad})),
          throwsFormatException,
          reason: '$bad',
        );
      }
      // The list form is for capabilities only.
      expect(
        () => ProviderConfig(
          file(2, {
            'available': {'field': 'tags', 'has': 'live'},
          }),
        ),
        throwsFormatException,
      );
      expect(
        () => ProviderConfig(file(2, {'rows': 'result.models'})),
        throwsFormatException,
      );
    });
  });

  test('the shipped provider files import', () {
    for (final name in ['arliai', 'openrouter']) {
      final config = ProviderConfig.parse(
        File('docs/$name.keep-provider.json').readAsStringSync(),
      );
      expect(config.id, name);
    }
    final openrouter = ProviderConfig.parse(
      File('docs/openrouter.keep-provider.json').readAsStringSync(),
    );
    expect(openrouter.router, true);
    expect(
      catalogCapability({
        'architecture': {
          'input_modalities': ['text', 'image'],
        },
      }, openrouter.json['discovery']['vision']),
      true,
    );
  });

  test('model settings are untouched by the account note', () {
    // The note lives on the account. A route carries no copy of it.
    expect(const ModelSettings().fields.containsKey('permissive'), false);
  });
}
