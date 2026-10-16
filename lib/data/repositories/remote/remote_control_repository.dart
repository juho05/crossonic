/*
 * Copyright 2024-2026 Julian Hofmann (+ Crossonic contributors).
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crossonic/data/repositories/audio/playback_actions.dart';
import 'package:crossonic/data/repositories/auth/auth_repository.dart';
import 'package:crossonic/data/repositories/keyvalue/key_value_repository.dart';
import 'package:crossonic/data/repositories/logger/log.dart';
import 'package:crossonic/data/repositories/settings/workarounds.dart';
import 'package:crossonic/data/repositories/subsonic/server_support.dart';
import 'package:crossonic/data/services/methodchannel/method_channel_service.dart';
import 'package:crossonic/data/services/opensubsonic/auth.dart';
import 'package:crossonic/data/services/opensubsonic/exceptions.dart';
import 'package:crossonic/data/services/opensubsonic/models/remote_command_model.dart';
import 'package:crossonic/data/services/opensubsonic/subsonic_service.dart';
import 'package:crossonic/utils/exceptions.dart';
import 'package:crossonic/utils/result.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

class RemotePushEndpoint {
  final String url;
  final String? pubKey;
  final String? auth;
  final bool temporary;

  const RemotePushEndpoint({
    required this.url,
    required this.pubKey,
    required this.auth,
    required this.temporary,
  });

  factory RemotePushEndpoint.fromJson(Map<Object?, dynamic> json) =>
      RemotePushEndpoint(
        url: json["url"] as String,
        pubKey: json["pubKey"] as String?,
        auth: json["auth"] as String?,
        temporary: json["temporary"] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
    "url": url,
    if (pubKey != null) "pubKey": pubKey,
    if (auth != null) "auth": auth,
    "temporary": temporary,
  };

  @override
  bool operator ==(Object other) =>
      other is RemotePushEndpoint &&
      other.url == url &&
      other.pubKey == pubKey &&
      other.auth == auth &&
      other.temporary == temporary;

  @override
  int get hashCode => Object.hash(url, pubKey, auth, temporary);
}

typedef PushDistributor = ({String packageName, String name});

enum RemoteAckStatus { received, done, ready, failed }

class RemoteControlException extends AppException {
  const RemoteControlException(super.message);

  @override
  String toString() => message;
}

class RemoteControlRepository extends ChangeNotifier {
  static bool get platformSupported => !kIsWeb && Platform.isAndroid;

  static const String _enabledKey = "remote_control.enabled";
  static const String _deviceIdKey = "remote_control.device_id";
  static const String _deviceNameKey = "remote_control.device_name";
  static const String _endpointKey = "remote_control.endpoint";
  static const String _seenCommandsKey = "remote_control.seen_commands";

  static const Duration expiryGrace = Duration(seconds: 30);
  static const int seenCommandsLimit = 100;
  static const int maxDeviceNameLength = 100;
  static const int _maxErrorLength = 500;

  static const Set<String> _terminalStatuses = {
    "done",
    "ready",
    "failed",
    "expired",
  };

  final AuthRepository _auth;
  final SubsonicService _subsonic;
  final KeyValueRepository _keyValue;
  final MethodChannelService _methodChannel;
  final PlaybackActions _actions;
  final WorkaroundSettings _workarounds;

  final DateTime Function() _now;
  final Duration _playbackCheckDelay;
  final List<Duration> _ackRetryDelays;
  final List<Duration> _registerRetryDelays;
  final Future<String> Function() _defaultDeviceName;

  bool _enabled = false;

  bool get enabled => _enabled;

  String? _deviceId;

  String? get deviceId => _deviceId;

  String _deviceName = "";

  String get deviceName => _deviceName;

  RemotePushEndpoint? _endpoint;

  RemotePushEndpoint? get endpoint => _endpoint;

  String? _distributor;

  String? get distributor => _distributor;

  List<PushDistributor> _distributors = const [];

  List<PushDistributor> get distributors => _distributors;

  bool _registered = false;

  bool get registered => _registered;

  bool _serverEnabled = true;

  bool get serverEnabled => _serverEnabled;

  String? _lastError;

  String? get lastError => _lastError;

  DateTime? _lastCommandAt;

  DateTime? get lastCommandAt => _lastCommandAt;

  bool get supported =>
      _platformSupported &&
      _auth.isAuthenticated &&
      ServerSupport(features: _auth.serverFeatures.value).remoteControl;

  final bool _platformSupported;
  late final Future<void> _loaded;
  bool _stateLoaded = false;
  bool _started = false;
  Connection? _lastCon;
  String? _vapid;
  int _registerGeneration = 0;

  final List<String> _seenCommands = [];
  Future<void> _commandChain = Future.value();
  int _pendingCommands = 0;

  RemoteControlRepository({
    required AuthRepository authRepository,
    required SubsonicService subsonicService,
    required KeyValueRepository keyValueRepository,
    required MethodChannelService methodChannelService,
    required PlaybackActions playbackActions,
    required WorkaroundSettings workaroundSettings,
    @visibleForTesting DateTime Function()? now,
    @visibleForTesting this._playbackCheckDelay = const Duration(seconds: 4),
    @visibleForTesting
    this._ackRetryDelays = const [
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 15),
    ],
    @visibleForTesting
    this._registerRetryDelays = const [
      Duration(seconds: 5),
      Duration(seconds: 30),
      Duration(minutes: 2),
    ],
    @visibleForTesting Future<String> Function()? defaultDeviceName,
    @visibleForTesting bool? platformSupportedOverride,
  }) : _platformSupported = platformSupportedOverride ?? platformSupported,
       _auth = authRepository,
       _subsonic = subsonicService,
       _keyValue = keyValueRepository,
       _methodChannel = methodChannelService,
       _actions = playbackActions,
       _workarounds = workaroundSettings,
       _now = now ?? DateTime.now,
       _defaultDeviceName = defaultDeviceName ?? _deviceNameFromDeviceInfo {
    if (!_platformSupported) {
      _loaded = Future.value();
      return;
    }
    _methodChannel.handleMethodCall("remote.onNewEndpoint", _onNewEndpoint);
    _methodChannel.handleMethodCall("remote.onMessage", _onMessage);
    _methodChannel.handleMethodCall("remote.sync", _onSync);
    _methodChannel.handleMethodCall(
      "remote.onRegistrationFailed",
      _onRegistrationFailed,
    );
    _methodChannel.handleMethodCall("remote.onUnregistered", _onUnregistered);
    _methodChannel.handleMethodCall(
      "remote.onTempUnavailable",
      _onTempUnavailable,
    );
    _methodChannel.invokeMethod("remote.ready").catchError((Object e) {
      Log.error("failed to signal remote control readiness", e: e);
    });

    _loaded = _load();
    _auth.addListener(_onAuthChanged);
    _auth.serverFeatures.addListener(_onAuthChanged);
    _loaded.then((_) => _onAuthChanged());
  }

  static Future<String> _deviceNameFromDeviceInfo() async {
    try {
      final info = await DeviceInfoPlugin().androidInfo;
      final name = info.name.trim().isNotEmpty ? info.name : info.model;
      return name.trim();
    } catch (e, st) {
      Log.warn("failed to get device name", e: e, st: st);
      return "Android";
    }
  }

  Future<void> _load() async {
    if (!_auth.isAuthenticated) return;
    try {
      _enabled = await _keyValue.loadBool(_enabledKey) ?? false;
      _deviceId = await _keyValue.loadString(_deviceIdKey);
      _deviceName = await _keyValue.loadString(_deviceNameKey) ?? "";
      _endpoint = await _keyValue.loadObject(
        _endpointKey,
        RemotePushEndpoint.fromJson,
      );
      _seenCommands
        ..clear()
        ..addAll(await _keyValue.loadStringList(_seenCommandsKey) ?? []);
      _stateLoaded = true;
    } catch (e, st) {
      Log.error("failed to load remote control state", e: e, st: st);
    }
    notifyListeners();
  }

  Future<void> _onAuthChanged() async {
    if (_auth.isAuthenticated) {
      _lastCon = _auth.con;
      if (!_stateLoaded) {
        await _load();
      }
      if (!_started && _enabled && supported) {
        await _start();
      }
      return;
    }
    if (_lastCon != null) {
      final con = _lastCon!;
      _lastCon = null;
      await _teardown(con);
    }
  }

  // Called after logout, the key value store has already been cleared at this point.
  Future<void> _teardown(Connection con) async {
    Log.info("logged out, removing remote control registration");
    final wasEnabled = _enabled;
    final id = _deviceId;
    _stateLoaded = false;
    _started = false;
    _registerGeneration++;
    _enabled = false;
    _registered = false;
    _endpoint = null;
    _deviceId = null;
    _deviceName = "";
    _seenCommands.clear();
    _lastError = null;
    notifyListeners();
    if (!wasEnabled) return;
    await _nativeUnregister();
    if (id != null) {
      final result = await _subsonic.unregisterRemoteDevice(con, id);
      if (result is Err) {
        Log.warn(
          "failed to unregister remote device on logout",
          e: result.error,
        );
      }
    }
  }

  Future<void> setEnabled(bool enabled) async {
    await _loaded;
    if (_enabled == enabled) return;
    Log.info("remote control enabled: $enabled");
    _enabled = enabled;
    _lastError = null;
    notifyListeners();
    await _keyValue.store(_enabledKey, enabled);
    if (enabled) {
      await _start();
    } else {
      await _stop();
    }
  }

  Future<void> setDeviceName(String name) async {
    await _loaded;
    name = name.trim();
    if (name.isEmpty) return;
    if (name.length > maxDeviceNameLength) {
      name = name.substring(0, maxDeviceNameLength);
    }
    if (name == _deviceName) return;
    _deviceName = name;
    notifyListeners();
    await _keyValue.store(_deviceNameKey, name);
    if (_started) {
      await _registerDevice();
    }
  }

  /// Registers the device again to refresh lastSeen, the server removes inactive devices.
  Future<void> onAppResumed() async {
    await _loaded;
    if (!_started || !_enabled || !_serverEnabled) return;
    if (_endpoint != null || _distributor == null) {
      await _registerDevice();
    }
  }

  Future<void> reconnect() async {
    await _loaded;
    if (!_enabled) return;
    Log.info("reconnecting remote control");
    _started = false;
    _lastError = null;
    await _start();
  }

  Future<void> refreshDistributors() async {
    try {
      final list =
          await _methodChannel.invokeMethod<List<Object?>>(
            "remote.getDistributors",
          ) ??
          [];
      _distributors = list
          .cast<Map<Object?, Object?>>()
          .map(
            (d) => (
              packageName: d["package"] as String,
              name: d["name"] as String? ?? d["package"] as String,
            ),
          )
          .toList();
      _distributor = await _methodChannel.invokeMethod<String>(
        "remote.getDistributor",
      );
    } catch (e, st) {
      Log.error("failed to get push distributors", e: e, st: st);
    }
    notifyListeners();
  }

  Future<void> selectDistributor(String packageName) async {
    if (!await _saveDistributor(packageName)) return;
    if (_started) {
      await _nativeRegister();
    }
  }

  Future<bool> _saveDistributor(String packageName) async {
    Log.info("selecting push distributor: $packageName");
    try {
      await _methodChannel.invokeMethod("remote.saveDistributor", {
        "package": packageName,
      });
    } catch (e, st) {
      Log.error("failed to save distributor", e: e, st: st);
      _setError("Failed to save distributor: $e");
      return false;
    }
    _distributor = packageName;
    notifyListeners();
    return true;
  }

  /// Lets the connector pick the user's default distributor, may show a system dialog.
  Future<bool> useDefaultDistributor() async {
    bool success = false;
    try {
      success =
          await _methodChannel.invokeMethod<bool>(
            "remote.useDefaultDistributor",
          ) ??
          false;
    } catch (e, st) {
      Log.error("failed to use default distributor", e: e, st: st);
    }
    await refreshDistributors();
    if (success && _started) {
      await _nativeRegister();
    }
    return success;
  }

  /// Sends a ping to this device through the server and returns the round trip time.
  Future<Result<Duration>> testConnection() async {
    await _loaded;
    if (!_auth.isAuthenticated || _deviceId == null) {
      return const Result.error(RemoteControlException("Not registered"));
    }
    final con = _auth.con;
    final stopwatch = Stopwatch()..start();
    final commandId = const Uuid().v4();
    Log.info("sending remote control test ping $commandId");
    var result = await _subsonic.sendRemoteCommand(
      con,
      deviceId: _deviceId!,
      commandId: commandId,
      action: "ping",
      wait: 8,
    );
    while (true) {
      switch (result) {
        case Err():
          return Result.error(result.error);
        case Ok():
      }
      final status = result.value.status ?? "pending";
      if (_terminalStatuses.contains(status) ||
          stopwatch.elapsed > const Duration(seconds: 30)) {
        stopwatch.stop();
        Log.info(
          "remote control test ping finished with status $status after ${stopwatch.elapsedMilliseconds} ms",
        );
        if (status == "done") {
          return Result.ok(stopwatch.elapsed);
        }
        return Result.error(
          RemoteControlException(
            "Ping ended with status '$status'${result.value.error != null ? ": ${result.value.error}" : ""}",
          ),
        );
      }
      result = await _subsonic.getRemoteCommandStatus(
        con,
        commandId,
        since: status,
        wait: 10,
      );
    }
  }

  Future<void> _start() async {
    await _loaded;
    if (_started || !_enabled || !supported) return;
    _started = true;
    _lastCon = _auth.con;
    Log.info("starting remote control");

    if (_deviceId == null) {
      _deviceId = const Uuid().v4();
      await _keyValue.store(_deviceIdKey, _deviceId);
    }
    if (_deviceName.isEmpty) {
      _deviceName = await _defaultDeviceName();
      if (_deviceName.length > maxDeviceNameLength) {
        _deviceName = _deviceName.substring(0, maxDeviceNameLength);
      }
      await _keyValue.store(_deviceNameKey, _deviceName);
    }
    notifyListeners();

    await refreshDistributors();
    if (_distributor == null && _distributors.length == 1) {
      Log.info(
        "only one push distributor installed, selecting ${_distributors.first.packageName}",
      );
      await _saveDistributor(_distributors.first.packageName);
    }

    final info = await _subsonic.getRemoteControlInfo(_auth.con);
    switch (info) {
      case Err():
        Log.error("failed to get remote control info", e: info.error);
        _setError("Failed to get server info: ${info.error}");
      case Ok():
        _serverEnabled = info.value.enabled;
        _vapid = info.value.vapidPublicKey;
        if (!_serverEnabled) {
          Log.warn("remote control is disabled on the server");
          _setError("Remote control is disabled on the server");
          return;
        }
    }

    if (_endpoint != null || _distributor == null) {
      // also refreshes lastSeen, without distributor the device is listed without push
      unawaited(_registerDevice());
    }
    if (_distributor != null) {
      await _nativeRegister();
    } else {
      _setError("No push distributor selected");
    }

    await _sync();
  }

  Future<void> _stop() async {
    Log.info("stopping remote control");
    _started = false;
    _registerGeneration++;
    _registered = false;
    await _nativeUnregister();
    _endpoint = null;
    await _keyValue.remove(_endpointKey);
    notifyListeners();
    if (_deviceId != null && _auth.isAuthenticated) {
      final result = await _subsonic.unregisterRemoteDevice(
        _auth.con,
        _deviceId!,
      );
      if (result is Err) {
        Log.warn("failed to unregister remote device", e: result.error);
      }
    }
  }

  Future<void> _nativeRegister() async {
    if (_vapid == null) {
      final info = await _subsonic.getRemoteControlInfo(_auth.con);
      _vapid = info.tryValue?.vapidPublicKey;
    }
    if (_vapid == null) {
      _setError("Server did not provide a VAPID key");
      return;
    }
    try {
      Log.debug("requesting UnifiedPush registration");
      await _methodChannel.invokeMethod("remote.register", {"vapid": _vapid});
    } catch (e, st) {
      Log.error("UnifiedPush registration failed", e: e, st: st);
      _setError("Push registration failed: $e");
    }
  }

  Future<void> _nativeUnregister() async {
    try {
      await _methodChannel.invokeMethod("remote.unregister");
    } catch (e, st) {
      Log.error("UnifiedPush unregistration failed", e: e, st: st);
    }
  }

  Future<void> _registerDevice() async {
    final generation = ++_registerGeneration;
    for (var attempt = 0; ; attempt++) {
      if (generation != _registerGeneration || !_started) return;
      if (!_auth.isAuthenticated || _deviceId == null) return;
      final endpoint = _endpoint;
      Log.debug(
        "registering remote device (endpoint host: ${endpoint != null ? Uri.tryParse(endpoint.url)?.host : null})",
      );
      final result = await _subsonic.registerRemoteDevice(
        _auth.con,
        _deviceId!,
        _deviceName,
        endpoint: endpoint?.url,
        p256dh: endpoint?.pubKey,
        auth: endpoint?.auth,
      );
      if (generation != _registerGeneration) return;
      switch (result) {
        case Ok():
          Log.info(
            "remote device registered, push available: ${result.value.pushAvailable}",
          );
          _registered = true;
          if (endpoint != null || _distributor == null) {
            _lastError = null;
          }
          notifyListeners();
          return;
        case Err():
          Log.error("failed to register remote device", e: result.error);
          _registered = false;
          _setError("Failed to register device: ${result.error}");
          if (result.error is! ConnectionException ||
              attempt >= _registerRetryDelays.length) {
            return;
          }
          await Future.delayed(_registerRetryDelays[attempt]);
      }
    }
  }

  Future<void> _onNewEndpoint(Map<Object?, dynamic>? args) async {
    await _loaded;
    if (args == null) return;
    final endpoint = RemotePushEndpoint.fromJson(args);
    Log.info(
      "new push endpoint (host: ${Uri.tryParse(endpoint.url)?.host}, temporary: ${endpoint.temporary})",
    );
    if (!_enabled) {
      Log.warn("ignoring new endpoint because remote control is disabled");
      return;
    }
    final changed = endpoint != _endpoint;
    _endpoint = endpoint;
    notifyListeners();
    if (changed) {
      await _keyValue.store(_endpointKey, endpoint.toJson());
    }
    if (changed || !_registered) {
      await _registerDevice();
    }
  }

  Future<void> _onRegistrationFailed(Map<Object?, dynamic>? args) async {
    await _loaded;
    final reason = args?["reason"] as String? ?? "unknown";
    Log.warn("UnifiedPush registration failed: $reason");
    _setError("Push registration failed: $reason");
  }

  Future<void> _onUnregistered(Map<Object?, dynamic>? args) async {
    await _loaded;
    Log.warn("unregistered by push distributor");
    _endpoint = null;
    await _keyValue.remove(_endpointKey);
    _setError("Unregistered by the push distributor");
    if (_started) {
      await _registerDevice();
    }
  }

  Future<void> _onTempUnavailable(Map<Object?, dynamic>? args) async {
    await _loaded;
    Log.warn("push distributor is temporarily unavailable");
    _setError("Push distributor temporarily unavailable");
  }

  Future<void> _onSync(Map<Object?, dynamic>? args) async {
    await _loaded;
    if (!_enabled) {
      await _releaseWakeLock();
      return;
    }
    await _sync();
    await _releaseWakeLockIfIdle();
  }

  Future<void> _onMessage(Map<Object?, dynamic>? args) async {
    await _loaded;
    if (args == null) {
      await _releaseWakeLockIfIdle();
      return;
    }
    final payload = args["payload"] as String;
    final receivedAt = args["receivedAt"] as int?;
    Log.info(
      "received push message${receivedAt != null ? " (delivered after ${_now().millisecondsSinceEpoch - receivedAt} ms)" : ""}",
    );
    if (!_enabled) {
      Log.warn("ignoring push message because remote control is disabled");
      await _releaseWakeLock();
      return;
    }
    await handlePayload(payload);
    await _releaseWakeLockIfIdle();
  }

  @visibleForTesting
  Future<void> handlePayload(String payload) async {
    final Map<String, dynamic> json;
    try {
      json = jsonDecode(payload) as Map<String, dynamic>;
    } catch (e) {
      Log.error("received invalid push payload", e: e);
      return;
    }
    final v = json["v"];
    if (v is! int || v > 1) {
      Log.warn("unsupported push payload version $v, syncing instead");
      await _sync();
      return;
    }
    switch (json["type"]) {
      case "sync":
        await _sync();
      case "command":
        final RemoteCommandModel command;
        try {
          command = RemoteCommandModel.fromJson(
            json["command"] as Map<String, dynamic>,
          );
        } catch (e) {
          Log.error("received invalid remote command", e: e);
          return;
        }
        enqueueCommand(command);
      default:
        Log.debug("ignoring push payload with unknown type ${json["type"]}");
    }
  }

  Future<void> _sync() async {
    if (!_auth.isAuthenticated || _deviceId == null) return;
    Log.debug("fetching pending remote commands");
    final result = await _subsonic.getPendingRemoteCommands(
      _auth.con,
      _deviceId!,
    );
    switch (result) {
      case Err():
        Log.error("failed to get pending remote commands", e: result.error);
        return;
      case Ok():
    }
    for (final c in result.value.command) {
      enqueueCommand(c);
    }
  }

  /// Adds [command] to the sequential command queue unless it is expired or a duplicate.
  ///
  /// Returns a future that completes when the command has been executed and acknowledged.
  @visibleForTesting
  Future<void> enqueueCommand(RemoteCommandModel command) {
    if (command.expires != null &&
        command.expires!.add(expiryGrace).isBefore(_now())) {
      Log.warn(
        "dropping expired remote command ${command.id} (${command.action}, expired ${command.expires})",
      );
      return Future.value();
    }
    if (_seenCommands.contains(command.id)) {
      Log.debug("dropping duplicate remote command ${command.id}");
      return Future.value();
    }
    _seenCommands.add(command.id);
    if (_seenCommands.length > seenCommandsLimit) {
      _seenCommands.removeRange(0, _seenCommands.length - seenCommandsLimit);
    }
    unawaited(
      _keyValue.store(_seenCommandsKey, List.of(_seenCommands)).catchError((
        Object e,
      ) {
        Log.error("failed to persist seen remote commands", e: e);
      }),
    );

    Log.info(
      "queueing remote command ${command.id}: ${command.action} ${command.target ?? ""}",
    );
    _pendingCommands++;
    final future = _commandChain.then((_) => _execute(command));
    _commandChain = future
        .whenComplete(() async {
          _pendingCommands--;
          await _releaseWakeLockIfIdle();
        })
        .catchError((Object e, StackTrace st) {
          Log.error("remote command ${command.id} failed", e: e, st: st);
        });
    return _commandChain;
  }

  Future<void> _execute(RemoteCommandModel command) async {
    _lastCommandAt = _now();
    notifyListeners();
    unawaited(_ack(command.id, RemoteAckStatus.received));

    RemoteAckStatus status;
    String? error;
    try {
      (status, error) = await _run(command);
    } catch (e, st) {
      Log.error("remote command ${command.id} failed", e: e, st: st);
      status = RemoteAckStatus.failed;
      error = e.toString();
    }
    await _disconnectPlaybackService();
    Log.info(
      "remote command ${command.id} finished with status ${status.name}${error != null ? ": $error" : ""}",
    );
    await _ack(command.id, status, error: error);
  }

  Future<(RemoteAckStatus, String?)> _run(RemoteCommandModel command) async {
    if (command.action == "ping") {
      return (RemoteAckStatus.done, null);
    }

    final target = PlayTarget.fromId(command.target ?? "");
    if (target == null) {
      return (RemoteAckStatus.failed, "invalid target: ${command.target}");
    }

    switch (command.action) {
      case "queue":
      case "priorityQueue":
        await _connectPlaybackService();
        final result = await _actions.enqueue(
          target,
          priority: command.action == "priorityQueue",
        );
        switch (result) {
          case Err():
            return (RemoteAckStatus.failed, result.error.toString());
          case Ok():
            return (RemoteAckStatus.done, null);
        }
      case "play":
      case "shuffle":
        await _connectPlaybackService();
        final capability = await _playbackCapability();
        final autoplay = capability.canAutoplay;
        final playMuted = !autoplay && _workarounds.remoteMutedPlayback;
        Log.info(
          "remote ${command.action}: sdk ${capability.sdk}, target sdk ${capability.targetSdk}, hardening: ${capability.hardeningApplies}, service foreground: ${capability.playbackServiceForeground} -> autoplay: $autoplay",
        );
        final result = await _actions.play(
          target,
          index: command.index ?? 0,
          songId: command.songId,
          shuffle: command.action == "shuffle" && target is! SongPlayTarget,
          autoplay: autoplay,
          waitUntilLoaded: playMuted,
        );
        switch (result) {
          case Err():
            return (RemoteAckStatus.failed, result.error.toString());
          case Ok():
        }
        if (!autoplay) {
          if (playMuted) {
            await _playMuted();
          }
          await _holdForeground();
          return (RemoteAckStatus.ready, null);
        }
        return (await _checkPlaybackStarted(capability.hardeningApplies), null);
      default:
        return (
          RemoteAckStatus.failed,
          "unsupported action: ${command.action}",
        );
    }
  }

  Future<RemoteAckStatus> _checkPlaybackStarted(bool hardeningApplies) async {
    await Future.delayed(_playbackCheckDelay);
    final Map<Object?, Object?>? state;
    try {
      state = await _methodChannel.invokeMethod<Map<Object?, Object?>>(
        "remote.checkPlayback",
        {"stopIfSuppressed": hardeningApplies},
      );
    } catch (e, st) {
      Log.error("failed to check playback state", e: e, st: st);
      return RemoteAckStatus.done;
    }
    final isPlaying = state?["isPlaying"] == true;
    final suppressed = state?["suppressed"] == true;
    final focusDenied = state?["focusDenied"] == true;
    if (isPlaying) {
      return RemoteAckStatus.done;
    }
    if (hardeningApplies && (suppressed || focusDenied)) {
      Log.warn(
        "playback did not start (suppressed: $suppressed, focus denied: $focusDenied), probably blocked by audio hardening, check 'adb shell dumpsys audio' for AudioHardening",
      );
      return RemoteAckStatus.ready;
    }
    Log.info("playback not started yet after the safety delay: $state");
    return RemoteAckStatus.done;
  }

  // Android only reports the app that played last to media buttons and Bluetooth devices,
  // a prepared but never played queue would stay invisible to the car.
  Future<void> _playMuted() async {
    try {
      await _methodChannel.invokeMethod("remote.playMuted");
    } catch (e, st) {
      Log.error("failed to play muted", e: e, st: st);
    }
  }

  // Keeps the paused service and its notification alive after the binding is released,
  // so the user can start playback from the notification or a media key.
  Future<void> _holdForeground() async {
    try {
      final inForeground = await _methodChannel.invokeMethod<bool>(
        "remote.holdForeground",
      );
      if (inForeground != true) {
        Log.warn(
          "playback service did not enter the foreground, the prepared queue is lost when the service stops",
        );
      }
    } catch (e, st) {
      Log.error(
        "failed to hold playback service in the foreground",
        e: e,
        st: st,
      );
    }
  }

  Future<void> _connectPlaybackService() async {
    await _methodChannel
        .invokeMethod("remote.connectPlaybackService")
        .timeout(const Duration(seconds: 10));
  }

  Future<void> _disconnectPlaybackService() async {
    try {
      await _methodChannel.invokeMethod("remote.disconnectPlaybackService");
    } catch (e, st) {
      Log.error("failed to disconnect playback service", e: e, st: st);
    }
  }

  Future<PlaybackCapability> _playbackCapability() async {
    final map =
        await _methodChannel.invokeMethod<Map<Object?, Object?>>(
          "remote.playbackCapability",
        ) ??
        {};
    return PlaybackCapability(
      sdk: map["sdk"] as int? ?? 0,
      targetSdk: map["targetSdk"] as int? ?? 0,
      hardeningApplies: map["hardeningApplies"] as bool? ?? false,
      playbackServiceForeground:
          map["playbackServiceForeground"] as bool? ?? false,
    );
  }

  Future<void> _ack(String id, RemoteAckStatus status, {String? error}) async {
    if (error != null && error.length > _maxErrorLength) {
      error = error.substring(0, _maxErrorLength);
    }
    for (var attempt = 0; ; attempt++) {
      if (!_auth.isAuthenticated || _deviceId == null) return;
      final result = await _subsonic.ackRemoteCommand(
        _auth.con,
        id,
        _deviceId!,
        status.name,
        error: status == RemoteAckStatus.failed ? error : null,
      );
      switch (result) {
        case Ok():
          Log.debug("acknowledged remote command $id: ${status.name}");
          return;
        case Err():
          Log.error(
            "failed to acknowledge remote command $id: ${status.name}",
            e: result.error,
          );
          if (result.error is SubsonicException ||
              attempt >= _ackRetryDelays.length) {
            return;
          }
          await Future.delayed(_ackRetryDelays[attempt]);
      }
    }
  }

  Future<void> _releaseWakeLockIfIdle() async {
    if (_pendingCommands > 0) return;
    await _releaseWakeLock();
  }

  Future<void> _releaseWakeLock() async {
    try {
      await _methodChannel.invokeMethod("remote.releaseWakeLock");
    } catch (e) {
      Log.warn("failed to release remote control wake lock", e: e);
    }
  }

  void _setError(String error) {
    _lastError = error;
    notifyListeners();
  }

  @override
  void dispose() {
    if (_platformSupported) {
      _auth.removeListener(_onAuthChanged);
      _auth.serverFeatures.removeListener(_onAuthChanged);
      for (final m in [
        "remote.onNewEndpoint",
        "remote.onMessage",
        "remote.sync",
        "remote.onRegistrationFailed",
        "remote.onUnregistered",
        "remote.onTempUnavailable",
      ]) {
        _methodChannel.removeMethodCallHandler(m);
      }
    }
    super.dispose();
  }
}

class PlaybackCapability {
  final int sdk;
  final int targetSdk;
  final bool hardeningApplies;
  final bool playbackServiceForeground;

  bool get canAutoplay => !hardeningApplies || playbackServiceForeground;

  const PlaybackCapability({
    required this.sdk,
    required this.targetSdk,
    required this.hardeningApplies,
    required this.playbackServiceForeground,
  });
}
