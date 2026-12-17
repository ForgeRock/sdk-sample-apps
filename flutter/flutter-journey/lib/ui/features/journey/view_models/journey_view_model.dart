/*
 * Copyright (c) 2026 Ping Identity Corporation. All rights reserved.
 *
 * This software may be modified and distributed under the terms
 * of the MIT license. See the LICENSE file for details.
 */

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:ping_device_profile/ping_device_profile.dart';
import 'package:ping_journey/ping_journey.dart';

import 'package:flutter_journey/data/journey_repository.dart';

/// Drives a single Journey run: current [node], [loading] state, and any top-level [error].
/// Analog of the native samples' `JourneyViewModel` (Kotlin `JourneyViewModel.kt` /
/// SwiftUI `JourneyViewModel.swift`) — dumb state holder; node-type dispatch happens in the View.
class JourneyViewModel extends ChangeNotifier {
  JourneyViewModel({required this._repository});

  final JourneyRepository _repository;

  JourneyNode? _node;
  bool _loading = false;
  String? _error;

  /// Completes when the request currently in flight finishes; null when idle.
  Completer<void>? _inFlight;

  JourneyNode? get node => _node;
  bool get loading => _loading;
  String? get error => _error;

  /// Every request method below returns `true` if the request ran (check [error] for whether it
  /// succeeded) and `false` if it was ignored — because another request was already in flight, or
  /// there was no node to continue. Callers must not navigate on `false`.
  Future<bool> startJourney(String name) =>
      _run(() => _repository.startJourney(name));

  Future<bool> next() {
    final current = _node;
    if (current is! ContinueNode) return Future.value(false);
    return _run(() => _repository.next(current));
  }

  /// Runs the device profile collection for [callback] and advances the journey — one automatic
  /// step, since there is nothing for the user to fill in. Goes through [_run] so a collection
  /// failure surfaces in the same error banner as any other step.
  Future<bool> collectDeviceProfile(DeviceProfileCallback callback) {
    final current = _node;
    if (current is! ContinueNode) return Future.value(false);
    return _run(() async {
      await callback.collect();
      return _repository.next(current);
    });
  }

  /// Continues a suspended journey from [uri] — the link emailed by an Email Suspend node. On a
  /// stale or malformed link [error] is set and [node] is left as it was.
  ///
  /// A resume replaces whatever node is current, so rather than being ignored while another
  /// request is in flight (a polling submit, say) it waits for that request to finish first.
  Future<bool> resume(String uri) async {
    while (_inFlight != null) {
      await _inFlight!.future;
    }
    return _run(() => _repository.resume(uri));
  }

  Future<bool> signOff() async {
    try {
      final success = await _repository.signOff();
      if (success) {
        _node = null;
        notifyListeners();
      }
      return success;
    } on PingException catch (error) {
      // toString() (not error.message) so the on-screen banner also shows code/type.
      _error = error.toString();
      notifyListeners();
      return false;
    }
  }

  /// Notifies listeners without advancing [node] — a callback widget mutated its own field
  /// (e.g. a text field keystroke) and the view needs to rebuild, mirroring the native samples'
  /// `onNodeUpdated()`/`refresh()` convention.
  void refresh() => notifyListeners();

  Future<bool> _run(Future<JourneyNode> Function() action) async {
    // Ignore a second request while one is in flight (a double tap on a confirmation button, a
    // polling timer firing mid-submit): the native bridge applies values to whatever node is
    // current, so a duplicate would be answered against the wrong node.
    if (_loading) return false;
    _loading = true;
    _error = null;
    final inFlight = _inFlight = Completer<void>();
    notifyListeners();
    try {
      _node = await action();
    } on PingException catch (error) {
      // toString() (not error.message) so the on-screen banner also shows code/type.
      _error = error.toString();
    } finally {
      _loading = false;
      _inFlight = null;
      inFlight.complete();
      notifyListeners();
    }
    return true;
  }
}
