/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'callback/callback.dart';
import 'callback_type.dart';
import 'journey_node.dart';
import 'messages.g.dart';

/// Re-inflates wire messages (Pigeon-generated) into the Dart sealed [JourneyNode]/[Callback]
/// hierarchies.
class NodeMapper {
  const NodeMapper._();

  /// Maps a [NodeMessage] to the matching [JourneyNode] subtype. [journeyId] is injected (it's
  /// not carried on the wire node itself) so [ContinueNode] can address a later `next()` call.
  ///
  /// A continue node's [NodeMessage.nodeSerial] is passed on to the node and to each of its
  /// callbacks, so an add-on callback can say which node it came from. A message that carries none
  /// maps to [ContinueNode.unknownNodeSerial], which never matches the active node.
  static JourneyNode map(NodeMessage message, String journeyId) =>
      switch (message.type) {
        NodeType.continueNode => ContinueNode(
          journeyId: journeyId,
          nodeSerial: message.nodeSerial ?? ContinueNode.unknownNodeSerial,
          header: message.header,
          description: message.pageDescription,
          stage: message.stage,
          callbacks:
              message.callbacks
                  ?.whereType<CallbackMessage>()
                  .map(
                    (callback) => mapCallback(
                      callback,
                      journeyId: journeyId,
                      nodeSerial:
                          message.nodeSerial ?? ContinueNode.unknownNodeSerial,
                    ),
                  )
                  .toList() ??
              const [],
        ),
        NodeType.successNode => SuccessNode(sessionToken: message.sessionToken),
        NodeType.errorNode => ErrorNode(
          message: message.message ?? '',
          status: message.status,
        ),
        NodeType.failureNode => FailureNode(
          cause: message.cause ?? 'Unknown failure',
        ),
      };

