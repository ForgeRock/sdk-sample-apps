/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:flutter/services.dart';
import 'package:ping_core/ping_core.dart' show PingException;

/// The value of the field [name] in a callback's JSON `output` array, or `null` if it is absent.
///
/// The server sends a callback's fields as `{name, value}` pairs in `output`, not as top-level JSON
/// keys, and the native SDKs hand that JSON over unchanged as `AddOnCallback.raw`.
Object? outputField(Map<String, Object?> raw, String name) {
  final output = raw['output'];
  if (output is! List<Object?>) return null;
  for (final entry in output) {
    if (entry is Map<String, Object?> && entry['name'] == name) {
      return entry['value'];
    }
  }
  return null;
}

/// Runs a host-API call and turns the platform channel's [PlatformException] into the typed
/// [PingException] every bridge package throws: `code` from the native error code and `type` from
/// its `details`, which the native error mapper fills in.
Future<T> guardHostCall<T>(Future<T> Function() body) async {
  try {
    return await body();
  } on PlatformException catch (error) {
    throw PingException(
      error.code,
      error.details is String ? error.details as String : 'unknown',
      error.message ?? 'Unknown external IdP error',
    );
  }
}
