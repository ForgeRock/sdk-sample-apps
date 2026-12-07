/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

part of 'callback.dart';

/// Asks the user to pick one of a fixed set of options (e.g. Yes / No / Cancel) and submits that
/// choice immediately — unlike [ChoiceCallback], it has no separate Next step.
final class ConfirmationCallback extends Callback {
  /// Creates a confirmation callback, parsing [messageType] into a [TextOutputMessageType].
  ConfirmationCallback({
    required super.type,
    required super.index,
    super.prompt,
    this.options = const [],
    String? messageType,
    this.selectedIndex,
  }) : messageType = TextOutputCallback._parseMessageType(messageType);

  /// The labels of the options the user can choose from.
  final List<String> options;

  /// The classification of [prompt] (information, warning, error).
  final TextOutputMessageType messageType;

  /// The index into [options] the user picked, or `null` until they choose.
  int? selectedIndex;

  @override
  CallbackValueMessage? toValue() => selectedIndex == null
      ? null
      : CallbackValueMessage(type: type, index: index, value: selectedIndex);
}
