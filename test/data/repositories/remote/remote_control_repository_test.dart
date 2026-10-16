import 'dart:async';
import 'dart:convert';

import 'package:crossonic/data/repositories/audio/playback_actions.dart';
import 'package:crossonic/data/repositories/auth/auth_repository.dart';
import 'package:crossonic/data/repositories/auth/models/server_features.dart';
import 'package:crossonic/data/repositories/keyvalue/key_value_repository.dart';
import 'package:crossonic/data/repositories/remote/remote_control_repository.dart';
import 'package:crossonic/data/repositories/settings/workarounds.dart';
import 'package:crossonic/data/services/methodchannel/method_channel_service.dart';
import 'package:crossonic/data/services/opensubsonic/auth.dart';
import 'package:crossonic/data/services/opensubsonic/exceptions.dart';
import 'package:crossonic/data/services/opensubsonic/models/remote_command_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/remote_control_info_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/remote_device_model.dart';
import 'package:crossonic/data/services/opensubsonic/subsonic_service.dart';
import 'package:crossonic/utils/exceptions.dart';
import 'package:crossonic/utils/result.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_system_integration/flutter_system_integration.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockAuthRepository extends Mock implements AuthRepository {}

class MockSubsonicService extends Mock implements SubsonicService {}

class MockPlaybackActions extends Mock implements PlaybackActions {}

class FakeKeyValueRepository extends Fake implements KeyValueRepository {
  final Map<String, String> values = {};

  @override
  Future<void> store<T>(String key, T value) async {
    values[key] = jsonEncode(value);
  }

  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }

  @override
  Future<bool?> loadBool(String key) async =>
      values.containsKey(key) ? jsonDecode(values[key]!) as bool : null;

  @override
  Future<String?> loadString(String key) async =>
      values.containsKey(key) ? jsonDecode(values[key]!) as String : null;

  @override
  Future<List<String>?> loadStringList(String key) async =>
      values.containsKey(key)
      ? (jsonDecode(values[key]!) as List<dynamic>).cast<String>()
      : null;

  @override
  Future<T?> loadObject<T>(
    String key,
    T Function(Map<String, dynamic>) fromJson,
  ) async =>
      values.containsKey(key) ? fromJson(jsonDecode(values[key]!)) : null;
}

class FakeMethodChannel extends Fake implements MethodChannelService {
  final Map<String, Function> handlers = {};
  final List<String> invoked = [];
  final Map<String, Object? Function(dynamic args)> responses = {};

  @override
  Future<void> handleMethodCall<R, A>(
    String method,
    MethodCallback<R, A> callback,
  ) async {
    handlers[method] = callback;
  }

  @override
  void removeMethodCallHandler(String method) {
    handlers.remove(method);
  }

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    invoked.add(method);
    final response = responses[method];
    return response?.call(arguments) as T?;
  }
}

const deviceId = "0b7c2f3e-1f7a-4c1e-9a55-2f8e8a6c1d10";

RemoteCommandModel makeCommand(
  String id, {
  String action = "ping",
  String? target,
  int? index,
  String? songId,
  DateTime? expires,
}) => RemoteCommandModel(
  id: id,
  device: null,
  action: action,
  target: target,
  index: index,
  songId: songId,
  status: null,
  error: null,
  created: null,
  expires: expires,
  updated: null,
);

