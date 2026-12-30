/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:ping_journey/ping_journey.dart';

import 'idp_callback.dart';
import 'select_idp_callback.dart';

/// The server's wire type for [SelectIdpCallback]. The casing is the server's own.
const String _selectIdpCallbackType = 'SelectIdPCallback';

/// The server's wire type for [IdpCallback]. The casing is the server's own.
const String _idpCallbackType = 'IdPCallback';

/// The package registrant: registers everything this package contributes to the Dart side of the
/// bridge.
///
/// The plugin's `dartPluginClass` points here, so Flutter's generated plugin registrant calls
/// [registerWith] before `main()` on both platforms and apps need no setup code.
class PingExternalIdp {
  const PingExternalIdp._();

  /// Registers this package's callback types with `ping_journey`'s add-on callback registry:
  /// [SelectIdpCallback] under the server's `SelectIdPCallback` type and [IdpCallback] under
  /// `IdPCallback`.
  ///
  /// Called automatically at app startup through the plugin's `dartPluginClass` hook. Calling it
  /// again is harmless — a later registration replaces the earlier one.
  static void registerWith() {
    Callback.registerAddOn(_selectIdpCallbackType, SelectIdpCallback.new);
    Callback.registerAddOn(_idpCallbackType, IdpCallback.new);
  }
}
