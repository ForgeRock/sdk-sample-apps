/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ping_device_profile/ping_device_profile.dart';
import 'package:ping_device_profile/src/messages.g.dart';
import 'package:ping_journey/ping_journey.dart';
import 'package:ping_journey/src/node_mapper.dart';

/// Fake [PingDeviceProfileHostApi]: overrides every method instead of hitting a platform channel,
/// so [DeviceProfileCallback] can be exercised without a native bridge.
class _FakeHostApi extends PingDeviceProfileHostApi {
  String? lastJourneyId;
  int? lastNodeSerial;
  int? lastCallbackIndex;
  Map<String?, Object?>? collectResult;
  Object? collectError;

  @override
  Future<Map<String?, Object?>> collect(String journeyId, int nodeSerial, int callbackIndex) async {
    if (collectError != null) throw collectError!;
    lastJourneyId = journeyId;
    lastNodeSerial = nodeSerial;
    lastCallbackIndex = callbackIndex;
    return collectResult ?? <String?, Object?>{};
  }
}

CallbackMessage _message({int index = 0, Map<String?, Object?>? raw}) =>
    CallbackMessage(type: 'DeviceProfileCallback', index: index)..raw = raw;

/// Builds a callback bound to [hostApi] the way `NodeMapper` does after `PingDeviceProfile.registerWith`, so the
/// tests exercise the registered factory path rather than the constructor alone.
DeviceProfileCallback _mapped({int index = 0, Map<String?, Object?>? raw}) =>
    NodeMapper.mapCallback(_message(index: index, raw: raw), journeyId: 'journey-1', nodeSerial: 3)
        as DeviceProfileCallback;