void main() {
  final now = DateTime.utc(2026, 9, 30, 12);
  final con = Connection(
    baseUri: Uri.parse("https://example.com"),
    auth: EmptyAuth(),
    supportsPost: false,
  );

  setUpAll(() {
    registerFallbackValue(con);
    registerFallbackValue(const PlayTarget.song("tr_x"));
  });

  late MockAuthRepository auth;
  late MockSubsonicService subsonic;
  late MockPlaybackActions actions;
  late FakeKeyValueRepository keyValue;
  late FakeMethodChannel methodChannel;
  late WorkaroundSettings workarounds;
  late List<(String, String)> acks;

  setUp(() {
    auth = MockAuthRepository();
    subsonic = MockSubsonicService();
    actions = MockPlaybackActions();
    keyValue = FakeKeyValueRepository();
    methodChannel = FakeMethodChannel();
    workarounds = WorkaroundSettings(keyValueRepository: keyValue);
    acks = [];

    when(() => auth.isAuthenticated).thenReturn(true);
    when(() => auth.con).thenReturn(con);
    when(() => auth.serverFeatures).thenReturn(
      ValueNotifier(
        ServerFeatures(
          isCrossonic: true,
          crossonicVersion: const Version(major: 0, minor: 5),
        ),
      ),
    );

    when(
      () => subsonic.ackRemoteCommand(
        any(),
        any(),
        any(),
        any(),
        error: any(named: "error"),
      ),
    ).thenAnswer((invocation) async {
      acks.add((
        invocation.positionalArguments[1] as String,
        invocation.positionalArguments[3] as String,
      ));
      return const Result.ok(null);
    });

    keyValue.values["remote_control.device_id"] = jsonEncode(deviceId);

    methodChannel.responses["remote.playbackCapability"] = (_) => {
      "sdk": 37,
      "targetSdk": 37,
      "hardeningApplies": false,
      "playbackServiceForeground": false,
    };
    methodChannel.responses["remote.checkPlayback"] = (_) => {
      "isPlaying": true,
      "suppressed": false,
      "focusDenied": false,
    };
  });

  Future<RemoteControlRepository> buildRepo() async {
    final repo = RemoteControlRepository(
      authRepository: auth,
      subsonicService: subsonic,
      keyValueRepository: keyValue,
      methodChannelService: methodChannel,
      playbackActions: actions,
      workaroundSettings: workarounds,
      now: () => now,
      playbackCheckDelay: Duration.zero,
      ackRetryDelays: const [Duration.zero, Duration.zero, Duration.zero],
      registerRetryDelays: const [],
      defaultDeviceName: () async => "Test device",
      platformSupportedOverride: true,
    );
    // let the state load from the key value store
    await pumpEventQueue();
    return repo;
  }

  void stubPlay(Future<Result<void>> Function() answer) {
    when(
      () => actions.play(
        any(),
        index: any(named: "index"),
        songId: any(named: "songId"),
        shuffle: any(named: "shuffle"),
        shuffleReleases: any(named: "shuffleReleases"),
        autoplay: any(named: "autoplay"),
        waitUntilLoaded: any(named: "waitUntilLoaded"),
      ),
    ).thenAnswer((_) => answer());
  }

  test("registers the native handlers and signals readiness", () async {
    await buildRepo();
    expect(
      methodChannel.handlers.keys,
      containsAll([
        "remote.onNewEndpoint",
        "remote.onMessage",
        "remote.sync",
        "remote.onRegistrationFailed",
        "remote.onUnregistered",
        "remote.onTempUnavailable",
      ]),
    );
    expect(methodChannel.invoked, contains("remote.ready"));
  });

  group("expiry", () {
    test("executes commands within the clock skew grace", () async {
      final repo = await buildRepo();
      await repo.enqueueCommand(
        makeCommand("c1", expires: now.subtract(const Duration(seconds: 29))),
      );
      expect(acks, [("c1", "received"), ("c1", "done")]);
    });

    test("drops commands expired for more than the grace period", () async {
      final repo = await buildRepo();
      await repo.enqueueCommand(
        makeCommand("c1", expires: now.subtract(const Duration(seconds: 31))),
      );
      expect(acks, isEmpty);
    });
  });

  group("deduplication", () {
    test("ignores a command id that was already executed", () async {
      final repo = await buildRepo();
      await repo.enqueueCommand(makeCommand("c1"));
      await repo.enqueueCommand(makeCommand("c1"));
      expect(acks, [("c1", "received"), ("c1", "done")]);
    });

    test("remembers executed commands across restarts", () async {
      final repo1 = await buildRepo();
      await repo1.enqueueCommand(makeCommand("c1"));
      await pumpEventQueue();
      acks.clear();

      final repo2 = await buildRepo();
      await repo2.enqueueCommand(makeCommand("c1"));
      expect(acks, isEmpty);
    });

    test("keeps only the most recent ids", () async {
      final repo = await buildRepo();
      for (var i = 0; i <= RemoteControlRepository.seenCommandsLimit; i++) {
        await repo.enqueueCommand(makeCommand("c$i"));
      }
      await pumpEventQueue();
      final stored = await keyValue.loadStringList(
        "remote_control.seen_commands",
      );
      expect(stored, hasLength(RemoteControlRepository.seenCommandsLimit));
      expect(stored, isNot(contains("c0")));
    });
  });

  test("executes commands sequentially in receive order", () async {
    final repo = await buildRepo();
    final enqueueCompleter = Completer<Result<void>>();
    when(
      () => actions.enqueue(any(), priority: any(named: "priority")),
    ).thenAnswer((_) => enqueueCompleter.future);

    final first = repo.enqueueCommand(
      makeCommand("c1", action: "queue", target: "al_1"),
    );
    final second = repo.enqueueCommand(makeCommand("c2"));
    await pumpEventQueue();

    expect(acks, [("c1", "received")]);

    enqueueCompleter.complete(const Result.ok(null));
    await first;
    await second;

    expect(acks, [
      ("c1", "received"),
      ("c1", "done"),
      ("c2", "received"),
      ("c2", "done"),
    ]);
  });

  group("playback service binding", () {
    test("is released after a play command", () async {
      stubPlay(() async => const Result.ok(null));
      final repo = await buildRepo();

      await repo.enqueueCommand(
        makeCommand("c1", action: "play", target: "al_1"),
      );

      final connect = methodChannel.invoked.indexOf(
        "remote.connectPlaybackService",
      );
      final check = methodChannel.invoked.indexOf("remote.checkPlayback");
      final disconnect = methodChannel.invoked.indexOf(
        "remote.disconnectPlaybackService",
      );
      expect(connect, isNonNegative);
      expect(disconnect, greaterThan(check));
      expect(acks.last, ("c1", "done"));
    });

    test("is released when the command fails", () async {
      stubPlay(() async => throw Exception("boom"));
      final repo = await buildRepo();

      await repo.enqueueCommand(
        makeCommand("c1", action: "play", target: "al_1"),
      );

      expect(
        methodChannel.invoked,
        contains("remote.disconnectPlaybackService"),
      );
      expect(acks.last, ("c1", "failed"));
    });
  });

  group("autoplay decision", () {
    for (final (hardening, foreground, expectedAutoplay) in [
      (false, false, true),
      (false, true, true),
      (true, true, true),
      (true, false, false),
    ]) {
      test(
        "hardening: $hardening, foreground: $foreground -> autoplay: $expectedAutoplay",
        () async {
          methodChannel.responses["remote.playbackCapability"] = (_) => {
            "sdk": 37,
            "targetSdk": 37,
            "hardeningApplies": hardening,
            "playbackServiceForeground": foreground,
          };
          stubPlay(() async => const Result.ok(null));
          final repo = await buildRepo();

          await repo.enqueueCommand(
            makeCommand("c1", action: "play", target: "al_1", index: 2),
          );

          verify(
            () => actions.play(
              any(that: isA<AlbumPlayTarget>()),
              index: 2,
              songId: null,
              shuffle: false,
              shuffleReleases: any(named: "shuffleReleases"),
              autoplay: expectedAutoplay,
              waitUntilLoaded: any(named: "waitUntilLoaded"),
            ),
          ).called(1);
          expect(
            methodChannel.invoked,
            contains("remote.connectPlaybackService"),
          );
          expect(acks.last, ("c1", expectedAutoplay ? "done" : "ready"));
          expect(
            methodChannel.invoked.contains("remote.checkPlayback"),
            expectedAutoplay,
          );
          final hold = methodChannel.invoked.indexOf("remote.holdForeground");
          if (expectedAutoplay) {
            expect(hold, -1);
          } else {
            expect(hold, isNonNegative);
            expect(
              hold,
              lessThan(
                methodChannel.invoked.indexOf(
                  "remote.disconnectPlaybackService",
                ),
              ),
            );
          }
        },
      );
    }

    for (final enabled in [false, true]) {
      test("plays muted before holding the foreground: $enabled", () async {
        methodChannel.responses["remote.playbackCapability"] = (_) => {
          "hardeningApplies": true,
          "playbackServiceForeground": false,
        };
        workarounds.remoteMutedPlayback = enabled;
        stubPlay(() async => const Result.ok(null));
        final repo = await buildRepo();

        await repo.enqueueCommand(
          makeCommand("c1", action: "play", target: "al_1"),
        );

        final muted = methodChannel.invoked.indexOf("remote.playMuted");
        if (enabled) {
          expect(
            muted,
            lessThan(methodChannel.invoked.indexOf("remote.holdForeground")),
          );
          expect(muted, isNonNegative);
        } else {
          expect(muted, -1);
        }
        verify(
          () => actions.play(
            any(),
            index: any(named: "index"),
            songId: any(named: "songId"),
            shuffle: any(named: "shuffle"),
            shuffleReleases: any(named: "shuffleReleases"),
            autoplay: false,
            waitUntilLoaded: enabled,
          ),
        ).called(1);
        expect(acks.last, ("c1", "ready"));
      });
    }

    test("does not play muted when autoplaying", () async {
      workarounds.remoteMutedPlayback = true;
      stubPlay(() async => const Result.ok(null));
      final repo = await buildRepo();

      await repo.enqueueCommand(
        makeCommand("c1", action: "play", target: "al_1"),
      );

      expect(methodChannel.invoked, isNot(contains("remote.playMuted")));
      expect(acks.last, ("c1", "done"));
    });

    test("suppressed playback with hardening is acked as ready", () async {
      methodChannel.responses["remote.playbackCapability"] = (_) => {
        "hardeningApplies": true,
        "playbackServiceForeground": true,
      };
      Object? checkArgs;
      methodChannel.responses["remote.checkPlayback"] = (args) {
        checkArgs = args;
        return {"isPlaying": false, "suppressed": true, "focusDenied": false};
      };
      stubPlay(() async => const Result.ok(null));
      final repo = await buildRepo();

      await repo.enqueueCommand(
        makeCommand("c1", action: "play", target: "al_1"),
      );

      expect(checkArgs, {"stopIfSuppressed": true});
      expect(acks.last, ("c1", "ready"));
    });

    test("denied audio focus with hardening is acked as ready", () async {
      methodChannel.responses["remote.playbackCapability"] = (_) => {
        "hardeningApplies": true,
        "playbackServiceForeground": true,
      };
      methodChannel.responses["remote.checkPlayback"] = (_) => {
        "isPlaying": false,
        "suppressed": false,
        "focusDenied": true,
      };
      stubPlay(() async => const Result.ok(null));
      final repo = await buildRepo();

      await repo.enqueueCommand(
        makeCommand("c1", action: "play", target: "al_1"),
      );

      expect(acks.last, ("c1", "ready"));
    });

    test("shuffle with a song target is played without shuffle", () async {
      stubPlay(() async => const Result.ok(null));
      final repo = await buildRepo();

      await repo.enqueueCommand(
        makeCommand("c1", action: "shuffle", target: "tr_1"),
      );

      verify(
        () => actions.play(
          any(that: isA<SongPlayTarget>()),
          index: any(named: "index"),
          songId: any(named: "songId"),
          shuffle: false,
          shuffleReleases: any(named: "shuffleReleases"),
          autoplay: any(named: "autoplay"),
          waitUntilLoaded: any(named: "waitUntilLoaded"),
        ),
      ).called(1);
    });
  });

  group("execution results", () {
    test("queue and priorityQueue enqueue with the right priority", () async {
      when(
        () => actions.enqueue(any(), priority: any(named: "priority")),
      ).thenAnswer((_) async => const Result.ok(null));
      final repo = await buildRepo();

      await repo.enqueueCommand(
        makeCommand("c1", action: "queue", target: "pl_1"),
      );
      await repo.enqueueCommand(
        makeCommand("c2", action: "priorityQueue", target: "ar_1"),
      );

      verify(
        () => actions.enqueue(
          any(that: isA<PlaylistPlayTarget>()),
          priority: false,
        ),
      ).called(1);
      verify(
        () =>
            actions.enqueue(any(that: isA<ArtistPlayTarget>()), priority: true),
      ).called(1);
      expect(acks.where((a) => a.$2 == "done"), hasLength(2));
    });

    test("failed execution is acked as failed with the error", () async {
      stubPlay(() async => Result.error(NotFoundException()));
      final repo = await buildRepo();

      await repo.enqueueCommand(
        makeCommand("c1", action: "play", target: "al_1"),
      );

      expect(acks.last, ("c1", "failed"));
      verify(
        () => subsonic.ackRemoteCommand(
          con,
          "c1",
          deviceId,
          "failed",
          error: "NotFoundException",
        ),
      ).called(1);
    });

    test("invalid target is acked as failed", () async {
      final repo = await buildRepo();

      await repo.enqueueCommand(
        makeCommand("c1", action: "play", target: "xx_1"),
      );

      expect(acks.last, ("c1", "failed"));
      verifyNever(
        () => actions.play(
          any(),
          index: any(named: "index"),
          songId: any(named: "songId"),
          shuffle: any(named: "shuffle"),
          shuffleReleases: any(named: "shuffleReleases"),
          autoplay: any(named: "autoplay"),
          waitUntilLoaded: any(named: "waitUntilLoaded"),
        ),
      );
    });

    test("releases the wake lock when the queue is idle", () async {
      final repo = await buildRepo();
      await repo.enqueueCommand(makeCommand("c1"));
      await pumpEventQueue();
      expect(methodChannel.invoked, contains("remote.releaseWakeLock"));
    });
  });

  group("ack retries", () {
    test("retries connection errors", () async {
      var calls = 0;
      when(
        () => subsonic.ackRemoteCommand(
          any(),
          any(),
          any(),
          "done",
          error: any(named: "error"),
        ),
      ).thenAnswer((_) async {
        calls++;
        return calls < 3
            ? Result.error(ConnectionException())
            : const Result.ok(null);
      });
      final repo = await buildRepo();

      await repo.enqueueCommand(makeCommand("c1"));

      expect(calls, 3);
    });

    test("gives up after the configured retries", () async {
      var calls = 0;
      when(
        () => subsonic.ackRemoteCommand(
          any(),
          any(),
          any(),
          "done",
          error: any(named: "error"),
        ),
      ).thenAnswer((_) async {
        calls++;
        return Result.error(ConnectionException());
      });
      final repo = await buildRepo();

      await repo.enqueueCommand(makeCommand("c1"));

      expect(calls, 4);
    });

    test("does not retry server errors", () async {
      var calls = 0;
      when(
        () => subsonic.ackRemoteCommand(
          any(),
          any(),
          any(),
          "done",
          error: any(named: "error"),
        ),
      ).thenAnswer((_) async {
        calls++;
        return const Result.error(
          SubsonicException(SubsonicErrorCode.notFound, "command not found"),
        );
      });
      final repo = await buildRepo();

      await repo.enqueueCommand(makeCommand("c1"));

      expect(calls, 1);
    });
  });

  group("push payload", () {
    test("command payload is executed", () async {
      final repo = await buildRepo();
      await repo.handlePayload(
        jsonEncode({
          "v": 1,
          "type": "command",
          "command": {
            "id": "c1",
            "action": "ping",
            "expires": "2026-09-30T12:02:00.000Z",
          },
        }),
      );
      await pumpEventQueue();
      expect(acks, [("c1", "received"), ("c1", "done")]);
    });

    test("sync payload fetches pending commands", () async {
      when(() => subsonic.getPendingRemoteCommands(con, deviceId)).thenAnswer(
        (_) async => Result.ok(
          RemoteCommandsModel(command: [makeCommand("c1"), makeCommand("c2")]),
        ),
      );
      final repo = await buildRepo();

      await repo.handlePayload(jsonEncode({"v": 1, "type": "sync"}));
      await pumpEventQueue();

      expect(acks.where((a) => a.$2 == "done").map((a) => a.$1), ["c1", "c2"]);
    });

    test("newer payload versions trigger a sync", () async {
      when(
        () => subsonic.getPendingRemoteCommands(con, deviceId),
      ).thenAnswer((_) async => Result.ok(RemoteCommandsModel(command: [])));
      final repo = await buildRepo();

      await repo.handlePayload(
        jsonEncode({
          "v": 2,
          "type": "command",
          "command": {"id": "c1", "action": "ping"},
        }),
      );

      verify(() => subsonic.getPendingRemoteCommands(con, deviceId)).called(1);
      expect(acks, isEmpty);
    });

    test("unknown types are ignored", () async {
      final repo = await buildRepo();
      await repo.handlePayload(jsonEncode({"v": 1, "type": "somethingNew"}));
      await pumpEventQueue();
      verifyNever(() => subsonic.getPendingRemoteCommands(any(), any()));
      expect(acks, isEmpty);
    });
  });

  group("registration", () {
    const vapid =
        "BNcRdreALRFXTkOOUHK1EtK2wtaz5Ry4YfYCA_0QTpQtUbVlUls0VJXg7A8u-Ts1XbjhazAkj7I99e8QcYP7DkM";
    const endpointUrl = "https://ntfy.example.com/upAbC?up=1";

    setUp(() {
      when(() => subsonic.getRemoteControlInfo(con)).thenAnswer(
        (_) async => Result.ok(
          RemoteControlInfoModel(
            enabled: true,
            vapidPublicKey: vapid,
            commandTtlSeconds: 120,
          ),
        ),
      );
      when(
        () => subsonic.registerRemoteDevice(
          any(),
          any(),
          any(),
          endpoint: any(named: "endpoint"),
          p256dh: any(named: "p256dh"),
          auth: any(named: "auth"),
        ),
      ).thenAnswer(
        (_) async => Result.ok(
          RemoteDeviceModel(
            id: deviceId,
            name: "Test device",
            lastSeen: now,
            pushAvailable: true,
          ),
        ),
      );
      when(
        () => subsonic.getPendingRemoteCommands(con, deviceId),
      ).thenAnswer((_) async => Result.ok(RemoteCommandsModel(command: [])));
      when(
        () => subsonic.unregisterRemoteDevice(any(), any()),
      ).thenAnswer((_) async => const Result.ok(null));
      methodChannel.responses["remote.getDistributors"] = (_) => [
        {"package": "io.heckel.ntfy", "name": "ntfy"},
      ];
    });

    test(
      "enabling selects the only distributor and registers the endpoint",
      () async {
        Object? registerArgs;
        methodChannel.responses["remote.register"] = (args) {
          registerArgs = args;
          return null;
        };
        final repo = await buildRepo();

        await repo.setEnabled(true);

        expect(methodChannel.invoked, contains("remote.saveDistributor"));
        expect(registerArgs, {"vapid": vapid});
        expect(repo.deviceName, "Test device");
        verifyNever(
          () => subsonic.registerRemoteDevice(
            any(),
            any(),
            any(),
            endpoint: any(named: "endpoint"),
            p256dh: any(named: "p256dh"),
            auth: any(named: "auth"),
          ),
        );

        await (methodChannel.handlers["remote.onNewEndpoint"]! as dynamic)({
          "url": endpointUrl,
          "pubKey": "pubkey",
          "auth": "authsecret",
          "temporary": false,
        });

        verify(
          () => subsonic.registerRemoteDevice(
            con,
            deviceId,
            "Test device",
            endpoint: endpointUrl,
            p256dh: "pubkey",
            auth: "authsecret",
          ),
        ).called(1);
        expect(repo.registered, isTrue);
        expect(keyValue.values["remote_control.endpoint"], contains("upAbC"));
      },
    );

    test("logout unregisters on the server and natively", () async {
      keyValue.values["remote_control.enabled"] = jsonEncode(true);
      await keyValue.store("remote_control.endpoint", {
        "url": endpointUrl,
        "pubKey": "pubkey",
        "auth": "authsecret",
        "temporary": false,
      });
      methodChannel.responses["remote.getDistributor"] = (_) =>
          "io.heckel.ntfy";
      final repo = await buildRepo();
      await pumpEventQueue();

      verify(
        () => subsonic.registerRemoteDevice(
          con,
          deviceId,
          any(),
          endpoint: endpointUrl,
          p256dh: "pubkey",
          auth: "authsecret",
        ),
      ).called(1);

      final listener =
          verify(() => auth.addListener(captureAny())).captured.first
              as void Function();
      when(() => auth.isAuthenticated).thenReturn(false);
      listener();
      await pumpEventQueue();

      verify(() => subsonic.unregisterRemoteDevice(con, deviceId)).called(1);
      expect(methodChannel.invoked, contains("remote.unregister"));
      expect(repo.enabled, isFalse);
      expect(repo.deviceId, isNull);
    });

    test("resuming the app registers the device again", () async {
      keyValue.values["remote_control.enabled"] = jsonEncode(true);
      await keyValue.store("remote_control.endpoint", {
        "url": endpointUrl,
        "pubKey": "pubkey",
        "auth": "authsecret",
        "temporary": false,
      });
      methodChannel.responses["remote.getDistributor"] = (_) =>
          "io.heckel.ntfy";
      final repo = await buildRepo();
      await pumpEventQueue();

      await repo.onAppResumed();

      verify(
        () => subsonic.registerRemoteDevice(
          con,
          deviceId,
          any(),
          endpoint: endpointUrl,
          p256dh: "pubkey",
          auth: "authsecret",
        ),
      ).called(2);
      expect(repo.registered, isTrue);
    });

    test("resuming the app does nothing when disabled", () async {
      final repo = await buildRepo();

      await repo.onAppResumed();

      verifyNever(
        () => subsonic.registerRemoteDevice(
          any(),
          any(),
          any(),
          endpoint: any(named: "endpoint"),
          p256dh: any(named: "p256dh"),
          auth: any(named: "auth"),
        ),
      );
    });
  });
}
