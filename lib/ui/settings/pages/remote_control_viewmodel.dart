/*
 * Copyright 2024-2026 Julian Hofmann (+ Crossonic contributors).
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

import 'package:crossonic/data/repositories/logger/log.dart';
import 'package:crossonic/data/repositories/remote/remote_control_repository.dart';
import 'package:crossonic/utils/result.dart';
import 'package:flutter/material.dart';
import 'package:optimize_battery/optimize_battery.dart';

class RemoteControlViewModel extends ChangeNotifier {
  final RemoteControlRepository _repo;

  bool get enabled => _repo.enabled;

  String get deviceName => _repo.deviceName;

  String? get distributor => _repo.distributor;

  List<PushDistributor> get distributors => _repo.distributors;

  bool get registered => _repo.registered;

  bool get serverEnabled => _repo.serverEnabled;

  String? get endpointHost {
    final url = _repo.endpoint?.url;
    if (url == null) return null;
    return Uri.tryParse(url)?.host;
  }

  bool get endpointTemporary => _repo.endpoint?.temporary ?? false;

  String? get lastError => _repo.lastError;

  DateTime? get lastCommandAt => _repo.lastCommandAt;

  bool? _ignoringBatteryOptimizations;

  bool? get ignoringBatteryOptimizations => _ignoringBatteryOptimizations;

  bool _testing = false;

  bool get testing => _testing;

  bool _disposed = false;

  RemoteControlViewModel({required RemoteControlRepository remoteControl})
    : _repo = remoteControl {
    _repo.addListener(notifyListeners);
    refresh();
  }

  Future<void> refresh() async {
    await Future.wait([_repo.refreshDistributors(), _loadBatteryStatus()]);
  }

  Future<void> _loadBatteryStatus() async {
    try {
      _ignoringBatteryOptimizations =
          await OptimizeBattery.isIgnoringBatteryOptimizations();
    } catch (e, st) {
      Log.error("failed to get battery optimization status", e: e, st: st);
      _ignoringBatteryOptimizations = null;
    }
    if (_disposed) return;
    notifyListeners();
  }

  Future<void> setEnabled(bool enabled) => _repo.setEnabled(enabled);

  Future<void> setDeviceName(String name) => _repo.setDeviceName(name);

  Future<void> selectDistributor(String packageName) =>
      _repo.selectDistributor(packageName);

  Future<bool> useDefaultDistributor() => _repo.useDefaultDistributor();

  Future<void> reconnect() => _repo.reconnect();

  Future<void> changeBatteryOptimization() async {
    try {
      if (_ignoringBatteryOptimizations == false) {
        await OptimizeBattery.stopOptimizingBatteryUsage();
      } else {
        await OptimizeBattery.openBatteryOptimizationSettings();
      }
    } catch (e, st) {
      Log.error("failed to open battery optimization settings", e: e, st: st);
    }
  }

  Future<Result<Duration>> testConnection() async {
    _testing = true;
    notifyListeners();
    final result = await _repo.testConnection();
    if (_disposed) return result;
    _testing = false;
    notifyListeners();
    return result;
  }

  @override
  void dispose() {
    _disposed = true;
    _repo.removeListener(notifyListeners);
    super.dispose();
  }
}
