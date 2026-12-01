/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

part of 'callback.dart';

/// Tells the user the journey is suspended — typically "check your email" — and holds it there:
/// there is nothing to submit. The journey continues only when the user opens the emailed link,
/// which the app feeds back through `JourneyClient.resume`. Contributes no value.
final class SuspendedTextOutputCallback extends Callback {
  /// Creates a suspended text output callback, parsing [messageType] into a
  /// [TextOutputMessageType].
  SuspendedTextOutputCallback({
    required super.type,
    required super.index,
    this.message = '',
    String? messageType,
  }) : messageType = TextOutputCallback._parseMessageType(messageType);

  /// The message text to display to the user.
  final String message;

  /// The classification of [message] (information, warning, error, etc.).
  final TextOutputMessageType messageType;

  @override
  CallbackValueMessage? toValue() => null;
}
