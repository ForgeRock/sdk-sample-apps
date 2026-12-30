/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ping_external_idp/ping_external_idp.dart';
import 'package:ping_external_idp/src/messages.g.dart';
import 'package:ping_journey/ping_journey.dart';
import 'package:ping_journey/src/node_mapper.dart';

/// Fake [PingExternalIdpHostApi]: overrides every method instead of hitting a platform channel,
/// so the callbacks can be exercised without a native bridge.
class _FakeHostApi extends PingExternalIdpHostApi {
  String? lastJourneyId;
  int? lastNodeSerial;
  int? lastCallbackIndex;
  String? lastProvider;
  String? lastRedirectUri;
  Object? error;

  @override
  Future<void> select(
    String journeyId,
    int nodeSerial,
    int callbackIndex,
    String provider,
  ) async {
    if (error != null) throw error!;
    lastJourneyId = journeyId;
    lastNodeSerial = nodeSerial;
    lastCallbackIndex = callbackIndex;
    lastProvider = provider;
  }

  @override
  Future<void> authorize(
    String journeyId,
    int nodeSerial,
    int callbackIndex,
    String? redirectUri,
  ) async {
    if (error != null) throw error!;
    lastJourneyId = journeyId;
    lastNodeSerial = nodeSerial;
    lastCallbackIndex = callbackIndex;
    lastRedirectUri = redirectUri;
  }
}

/// The shape the server sends for a Select Identity Provider node: the `providers` array inside the
/// callback's `output`, each entry with the provider's name and a web-oriented `uiConfig`. The
/// local-authentication entry carries no `uiConfig` at all. Taken from the legacy SDKs' fixtures.
Map<String?, Object?> _rawWithProviders(List<Object?> providers) =>
    <String?, Object?>{
      'type': 'SelectIdPCallback',
      'output': <Object?>[
        <String?, Object?>{'name': 'providers', 'value': providers},
        <String?, Object?>{'name': 'value', 'value': ''},
      ],
      'input': <Object?>[
        <String?, Object?>{'name': 'IDToken1', 'value': ''},
      ],
    };

Map<String?, Object?> _google() => <String?, Object?>{
  'provider': 'google-ios',
  'uiConfig': <String?, Object?>{
    'buttonImage': 'images/g-logo.png',
    'buttonDisplayName': 'Google',
    'iconClass': 'fa-google',
  },
};

Map<String?, Object?> _facebook() => <String?, Object?>{
  'provider': 'facebook-ios',
  'uiConfig': <String?, Object?>{'buttonDisplayName': 'Facebook'},
};

Map<String?, Object?> _apple() => <String?, Object?>{
  'provider': 'apple-ios',
  'uiConfig': <String?, Object?>{'buttonDisplayName': 'Apple'},
};

Map<String?, Object?> _local() => <String?, Object?>{
  'provider': 'localAuthentication',
};

CallbackMessage _message({int index = 0, Map<String?, Object?>? raw}) =>
    CallbackMessage(type: 'SelectIdPCallback', index: index)..raw = raw;

/// Builds a callback the way `NodeMapper` does after `PingExternalIdp.registerWith`, so the tests
/// exercise the registered factory path rather than the constructor alone.
SelectIdpCallback _mapped({Map<String?, Object?>? raw}) =>
    NodeMapper.mapCallback(
          _message(raw: raw),
          journeyId: 'journey-1',
          nodeSerial: 3,
        )
        as SelectIdpCallback;