  /// Maps a [CallbackMessage] to the matching [Callback] subtype, keyed by its native class-name
  /// [CallbackMessage.type]. A type no core case matches goes to the add-on registry
  /// ([Callback.registerAddOn]); if none is registered, the `_` case below renders it as a generic
  /// [TextOutputCallback] with a placeholder message instead of dropping it.
  /// [CallbackMessage.raw] (the native callback's full JSON) is still populated on the wire for
  /// these types, for debugging/diagnostic purposes and for add-on callbacks to read.
  ///
  /// [journeyId] and [nodeSerial] are required, with no default: an add-on callback uses them to
  /// address its live native callback, so an empty or guessed id would only fail later with
  /// "instance not found", and a guessed serial would address the wrong node.
  static Callback mapCallback(
    CallbackMessage message, {
    required String journeyId,
    required int nodeSerial,
  }) => switch (message.type) {
    CallbackType.nameCallback => NameCallback(
      type: message.type,
      index: message.index,
      prompt: message.prompt,
      name: message.value as String? ?? '',
    ),
    CallbackType.passwordCallback => PasswordCallback(
      type: message.type,
      index: message.index,
      prompt: message.prompt,
    ),
    CallbackType.validatedUsernameCallback ||
    CallbackType.validatedCreateUsernameCallback => ValidatedUsernameCallback(
      type: message.type,
      index: message.index,
      prompt: message.prompt,
      username: message.value as String? ?? '',
      validateOnly: message.validateOnly ?? false,
      policies: message.policies?.cast<String, Object?>(),
      failedPolicies: _castFailedPolicies(message.failedPolicies),
    ),
    CallbackType.validatedPasswordCallback ||
    CallbackType.validatedCreatePasswordCallback => ValidatedPasswordCallback(
      type: message.type,
      index: message.index,
      prompt: message.prompt,
      echoOn: message.echoOn ?? false,
      validateOnly: message.validateOnly ?? false,
      policies: message.policies?.cast<String, Object?>(),
      failedPolicies: _castFailedPolicies(message.failedPolicies),
    ),
    CallbackType.choiceCallback => ChoiceCallback(
      type: message.type,
      index: message.index,
      prompt: message.prompt,
      choices: message.choices?.whereType<String>().toList() ?? const [],
      defaultChoice: message.defaultChoice ?? 0,
      selectedIndex: message.selectedIndex,
    ),
    CallbackType.kbaCreateCallback => KbaCreateCallback(
      type: message.type,
      index: message.index,
      prompt: message.prompt,
      predefinedQuestions:
          message.predefinedQuestions?.whereType<String>().toList() ?? const [],
      selectedQuestion: message.selectedQuestion ?? '',
      selectedAnswer: message.selectedAnswer ?? '',
      allowUserDefinedQuestions: message.allowUserDefinedQuestions ?? false,
    ),
    CallbackType.termsAndConditionsCallback => TermsAndConditionsCallback(
      type: message.type,
      index: message.index,
      version: message.version ?? '',
      terms: message.terms ?? '',
      createDate: message.createDate ?? '',
      accepted: message.accepted ?? false,
    ),
    CallbackType.textInputCallback => TextInputCallback(
      type: message.type,
      index: message.index,
      prompt: message.prompt,
      defaultText: message.defaultText ?? '',
      text: message.value as String?,
    ),
    CallbackType.textOutputCallback => TextOutputCallback(
      type: message.type,
      index: message.index,
      message: message.message ?? '',
      messageType: message.messageType,
    ),
    CallbackType.suspendedTextOutputCallback => SuspendedTextOutputCallback(
      type: message.type,
      index: message.index,
      message: message.message ?? '',
      messageType: message.messageType,
    ),
    CallbackType.confirmationCallback => ConfirmationCallback(
      type: message.type,
      index: message.index,
      prompt: message.prompt,
      options: message.choices?.whereType<String>().toList() ?? const [],
      messageType: message.messageType,
    ),
    CallbackType.pollingWaitCallback => PollingWaitCallback(
      type: message.type,
      index: message.index,
      message: message.message ?? '',
      waitTime: Duration(milliseconds: message.waitTimeMillis ?? 0),
    ),
    CallbackType.stringAttributeInputCallback => StringAttributeInputCallback(
      type: message.type,
      index: message.index,
      prompt: message.prompt,
      name: message.name ?? '',
      required: message.required ?? false,
      value: message.value as String? ?? '',
      validateOnly: message.validateOnly ?? false,
      policies: message.policies?.cast<String, Object?>(),
      failedPolicies: _castFailedPolicies(message.failedPolicies),
    ),
    CallbackType.numberAttributeInputCallback => NumberAttributeInputCallback(
      type: message.type,
      index: message.index,
      prompt: message.prompt,
      name: message.name ?? '',
      required: message.required ?? false,
      value: (message.value as num?)?.toDouble() ?? 0,
      validateOnly: message.validateOnly ?? false,
      policies: message.policies?.cast<String, Object?>(),
      failedPolicies: _castFailedPolicies(message.failedPolicies),
    ),
    CallbackType.booleanAttributeInputCallback => BooleanAttributeInputCallback(
      type: message.type,
      index: message.index,
      prompt: message.prompt,
      name: message.name ?? '',
      required: message.required ?? false,
      value: message.value as bool? ?? false,
      validateOnly: message.validateOnly ?? false,
      policies: message.policies?.cast<String, Object?>(),
      failedPolicies: _castFailedPolicies(message.failedPolicies),
    ),
    _ =>
      Callback.tryFromAddOn(message, journeyId, nodeSerial) ??
          TextOutputCallback(
            type: message.type,
            index: message.index,
            message:
                message.message ??
                message.prompt ??
                'Unsupported callback: ${message.type}',
          ),
  };

  static List<Map<String, Object?>> _castFailedPolicies(List<Object?>? raw) =>
      raw
          ?.whereType<Map<Object?, Object?>>()
          .map((m) => m.cast<String, Object?>())
          .toList() ??
      const [];
}