DeviceProfileCallback _withHost(_FakeHostApi hostApi, {int index = 0, int nodeSerial = 3}) =>
    DeviceProfileCallback(_message(index: index), 'journey-1', nodeSerial, hostApi: hostApi);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Production does this through the plugin's `dartPluginClass` hook before `main()`.
  setUpAll(PingDeviceProfile.registerWith);

  group('registration', () {
    test('PingDeviceProfile.registerWith makes NodeMapper produce a DeviceProfileCallback', () {
      PingDeviceProfile.registerWith();

      final callback =
          NodeMapper.mapCallback(_message()..prompt = 'Collecting', journeyId: 'journey-9', nodeSerial: 4)
              as DeviceProfileCallback;

      expect(callback.journeyId, 'journey-9');
      expect(callback.nodeSerial, 4);
      expect(callback.prompt, 'Collecting');
    });

    test('PingDeviceProfile.registerWith is idempotent', () {
      PingDeviceProfile.registerWith();
      PingDeviceProfile.registerWith();

      expect(
        NodeMapper.mapCallback(_message(), journeyId: 'j', nodeSerial: 1),
        isA<DeviceProfileCallback>(),
      );
    });
  });

  group('display fields from raw', () {
    test('parses metadata, location and message from the output array', () {
      final callback = _mapped(
        raw: <String?, Object?>{
          'output': <Object?>[
            <String?, Object?>{'name': 'metadata', 'value': true},
            <String?, Object?>{'name': 'location', 'value': false},
            <String?, Object?>{'name': 'message', 'value': 'Profiling your device'},
          ],
        },
      );

      expect(callback.metadata, isTrue);
      expect(callback.location, isFalse);
      expect(callback.message, 'Profiling your device');
    });

    test('defaults to false/empty when raw has no output array', () {
      final callback = _mapped();

      expect(callback.metadata, isFalse);
      expect(callback.location, isFalse);
      expect(callback.message, isEmpty);
    });

    test('defaults to false when a flag is absent from the output array', () {
      final callback = _mapped(
        raw: <String?, Object?>{
          'output': <Object?>[
            <String?, Object?>{'name': 'metadata', 'value': true},
          ],
        },
      );

      expect(callback.metadata, isTrue);
      expect(callback.location, isFalse);
    });
  });

  group('collect', () {
    test('calls the host API with the journeyId, the node serial and the callback index', () async {
      final hostApi = _FakeHostApi()
        ..collectResult = <String?, Object?>{'identifier': 'device-1'};
      final callback = _withHost(hostApi, index: 2, nodeSerial: 9);

      final profile = await callback.collect();

      expect(hostApi.lastJourneyId, 'journey-1');
      expect(hostApi.lastNodeSerial, 9);
      expect(hostApi.lastCallbackIndex, 2);
      expect(profile, {'identifier': 'device-1'});
    });

    test('callbacks from different nodes of one journey address their own node', () async {
      // The looped-back tree: the same type at the same index on a later node. Each callback must
      // send the serial of the node it came from, never the latest one.
      final hostApi = _FakeHostApi();
      final fromFirstNode = _withHost(hostApi, nodeSerial: 1);
      final fromSecondNode = _withHost(hostApi, nodeSerial: 2);

      await fromFirstNode.collect();
      expect(hostApi.lastNodeSerial, 1);

      await fromSecondNode.collect();
      expect(hostApi.lastNodeSerial, 2);

      // The first callback still addresses the first node, so native can reject it as stale.
      await fromFirstNode.collect();
      expect(hostApi.lastNodeSerial, 1);
    });

    test('a node the Journey has moved on from is rejected with a typed state error', () async {
      final hostApi = _FakeHostApi()
        ..collectError = PlatformException(
          code: 'DEVICE_PROFILE_COLLECT_ERROR',
          message: 'The callback belongs to a node that is no longer active',
          details: 'state',
        );

      await expectLater(
        _withHost(hostApi).collect(),
        throwsA(
          isA<PingException>()
              .having((e) => e.type, 'type', 'state')
              .having((e) => e.message, 'message', contains('no longer active')),
        ),
      );
    });

    test('returns a nested profile as plain JSON-shaped maps and lists', () async {
      // The platform channel decodes nested maps as `Map<Object?, Object?>`; Pigeon's generated
      // `collect` only re-types the top-level map. Mirror that, so the test sees what an app does.
      final hostApi = _FakeHostApi()
        ..collectResult = <String?, Object?>{
          'identifier': 'device-1',
          'metadata': <Object?, Object?>{
            'model': 'Pixel 8',
            'hardware': <Object?, Object?>{'cpu': 'arm64'},
          },
          'sensors': <Object?>[
            <Object?, Object?>{'name': 'gps'},
          ],
        };
      final callback = _withHost(hostApi);

      final profile = await callback.collect();

      expect(profile['identifier'], 'device-1');
      // Typed casts, not raw `Map`/`List`: a raw cast succeeds on any map and hides the problem.
      final metadata = profile['metadata'] as Map<String, Object?>;
      expect(metadata['model'], 'Pixel 8');
      expect((metadata['hardware'] as Map<String, Object?>)['cpu'], 'arm64');
      final sensors = profile['sensors'] as List<Object?>;
      expect((sensors.first as Map<String, Object?>)['name'], 'gps');
    });

    test('a PlatformException becomes a typed PingException', () async {
      final hostApi = _FakeHostApi()
        ..collectError = PlatformException(
          code: 'DEVICE_PROFILE_COLLECT_ERROR',
          message: 'denied',
          details: 'permission',
        );
      final callback = _withHost(hostApi);

      await expectLater(
        callback.collect(),
        throwsA(
          isA<PingException>()
            .having((e) => e.code, 'code', 'DEVICE_PROFILE_COLLECT_ERROR')
            .having((e) => e.type, 'type', 'permission')
            .having((e) => e.message, 'message', 'denied'),
        ),
      );
    });

    test('a non-string details falls back to type unknown', () async {
      final hostApi = _FakeHostApi()
        ..collectError = PlatformException(code: 'DEVICE_PROFILE_COLLECT_ERROR', details: 42);
      final callback = _withHost(hostApi);

      await expectLater(
        callback.collect(),
        throwsA(isA<PingException>().having((e) => e.type, 'type', 'unknown')),
      );
    });
  });

  group('add-on contract', () {
    test('submits nothing: toValue is null so next() carries the native result', () {
      final callback = _mapped();

      expect(callback.toValue(), isNull);
    });
  });
}
