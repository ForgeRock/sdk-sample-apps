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

/// Fake [PingExternalIdpHostApi]: overrides every method instead of hitting a platform channel.
class _FakeHostApi extends PingExternalIdpHostApi {
  String? lastJourneyId;
  int? lastNodeSerial;
  int? lastCallbackIndex;
  String? lastRedirectUri;
  int authorizeCalls = 0;
  Object? error;

  @override
  Future<void> select(
    String journeyId,
    int nodeSerial,
    int callbackIndex,
    String provider,
  ) async {}

  @override
  Future<void> authorize(
    String journeyId,
    int nodeSerial,
    int callbackIndex,
    String? redirectUri,
  ) async {
    authorizeCalls++;
    if (error != null) throw error!;
    lastJourneyId = journeyId;
    lastNodeSerial = nodeSerial;
    lastCallbackIndex = callbackIndex;
    lastRedirectUri = redirectUri;
  }
}

/// The fields of the server's `IdPCallback` as `{name, value}` pairs in `output`.
Map<String?, Object?> _raw() => <String?, Object?>{
  'type': 'IdPCallback',
  'output': <Object?>[
    <String?, Object?>{'name': 'provider', 'value': 'google-ios'},
    <String?, Object?>{'name': 'clientId', 'value': 'client-123.apps.example'},
    <String?, Object?>{
      'name': 'redirectUri',
      'value': 'https://tenant.example/callback',
    },
    <String?, Object?>{
      'name': 'scopes',
      'value': <Object?>['openid', 'profile', 'email'],
    },
    <String?, Object?>{'name': 'nonce', 'value': 'abc'},
  ],
};

CallbackMessage _message({int index = 0, Map<String?, Object?>? raw}) =>
    CallbackMessage(type: 'IdPCallback', index: index)..raw = raw;

IdpCallback _mapped({Map<String?, Object?>? raw}) =>
    NodeMapper.mapCallback(
          _message(raw: raw),
          journeyId: 'journey-1',
          nodeSerial: 3,
        )
        as IdpCallback;

