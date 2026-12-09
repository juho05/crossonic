/*
 * Copyright 2024-2026 Julian Hofmann (+ Crossonic contributors).
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

import 'package:crossonic/data/repositories/auth/auth_repository.dart';
import 'package:crossonic/data/repositories/logger/log.dart';
import 'package:crossonic/data/services/opensubsonic/models/queue_sync_model.dart';
import 'package:crossonic/data/services/opensubsonic/subsonic_service.dart';
import 'package:crossonic/utils/result.dart';
import 'package:flutter_system_integration/flutter_system_integration.dart';

class QueueSyncRepository {
  final AuthRepository _auth;
  final SubsonicService _service;

  QueueSyncRepository({
    required AuthRepository authRepository,
    required SubsonicService subsonicService,
  }) : _auth = authRepository,
       _service = subsonicService;

  bool get isSupported =>
      _auth.isAuthenticated &&
      _auth.serverFeatures.value.isCrossonic &&
      _auth.serverFeatures.value.isMinCrossonicVersion(
        Version.parse("0.5.0"),
      );

  Future<QueueSyncListModel?> getQueues() async {
    if (!isSupported) return null;
    final result = await _service.getQueues(_auth.con);
    switch (result) {
      case Err():
        Log.warn("Failed to load synchronized queues", e: result.error);
        return null;
      case Ok():
        return result.value;
    }
  }

  Future<QueueSyncModel?> getQueue(String id) async {
    if (!isSupported) return null;
    final result = await _service.getQueue(_auth.con, id);
    switch (result) {
      case Err():
        Log.warn("Failed to load synchronized queue $id", e: result.error);
        return null;
      case Ok():
        return result.value;
    }
  }

  Future<QueueSyncModel?> saveQueue({
    required String id,
    required String name,
    required int currentIndex,
    required bool loop,
    required Iterable<String> songIds,
  }) async {
    if (!isSupported) return null;
    final result = await _service.saveQueue(
      _auth.con,
      id: id,
      name: name,
      currentIndex: currentIndex,
      loop: loop,
      songIds: songIds,
    );
    switch (result) {
      case Err():
        Log.warn("Failed to save synchronized queue $id", e: result.error);
        return null;
      case Ok():
        return result.value;
    }
  }

  Future<bool> deleteQueue(String id) async {
    if (!isSupported) return false;
    final result = await _service.deleteQueue(_auth.con, id);
    switch (result) {
      case Err():
        Log.warn("Failed to delete synchronized queue $id", e: result.error);
        return false;
      case Ok():
        return true;
    }
  }
}
