/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

/// PingAM `/authenticate` response bodies for the External IdP callbacks, for use with
/// [MockAmServer].
///
/// The callback shapes follow what the native SDKs parse (and what the legacy SDKs' own test
/// fixtures carry): a `SelectIdPCallback` lists `providers` — each a provider name plus a
/// web-oriented `uiConfig`, with the local-authentication entry carrying none — and an
/// `IdPCallback` names the one provider to sign in with. As with every callback, the `input`
/// entry names matter: the native SDK copies them positionally when it fills the value in.
abstract final class IdpFixtures {
  /// A stand-in for AM's opaque `authId` continuation token.
  static const authId = 'mock-auth-id-token';

  /// The chooser: a `SelectIdPCallback` offering [providers] plus local authentication.
  static Map<String, Object?> chooserNode({
    List<String> providers = const <String>['google', 'facebook', 'apple'],
  }) => _continueNode(
    header: 'Sign In',
    description: 'Choose how to sign in',
    stage: 'SelectIdP',
    callbacks: <Map<String, Object?>>[
      _callback(
        'SelectIdPCallback',
        id: 0,
        output: <String, Object?>{
          'providers': <Object?>[
            for (final provider in providers)
              <String, Object?>{
                'provider': provider,
                'uiConfig': <String, Object?>{
                  'buttonDisplayName': _capitalised(provider),
                  'iconClass': 'fa-$provider',
                },
              },
            <String, Object?>{'provider': 'localAuthentication'},
          ],
          'value': '',
        },
        input: <String, Object?>{'IDToken1': ''},
      ),
    ],
  );

  /// The sign-in page that follows the chooser: an `IdPCallback` for [provider].
  static Map<String, Object?> signInNode({
    String provider = 'google',
    String clientId = 'mock-client-id.apps.example.com',
    List<String> scopes = const <String>['openid', 'profile', 'email'],
  }) => _continueNode(
    header: 'Sign In',
    description: 'Signing in with $provider',
    stage: 'IdP',
    callbacks: <Map<String, Object?>>[
      _callback(
        'IdPCallback',
        id: 0,
        output: <String, Object?>{
          'provider': provider,
          'clientId': clientId,
          'redirectUri': 'https://tenant.example/callback',
          'scopes': scopes,
          'nonce': 'mock-nonce',
          'acrValues': <Object?>[],
          'request': '',
          'requestUri': '',
        },
        input: <String, Object?>{'IDToken1token': '', 'IDToken1token_type': ''},
      ),
    ],
  );

  /// A terminal success response.
  static Map<String, Object?> success({String tokenId = 'mock-sso-token'}) =>
      <String, Object?>{
        'tokenId': tokenId,
        'successUrl': '/am/console',
        'realm': '/',
      };

  static String _capitalised(String value) =>
      value.isEmpty ? value : value[0].toUpperCase() + value.substring(1);

  static Map<String, Object?> _continueNode({
    required List<Map<String, Object?>> callbacks,
    String? header,
    String? description,
    String? stage,
  }) => <String, Object?>{
    'authId': authId,
    'header': ?header,
    'description': ?description,
    'stage': ?stage,
    'callbacks': callbacks,
  };

  static Map<String, Object?> _callback(
    String type, {
    required int id,
    required Map<String, Object?> output,
    required Map<String, Object?> input,
  }) => <String, Object?>{
    'type': type,
    'output': <Object?>[
      for (final entry in output.entries)
        <String, Object?>{'name': entry.key, 'value': entry.value},
    ],
    'input': <Object?>[
      for (final entry in input.entries)
        <String, Object?>{'name': entry.key, 'value': entry.value},
    ],
    '_id': id,
  };
}