IdpCallback _withHost(
  _FakeHostApi hostApi, {
  int index = 0,
  int nodeSerial = 3,
}) => IdpCallback(
  _message(index: index, raw: _raw()),
  'journey-1',
  nodeSerial,
  hostApi: hostApi,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Production does this through the plugin's `dartPluginClass` hook before `main()`.
  setUpAll(PingExternalIdp.registerWith);

  group('registration', () {
    test('registerWith makes NodeMapper produce both callbacks', () {
      PingExternalIdp.registerWith();

      final idp = NodeMapper.mapCallback(
        _message(raw: _raw())..prompt = 'Sign in',
        journeyId: 'journey-9',
        nodeSerial: 4,
      );
      final select = NodeMapper.mapCallback(
        CallbackMessage(type: 'SelectIdPCallback', index: 0),
        journeyId: 'journey-9',
        nodeSerial: 4,
      );

      expect(idp, isA<IdpCallback>());
      expect((idp as IdpCallback).journeyId, 'journey-9');
      expect(idp.nodeSerial, 4);
      expect(idp.prompt, 'Sign in');
      expect(select, isA<SelectIdpCallback>());
    });

    test('registerWith is idempotent', () {
      PingExternalIdp.registerWith();
      PingExternalIdp.registerWith();

      expect(
        NodeMapper.mapCallback(_message(), journeyId: 'j', nodeSerial: 1),
        isA<IdpCallback>(),
      );
    });

    test(
      'both are add-on callbacks, so an app can switch over them exhaustively',
      () {
        final Callback callback = _mapped();

        expect(callback, isA<AddOnCallback>());
      },
    );
  });

  group('fields from raw', () {
    test('parses provider, client id and scopes from the output array', () {
      final callback = _mapped(raw: _raw());

      expect(callback.provider, 'google-ios');
      expect(callback.clientId, 'client-123.apps.example');
      expect(callback.scopes, ['openid', 'profile', 'email']);
    });

    test('defaults to empty when raw has no output array', () {
      final callback = _mapped();

      expect(callback.provider, isEmpty);
      expect(callback.clientId, isEmpty);
      expect(callback.scopes, isEmpty);
    });

    test('ignores non-string scopes rather than failing', () {
      final callback = _mapped(
        raw: <String?, Object?>{
          'output': <Object?>[
            <String?, Object?>{
              'name': 'scopes',
              'value': <Object?>['openid', 7, null],
            },
          ],
        },
      );

      expect(callback.scopes, ['openid']);
    });
  });

  group('authorize', () {
    test('sends the journeyId, node serial and callback index', () async {
      final hostApi = _FakeHostApi();

      await _withHost(hostApi, index: 1, nodeSerial: 9).authorize();

      expect(hostApi.lastJourneyId, 'journey-1');
      expect(hostApi.lastNodeSerial, 9);
      expect(hostApi.lastCallbackIndex, 1);
      expect(hostApi.lastRedirectUri, isNull);
    });

    test('passes a redirect URI that has a scheme', () async {
      final hostApi = _FakeHostApi();

      await _withHost(
        hostApi,
      ).authorize(redirectUri: ' com.example.app://callback ');

      expect(hostApi.lastRedirectUri, 'com.example.app://callback');
    });

    test('treats a blank redirect URI as none', () async {
      final hostApi = _FakeHostApi();

      await _withHost(hostApi).authorize(redirectUri: '  ');

      expect(hostApi.lastRedirectUri, isNull);
    });

    test(
      'rejects a redirect URI without a scheme before reaching native',
      () async {
        final hostApi = _FakeHostApi();

        await expectLater(
          _withHost(hostApi).authorize(redirectUri: 'callback'),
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
        expect(hostApi.authorizeCalls, 0);
      },
    );

    test(
      'callbacks from different nodes of one journey address their own node',
      () async {
        final hostApi = _FakeHostApi();
        final fromFirstNode = _withHost(hostApi, nodeSerial: 1);
        final fromSecondNode = _withHost(hostApi, nodeSerial: 2);

        await fromFirstNode.authorize();
        expect(hostApi.lastNodeSerial, 1);

        await fromSecondNode.authorize();
        expect(hostApi.lastNodeSerial, 2);

        await fromFirstNode.authorize();
        expect(hostApi.lastNodeSerial, 1);
      },
    );

    test(
      'a user cancel becomes a typed exception that reports isCancelled',
      () async {
        final hostApi = _FakeHostApi()
          ..error = PlatformException(
            code: ExternalIdpErrorCodes.cancelled,
            message: 'The user cancelled sign-in',
            details: 'cancelled',
          );

        await expectLater(
          _withHost(hostApi).authorize(),
          throwsA(
            isA<PingException>()
                .having((e) => e.isCancelled, 'isCancelled', isTrue)
                .having((e) => e.type, 'type', 'cancelled')
                .having(
                  (e) => e.message,
                  'message',
                  'The user cancelled sign-in',
                ),
          ),
        );
      },
    );

    test('a failed sign-in is not reported as a cancel', () async {
      final hostApi = _FakeHostApi()
        ..error = PlatformException(
          code: ExternalIdpErrorCodes.authorizeError,
          message: 'Sign-in failed',
          details: 'unknown',
        );

      await expectLater(
        _withHost(hostApi).authorize(),
        throwsA(
          isA<PingException>()
              .having((e) => e.isCancelled, 'isCancelled', isFalse)
              .having(
                (e) => e.code,
                'code',
                ExternalIdpErrorCodes.authorizeError,
              ),
        ),
      );
    });

    test('an unsupported provider is a typed unsupported error', () async {
      final hostApi = _FakeHostApi()
        ..error = PlatformException(
          code: ExternalIdpErrorCodes.unsupportedProvider,
          message: 'Unsupported provider: line',
          details: 'unsupported',
        );

      await expectLater(
        _withHost(hostApi).authorize(),
        throwsA(
          isA<PingException>().having((e) => e.type, 'type', 'unsupported'),
        ),
      );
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
          _withHost(hostApi).authorize(),
          throwsA(isA<PingException>().having((e) => e.type, 'type', 'state')),
        );
      },
    );

    test('a non-string details falls back to type unknown', () async {
      final hostApi = _FakeHostApi()
        ..error = PlatformException(
          code: ExternalIdpErrorCodes.authorizeError,
          details: 42,
        );

      await expectLater(
        _withHost(hostApi).authorize(),
        throwsA(isA<PingException>().having((e) => e.type, 'type', 'unknown')),
      );
    });
  });

  group('add-on contract', () {
    test(
      'submits nothing: toValue is null so next() carries the native token',
      () {
        expect(_mapped().toValue(), isNull);
      },
    );
  });
}
