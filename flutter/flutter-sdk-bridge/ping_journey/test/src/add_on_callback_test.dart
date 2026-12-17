/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:ping_journey/ping_journey.dart';
import 'package:ping_journey/src/node_mapper.dart';

/// A minimal add-on callback, as an add-on package would declare it.
final class _FakeAddOnCallback extends AddOnCallback {
  _FakeAddOnCallback(super.message, super.journeyId, super.nodeSerial);
}

CallbackMessage _message(
  String type, {
  int index = 0,
  String? prompt,
  Map<String?, Object?>? raw,
}) => CallbackMessage(type: type, index: index)
  ..prompt = prompt
  ..raw = raw;

const _journeyId = 'journey-1';
const _nodeSerial = 7;

Callback _mapCallback(CallbackMessage message) => NodeMapper.mapCallback(
  message,
  journeyId: _journeyId,
  nodeSerial: _nodeSerial,
);

void main() {
  // The add-on registry is process-wide, so every test uses a type name of its own.
  group('Callback.registerAddOn', () {
    test(
      'an unregistered type still maps to the placeholder TextOutputCallback',
      () {
        final callback = _mapCallback(_message('UnregisteredAddOnCallback'));

        expect(callback, isA<TextOutputCallback>());
        expect(
          (callback as TextOutputCallback).message,
          'Unsupported callback: UnregisteredAddOnCallback',
        );
      },
    );

    test('a registered type maps to the add-on subclass', () {
      Callback.registerAddOn('MapsAddOnCallback', _FakeAddOnCallback.new);

      final callback = _mapCallback(
        _message('MapsAddOnCallback', index: 2, prompt: 'Collecting'),
      );

      expect(callback, isA<AddOnCallback>());
      expect(callback, isA<_FakeAddOnCallback>());
      expect(callback.type, 'MapsAddOnCallback');
      expect(callback.index, 2);
      expect(callback.prompt, 'Collecting');
    });

    test(
      'the add-on callback carries the journeyId and node serial of its node',
      () {
        Callback.registerAddOn(
          'JourneyIdAddOnCallback',
          (message, journeyId, nodeSerial) =>
              _FakeAddOnCallback(message, journeyId, nodeSerial),
        );

        final node =
            NodeMapper.map(
                  NodeMessage(type: NodeType.continueNode)
                    ..nodeSerial = 42
                    ..callbacks = [_message('JourneyIdAddOnCallback')],
                  'journey-42',
                )
                as ContinueNode;

        final callback = node.callbacks.single as AddOnCallback;
        expect(callback.journeyId, 'journey-42');
        expect(callback.nodeSerial, 42);
        expect(node.nodeSerial, 42, reason: 'the node and its callbacks agree');
      },
    );

    test('two nodes of one journey give their callbacks different serials', () {
      Callback.registerAddOn('TwoNodesAddOnCallback', _FakeAddOnCallback.new);
      ContinueNode nodeWithSerial(int serial) =>
          NodeMapper.map(
                NodeMessage(type: NodeType.continueNode)
                  ..nodeSerial = serial
                  ..callbacks = [_message('TwoNodesAddOnCallback')],
                'journey-1',
              )
              as ContinueNode;

      // The looped-back tree: the same callback type at the same index, on a later node.
      final first = nodeWithSerial(1).callbacks.single as AddOnCallback;
      final second = nodeWithSerial(2).callbacks.single as AddOnCallback;

      expect(first.index, second.index);
      expect(first.journeyId, second.journeyId);
      expect(first.nodeSerial, isNot(second.nodeSerial));
    });

    test(
      'a continue node message with no serial maps to the unknown serial',
      () {
        Callback.registerAddOn('NoSerialAddOnCallback', _FakeAddOnCallback.new);

        final node =
            NodeMapper.map(
                  NodeMessage(type: NodeType.continueNode)
                    ..callbacks = [_message('NoSerialAddOnCallback')],
                  'journey-1',
                )
                as ContinueNode;

        // Native serials start at 1, so this can never match the active node.
        expect(node.nodeSerial, ContinueNode.unknownNodeSerial);
        expect((node.callbacks.single as AddOnCallback).nodeSerial, -1);
      },
    );

    test(
      'raw carries the native JSON with nested maps and lists normalized',
      () {
        Callback.registerAddOn('RawAddOnCallback', _FakeAddOnCallback.new);

        final callback =
            _mapCallback(
                  _message(
                    'RawAddOnCallback',
                    raw: <String?, Object?>{
                      'type': 'RawAddOnCallback',
                      'output': <Object?>[
                        <Object?, Object?>{'name': 'metadata', 'value': true},
                      ],
                    },
                  ),
                )
                as AddOnCallback;

        expect(callback.raw['type'], 'RawAddOnCallback');
        final output = callback.raw['output']! as List<Object?>;
        expect(output.single, isA<Map<String, Object?>>());
        expect((output.single! as Map<String, Object?>)['name'], 'metadata');
      },
    );

    test('raw is empty when the message carries none', () {
      Callback.registerAddOn('NoRawAddOnCallback', _FakeAddOnCallback.new);

      final callback =
          _mapCallback(_message('NoRawAddOnCallback')) as AddOnCallback;

      expect(callback.raw, isEmpty);
    });

    test('an add-on callback submits nothing by default', () {
      Callback.registerAddOn('ValueAddOnCallback', _FakeAddOnCallback.new);

      final callback = _mapCallback(_message('ValueAddOnCallback'));

      expect(callback.toValue(), isNull);
    });

    test('a later registration for the same type replaces the earlier one', () {
      Callback.registerAddOn('ReplacedAddOnCallback', _FakeAddOnCallback.new);
      Callback.registerAddOn('ReplacedAddOnCallback', _OtherAddOnCallback.new);

      expect(
        _mapCallback(_message('ReplacedAddOnCallback')),
        isA<_OtherAddOnCallback>(),
      );
    });

    // Every core wire type `CallbackType` declares, listed by hand. Looping over `CallbackType.all`
    // can only check what is already in the set, so it could never notice a constant that was not
    // added to it. When a core constant is added to `CallbackType`, add it here as well as to `all`.
    const coreTypes = <String>[
      CallbackType.nameCallback,
      CallbackType.passwordCallback,
      CallbackType.validatedUsernameCallback,
      CallbackType.validatedPasswordCallback,
      CallbackType.validatedCreateUsernameCallback,
      CallbackType.validatedCreatePasswordCallback,
      CallbackType.choiceCallback,
      CallbackType.kbaCreateCallback,
      CallbackType.termsAndConditionsCallback,
      CallbackType.textInputCallback,
      CallbackType.textOutputCallback,
      CallbackType.suspendedTextOutputCallback,
      CallbackType.confirmationCallback,
      CallbackType.pollingWaitCallback,
      CallbackType.stringAttributeInputCallback,
      CallbackType.numberAttributeInputCallback,
      CallbackType.booleanAttributeInputCallback,
    ];

    test('CallbackType.all holds every core callback type', () {
      expect(CallbackType.all, containsAll(coreTypes));
      expect(CallbackType.all, hasLength(coreTypes.length));
    });

    test('a core callback type cannot be registered as an add-on', () {
      for (final type in coreTypes) {
        expect(
          () => Callback.registerAddOn(type, _FakeAddOnCallback.new),
          throwsArgumentError,
          reason: type,
        );
      }
    });

    test('the flow-control callback types cannot be registered as add-ons', () {
      expect(
        () => Callback.registerAddOn(
          CallbackType.confirmationCallback,
          _FakeAddOnCallback.new,
        ),
        throwsArgumentError,
      );
      expect(
        () => Callback.registerAddOn(
          CallbackType.pollingWaitCallback,
          _FakeAddOnCallback.new,
        ),
        throwsArgumentError,
      );
    });

    test('a core type is not routed to the registry', () {
      final callback = _mapCallback(
        _message(CallbackType.nameCallback, prompt: 'User Name'),
      );

      expect(callback, isA<NameCallback>());
    });

    test(
      'an error thrown by the factory propagates instead of falling back',
      () {
        Callback.registerAddOn(
          'ThrowingAddOnCallback',
          (message, journeyId, nodeSerial) => throw StateError('bad add-on'),
        );

        expect(
          () => _mapCallback(_message('ThrowingAddOnCallback')),
          throwsStateError,
        );
      },
    );

    test(
      'a node mixes core and add-on callbacks, indexing each type separately',
      () {
        Callback.registerAddOn('NodeAddOnCallback', _FakeAddOnCallback.new);

        final node =
            NodeMapper.map(
                  NodeMessage(type: NodeType.continueNode)
                    ..callbacks = [
                      _message('NameCallback'),
                      _message('NodeAddOnCallback', index: 0),
                      _message('NodeAddOnCallback', index: 1),
                    ],
                  'journey-1',
                )
                as ContinueNode;

        expect(node.callbacks, hasLength(3));
        expect(node.callbacks[0], isA<NameCallback>());
        expect(node.callbacks[1], isA<AddOnCallback>());
        expect(node.callbacks[2].index, 1);
        expect(
          node.callbacks
              .map((callback) => callback.toValue())
              .whereType<CallbackValueMessage>(),
          hasLength(1),
          reason: 'only the NameCallback contributes a value to next()',
        );
      },
    );
  });
}

final class _OtherAddOnCallback extends AddOnCallback {
  _OtherAddOnCallback(super.message, super.journeyId, super.nodeSerial);
}
