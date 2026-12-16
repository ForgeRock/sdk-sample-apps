/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

/// One entry in a [SelectIdpCallback]'s provider list: an identity provider the server offers, or
/// the journey's own username-and-password path.
///
/// [provider] is the provider's name in the server's Social Identity Provider Service, such as
/// `google-ios`. Native routes a provider to Google, Facebook or Apple by whether its name
/// contains that word, so the suffix is the deployment's own convention.
final class IdpProvider {
  /// Creates a provider entry.
  const IdpProvider({
    required this.provider,
    required this.displayName,
    this.uiConfig = const <String, Object?>{},
  });

  /// Reads one entry of the callback's `providers` array, or returns `null` if it has no provider
  /// name.
  ///
  /// The display name comes from `uiConfig.buttonDisplayName`, and falls back to the provider name
  /// when the server sends none.
  static IdpProvider? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final name = json['provider'];
    if (name is! String || name.isEmpty) return null;
    final rawConfig = json['uiConfig'];
    final uiConfig = rawConfig is Map<String, Object?>
        ? Map<String, Object?>.unmodifiable(rawConfig)
        : const <String, Object?>{};
    final buttonName = uiConfig['buttonDisplayName'];
    return IdpProvider(
      provider: name,
      displayName: buttonName is String && buttonName.isNotEmpty
          ? buttonName
          : name,
      uiConfig: uiConfig,
    );
  }

  /// The provider name the server uses for the journey's own username-and-password path, offered
  /// next to the social providers when the Select Identity Provider node includes local
  /// authentication.
  static const String localAuthentication = 'localAuthentication';

  /// The provider's name, as sent back to the server by [SelectIdpCallback.select].
  final String provider;

  /// What to show the user: the server's `buttonDisplayName`, or [provider] when there is none.
  ///
  /// For [localAuthentication] the server sends no display name at all, so this is the plain
  /// provider name and an app should show its own label instead (see [isLocalAuthentication]).
  final String displayName;

  /// The provider's raw `uiConfig` from the server: button image and CSS, icon class and similar
  /// web-oriented hints. Empty when the server sends none.
  final Map<String, Object?> uiConfig;

  /// Whether this entry is the journey's own username-and-password path rather than a social
  /// provider.
  bool get isLocalAuthentication => provider == localAuthentication;

  @override
  String toString() => 'IdpProvider($provider, displayName: $displayName)';
}