SelectIdpCallback _withHost(
  _FakeHostApi hostApi, {
  int index = 0,
  int nodeSerial = 3,
}) => SelectIdpCallback(
  _message(index: index),
  'journey-1',
  nodeSerial,
  hostApi: hostApi,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Production does this through the plugin's `dartPluginClass` hook before `main()`.
  setUpAll(PingExternalIdp.registerWith);

  group('providers from raw', () {
    test('parses the provider name and the server display name', () {
      final callback = _mapped(
        raw: _rawWithProviders(<Object?>[_google(), _facebook(), _apple()]),
      );

      expect(callback.providers.map((p) => p.provider), [
        'google-ios',
        'facebook-ios',
        'apple-ios',
      ]);
      expect(callback.providers.map((p) => p.displayName), [
        'Google',
        'Facebook',
        'Apple',
      ]);
    });

    test('keeps the raw uiConfig for apps that want the server hints', () {
      final callback = _mapped(raw: _rawWithProviders(<Object?>[_google()]));

      expect(callback.providers.single.uiConfig['iconClass'], 'fa-google');
      expect(
        callback.providers.single.uiConfig['buttonImage'],
        'images/g-logo.png',
      );
    });

    test('the local-authentication entry has no uiConfig and is recognised', () {
      final callback = _mapped(
        raw: _rawWithProviders(<Object?>[_google(), _local()]),
      );

      final local = callback.providers.last;
      expect(local.provider, IdpProvider.localAuthentication);
      expect(local.isLocalAuthentication, isTrue);
      expect(local.uiConfig, isEmpty);
      // No server display name, so it falls back to the provider name; the UI shows its own label.
      expect(local.displayName, 'localAuthentication');
      expect(callback.providers.first.isLocalAuthentication, isFalse);
    });

    test(
      'falls back to the provider name when buttonDisplayName is missing or blank',
      () {
        final callback = _mapped(
          raw: _rawWithProviders(<Object?>[
            <String?, Object?>{
              'provider': 'line-ios',
              'uiConfig': <String?, Object?>{},
            },
            <String?, Object?>{
              'provider': 'wechat-ios',
              'uiConfig': <String?, Object?>{'buttonDisplayName': ''},
            },
            <String?, Object?>{
              'provider': 'github',
              'uiConfig': <String?, Object?>{'buttonDisplayName': 7},
            },
          ]),
        );

        expect(callback.providers.map((p) => p.displayName), [
          'line-ios',
          'wechat-ios',
          'github',
        ]);
      },
    );

    test(
      'skips entries without a provider name instead of failing the callback',
      () {
        final callback = _mapped(
          raw: _rawWithProviders(<Object?>[
            <String?, Object?>{'uiConfig': <String?, Object?>{}},
            <String?, Object?>{'provider': ''},
            'not-a-map',
            null,
            _apple(),
          ]),
        );

        expect(callback.providers.map((p) => p.provider), ['apple-ios']);
      },
    );

    test('is empty when raw carries no providers', () {
      expect(_mapped().providers, isEmpty);
      expect(_mapped(raw: _rawWithProviders(<Object?>[])).providers, isEmpty);
      expect(
        _mapped(
          raw: <String?, Object?>{
            'output': <Object?>[
              <String?, Object?>{'name': 'providers', 'value': 'oops'},
            ],
          },
        ).providers,
        isEmpty,
      );
    });

    test('the list cannot be modified by the app', () {
      final callback = _mapped(raw: _rawWithProviders(<Object?>[_google()]));

      expect(
        () => callback.providers.add(callback.providers.first),
        throwsUnsupportedError,
      );
    });
  });

  group('select', () {
    test(
      'sends the journeyId, node serial, callback index and provider name',
      () async {
        final hostApi = _FakeHostApi();
        final callback = _withHost(hostApi, index: 2, nodeSerial: 9);

        await callback.select('google-ios');

        expect(hostApi.lastJourneyId, 'journey-1');
        expect(hostApi.lastNodeSerial, 9);
        expect(hostApi.lastCallbackIndex, 2);
        expect(hostApi.lastProvider, 'google-ios');
      },
    );

    test('selects the local path by its provider name', () async {
      final hostApi = _FakeHostApi();

      await _withHost(hostApi).select(IdpProvider.localAuthentication);

      expect(hostApi.lastProvider, 'localAuthentication');
    });

    test(
      'callbacks from different nodes of one journey address their own node',
      () async {
        // The looped-back tree: the same type at the same index on a later node. Each callback must
        // send the serial of the node it came from, never the latest one.
        final hostApi = _FakeHostApi();
        final fromFirstNode = _withHost(hostApi, nodeSerial: 1);
        final fromSecondNode = _withHost(hostApi, nodeSerial: 2);

        await fromFirstNode.select('google-ios');
        expect(hostApi.lastNodeSerial, 1);

        await fromSecondNode.select('google-ios');
        expect(hostApi.lastNodeSerial, 2);

        await fromFirstNode.select('google-ios');
        expect(hostApi.lastNodeSerial, 1);
      },
    );

    test('rejects a blank provider before reaching native', () async {
      final hostApi = _FakeHostApi();

      for (final blank in ['', '   ']) {
        await expectLater(
          _withHost(hostApi).select(blank),
          throwsA(
            isA<PingException>()
                .having(
                  (e) => e.code,
                  'code',
                  ExternalIdpErrorCodes.configError,
                )
                .having((e) => e.type, 'type', 'argument'),
          ),
        );
      }
      expect(hostApi.lastProvider, isNull);
    });

    test('trims the provider name', () async {
      final hostApi = _FakeHostApi();

      await _withHost(hostApi).select('  apple-ios ');

      expect(hostApi.lastProvider, 'apple-ios');
    });

    test(
      'a node the Journey has moved on from is rejected with a typed state error',
      () async {
        final hostApi = _FakeHostApi()
          ..error = PlatformException(
            code: ExternalIdpErrorCodes.callbackNotFound,
            message: 'The callback belongs to a node that is no longer active',
            details: 'state',
          );

        await expectLater(
          _withHost(hostApi).select('google-ios'),
          throwsA(
            isA<PingException>()
                .having(
                  (e) => e.code,
                  'code',
                  ExternalIdpErrorCodes.callbackNotFound,
                )
                .having((e) => e.type, 'type', 'state')
                .having(
                  (e) => e.message,
                  'message',
                  contains('no longer active'),
                ),
          ),
        );
      },
    );

    test('a non-string details falls back to type unknown', () async {
      final hostApi = _FakeHostApi()
        ..error = PlatformException(
          code: ExternalIdpErrorCodes.configError,
          details: 42,
        );

      await expectLater(
        _withHost(hostApi).select('google-ios'),
        throwsA(isA<PingException>().having((e) => e.type, 'type', 'unknown')),
      );
    });
  });

  group('add-on contract', () {
    test(
      'submits nothing: toValue is null so next() carries the native value',
      () {
        expect(_mapped().toValue(), isNull);
      },
    );
  });
}
