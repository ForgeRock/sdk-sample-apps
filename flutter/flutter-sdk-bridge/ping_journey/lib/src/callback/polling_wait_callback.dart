/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

part of 'callback.dart';

/// Asks the client to wait for [waitTime] and then resubmit, without any user input — used for
/// out-of-band approvals (push, QR scan) and other server-side waits. Contributes no value.
final class PollingWaitCallback extends Callback {
  /// Creates a polling wait callback; [waitTime] is the server-specified delay.
  const PollingWaitCallback({
    required super.type,
    required super.index,
    this.message = '',
    this.waitTime = Duration.zero,
  });

  /// The message to show the user while waiting.
  final String message;

  /// How long to wait before resubmitting the node.
  final Duration waitTime;

  @override
  CallbackValueMessage? toValue() => null;
}
