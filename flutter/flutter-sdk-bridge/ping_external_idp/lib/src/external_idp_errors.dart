/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:ping_core/ping_core.dart' show PingException;

/// The stable [PingException.code] values this package's calls fail with.
///
/// [PingException.type] refines a code: `state` (the journey has no active node, or has moved on
/// from the node the callback came from), `argument` (the node holds no such callback, or an
/// argument is invalid), `unsupported` (the provider has no handler linked), `cancelled` (the user
/// dismissed the sign-in) or `unknown`.
abstract final class ExternalIdpErrorCodes {
  /// The provider's sign-in failed for a reason other than the ones below.
  static const String authorizeError = 'EXTERNAL_IDP_AUTHORIZE_ERROR';

  /// The user cancelled the provider's sign-in. Not a failure of the app or the provider: the
  /// journey is still on the same node and the user can try again.
  static const String cancelled = 'EXTERNAL_IDP_CANCELLED';

  /// No handler is linked for the callback's provider, for example a provider name that is not
  /// Google, Facebook or Apple.
  static const String unsupportedProvider = 'EXTERNAL_IDP_UNSUPPORTED_PROVIDER';

  /// The journey has no active node, has moved on from the callback's node, or the node holds no
  /// callback at the requested index.
  static const String callbackNotFound = 'EXTERNAL_IDP_CALLBACK_NOT_FOUND';

  /// An argument is invalid, such as a blank provider name or a redirect URI without a scheme.
  static const String configError = 'EXTERNAL_IDP_CONFIG_ERROR';

  /// Android only: no usable activity was available to present the provider's sign-in. None had
  /// been seen yet, or the last one has finished or been destroyed.
  static const String activityUnavailable = 'EXTERNAL_IDP_ACTIVITY_UNAVAILABLE';
}

/// Convenience checks for the [PingException]s this package throws.
extension ExternalIdpException on PingException {
  /// Whether this exception means the user cancelled the provider's sign-in, as opposed to the
  /// sign-in failing. An app typically returns to its provider chooser instead of showing an error.
  bool get isCancelled => code == ExternalIdpErrorCodes.cancelled;
}
