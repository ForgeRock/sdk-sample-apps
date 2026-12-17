/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_journey/data/journey_repository.dart';
import 'package:ping_device_profile/ping_device_profile.dart';
// The generated host API is not part of the package's public surface; tests substitute it so the
// callback runs without a native bridge, as the package's own tests do.
// ignore: implementation_imports
import 'package:ping_device_profile/src/messages.g.dart';
import 'package:ping_journey/ping_journey.dart';

/// Stands in for the native bridge: records what the callback asks of it, and can be made to fail
/// or to hold an answer back.
class FakeDeviceProfileHostApi extends PingDeviceProfileHostApi {
  /// How many times `collect` was called.
  int collectCalls = 0;

  /// One entry is consumed per `collect` call; an entry that is an error is thrown. When the queue
  /// is empty the call succeeds.
  final collectOutcomes = <Object?>[];

  /// Holds every `collect` answer back until completed, to model a collection still running.
  Completer<void>? gate;

  @override
  Future<Map<String?, Object?>> collect(
    String journeyId,
    int nodeSerial,
    int callbackIndex,
  ) async {
    collectCalls++;
    await gate?.future;
    if (collectOutcomes.isNotEmpty) {
      final outcome = collectOutcomes.removeAt(0);
      if (outcome != null) throw outcome;
    }
    return <String?, Object?>{};
  }
}

/// A `DeviceProfileCallback` bound to [hostApi], built the way `NodeMapper` builds one, carrying
/// the server's [message] when given.
DeviceProfileCallback deviceProfileCallback(
  FakeDeviceProfileHostApi hostApi, {
  String? message,
}) => DeviceProfileCallback(
  CallbackMessage(type: 'DeviceProfileCallback', index: 0)
    ..raw = <String?, Object?>{
      'output': <Object?>[
        if (message != null)
          <String?, Object?>{'name': 'message', 'value': message},
      ],
    },
  'journey-1',
  1,
  hostApi: hostApi,
);

/// A node of `journey-1` holding [callbacks].
ContinueNode deviceProfileNode(List<Callback> callbacks) =>
    ContinueNode(journeyId: 'journey-1', callbacks: callbacks);

/// A repository that starts a journey on [firstNode], answers every `next` with [nextNode] and
/// records the nodes it was asked to submit.
class RecordingRepository extends JourneyRepository {
  RecordingRepository(this.firstNode, {JourneyNode? nextNode})
    : nextNode = nextNode ?? SuccessNode();

  final JourneyNode firstNode;
  final JourneyNode nextNode;

  /// The nodes `next` was called with.
  final submitted = <ContinueNode>[];

  @override
  Future<JourneyNode> startJourney(String journeyName) async => firstNode;

  @override
  Future<JourneyNode> next(ContinueNode node) async {
    submitted.add(node);
    return nextNode;
  }
}

/// What the native bridge throws when the collection fails. `DeviceProfileCallback.collect` turns it
/// into a `PingException`, as it does for the real platform channel.
PlatformException failedCollection() => PlatformException(
  code: 'DEVICE_PROFILE_COLLECT_ERROR',
  message: 'Location access was denied',
  details: 'unknown',
);
