/*
 * Copyright 2024-2026 Julian Hofmann (+ Crossonic contributors).
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:background_downloader/background_downloader.dart' as bd;
import 'package:crossonic/data/repositories/androidauto/androidauto_repository.dart';
import 'package:crossonic/data/repositories/audio/casting/device_manager.dart';
import 'package:crossonic/data/repositories/audio/playback_actions.dart';
import 'package:crossonic/data/repositories/audio/playback_manager.dart';
import 'package:crossonic/data/repositories/audio/player_manager.dart';
import 'package:crossonic/data/repositories/audio/players/android_player.dart';
import 'package:crossonic/data/repositories/audio/players/local_song_source.dart';
import 'package:crossonic/data/repositories/audio/players/mediakit_player.dart';
import 'package:crossonic/data/repositories/audio/players/player.dart';
import 'package:crossonic/data/repositories/audio/queue/queue_manager.dart';
import 'package:crossonic/data/repositories/auth/auth_repository.dart';
import 'package:crossonic/data/repositories/cover/cover_repository.dart';
import 'package:crossonic/data/repositories/keyvalue/key_value_repository.dart';
import 'package:crossonic/data/repositories/logger/log.dart';
import 'package:crossonic/data/repositories/logger/log_repository.dart';
import 'package:crossonic/data/repositories/playlist/downloader_storage.dart';
import 'package:crossonic/data/repositories/playlist/playlist_repository.dart';
import 'package:crossonic/data/repositories/playlist/song_downloader.dart';
import 'package:crossonic/data/repositories/prefetch/queue_prefetcher.dart';
import 'package:crossonic/data/repositories/remote/remote_control_repository.dart';
import 'package:crossonic/data/repositories/scrobble/scrobbler.dart';
import 'package:crossonic/data/repositories/settings/settings_repository.dart';
import 'package:crossonic/data/repositories/song/song_repository.dart';
import 'package:crossonic/data/repositories/subsonic/favorites_repository.dart';
import 'package:crossonic/data/repositories/subsonic/music_folders_repository.dart';
import 'package:crossonic/data/repositories/subsonic/subsonic_repository.dart';
import 'package:crossonic/data/repositories/themeManager/theme_manager.dart';
import 'package:crossonic/data/services/database/database.dart';
import 'package:crossonic/data/services/media_integration/android.dart';
import 'package:crossonic/data/services/media_integration/media_integration.dart';
import 'package:crossonic/data/services/methodchannel/method_channel_service.dart';
import 'package:crossonic/data/services/opensubsonic/subsonic_service.dart';
import 'package:crossonic/data/services/upnp/upnp_service.dart';
import 'package:crossonic/system_integration.dart';
import 'package:crossonic/utils/exit.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_system_integration/flutter_system_integration.dart';
import 'package:optimize_battery/optimize_battery.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';

// A push message or Android Auto can start the app without an activity, the
// request dialog needs one.
void _requestBatteryOptimizationExemptionWhenVisible() {
  Future<void> request() async {
    try {
      if (!await OptimizeBattery.isIgnoringBatteryOptimizations()) {
        Log.info("battery optimization is not disabled, asking user...");
        await OptimizeBattery.stopOptimizingBatteryUsage();
      } else {
        Log.info("battery optimization is disabled");
      }
    } catch (e, st) {
      Log.error(
        "failed to request battery optimization exemption",
        e: e,
        st: st,
      );
    }
  }

  if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
    request();
    return;
  }
  AppLifecycleListener? listener;
  listener = AppLifecycleListener(
    onStateChange: (state) {
      if (state != AppLifecycleState.resumed) return;
      listener?.dispose();
      listener = null;
      request();
    },
  );
}

Future<List<SingleChildWidget>> createProviders({
  required MethodChannelService methodChannelService,
  required LogRepository logRepository,
}) async {
  final database = Database();

  await logRepository.enablePersistence(database);

  if (!kIsWeb) {
    await DownloaderStorage.register(database);
    bd.FileDownloader().configure(
      globalConfig: [
        // limit concurrent downloads per group to 5
        (bd.Config.holdingQueue, (null, null, 5)),
      ],
      iOSConfig: (bd.Config.excludeFromCloudBackup, true),
    );
  }

  final subsonicService = SubsonicService();

  final keyValueRepository = KeyValueRepository(database: database);

  AuthRepository authRepository;
  try {
    authRepository = AuthRepository(
      openSubsonicService: subsonicService,
      keyValueRepository: keyValueRepository,
      database: database,
    );
    await authRepository.loadState();
  } on Exception catch (e, st) {
    Log.fatal("Failed to initialize auth repository", e: e, st: st);
    exit(1);
  }

  final favoritesRepository = FavoritesRepository(
    auth: authRepository,
    subsonic: subsonicService,
    database: database,
  );

  final songRepository = SongRepository(
    db: database,
    favorites: favoritesRepository,
  );

  final musicFoldersRepo = MusicFoldersRepository(
    auth: authRepository,
    subsonic: subsonicService,
    keyValue: keyValueRepository,
  );
  await musicFoldersRepo.load();

  final subsonicRepository = SubsonicRepository(
    authRepository: authRepository,
    subsonicService: subsonicService,
    favoritesRepository: favoritesRepository,
    songRepository: songRepository,
    musicFoldersRepository: musicFoldersRepo,
  );

  final settings = SettingsRepository(
    authRepository: authRepository,
    keyValueRepository: keyValueRepository,
    subsonic: subsonicRepository,
  );
  await settings.load();

  final songDownloader = SongDownloader(
    db: database,
    auth: authRepository,
    subsonic: subsonicService,
  );
  if (!kIsWeb) {
    await songDownloader.init();
    Log.debug("resuming download tasks from background");
    await bd.FileDownloader().resumeFromBackground();
    Timer(const Duration(seconds: 5), () {
      Log.debug("rescheduling killed download tasks");
      bd.FileDownloader().rescheduleKilledTasks();
    });
  }

  final queueManager = QueueManager(
    db: database,
    keyValue: keyValueRepository,
    songRepo: songRepository,
  );
  await queueManager.init();

  final queuePrefetcher = QueuePrefetcher(
    auth: authRepository,
    subsonic: subsonicService,
    songDownloader: songDownloader,
    queue: queueManager,
    settings: settings.prefetch,
    transcoding: settings.transcoding,
  );
  if (!kIsWeb) {
    await queuePrefetcher.init();
  }

  final CompositeLocalSource compositeLocalSource = CompositeLocalSource([
    songDownloader,
    queuePrefetcher,
  ]);

  final coverRepository = CoverRepository(
    authRepository: authRepository,
    subsonicRepository: subsonicRepository,
    database: database,
  );

  final playlistRepository = PlaylistRepository(
    subsonic: subsonicService,
    auth: authRepository,
    db: database,
    coverRepository: coverRepository,
    songDownloader: songDownloader,
    songRepository: songRepository,
  );

  final MediaIntegration mediaIntegration;
  if (!kIsWeb && Platform.isWindows) {
    Log.debug("initializing audio service");
    final smtc = SMTCIntegration();
    mediaIntegration = smtc;
  } else {
    if (!kIsWeb &&
        Platform.isAndroid &&
        !(const bool.fromEnvironment("PLAYSTORE", defaultValue: false))) {
      _requestBatteryOptimizationExemptionWhenVisible();
    }

    Log.debug("initializing audio service");
    if (!kIsWeb && Platform.isAndroid) {
      mediaIntegration = MediaIntegrationAndroid(
        methodChannel: methodChannelService,
        coverRepo: coverRepository,
      );
    } else {
      final audioService = await AudioService.init(
        builder: () => AudioServiceIntegration(),
        config: const AudioServiceConfig(
          androidNotificationChannelId: "org.crossonic.app",
          androidNotificationChannelName: "Music playback",
          androidNotificationIcon: "drawable/ic_stat_crossonic",
          androidNotificationChannelDescription: "Playback notification",
        ),
        cacheManager: kIsWeb ? null : coverRepository,
      );
      mediaIntegration = audioService;
    }
  }

  final AudioPlayer localPlayer;
  if (!kIsWeb && Platform.isAndroid) {
    localPlayer = AudioPlayerAndroid(
      methodChannel: methodChannelService,
      coverRepository: coverRepository,
      downloader: compositeLocalSource,
      settings: settings,
    );
  } else {
    final player = AudioPlayerMediaKit(
      downloader: compositeLocalSource,
      integration: mediaIntegration,
    );
    await player.init();
    localPlayer = player;
  }

  final playerManager = PlayerManager(localPlayer: localPlayer);

  final upnpService = UpnpService();

  final deviceManager = DeviceManager(
    localSource: compositeLocalSource,
    upnpService: upnpService,
  );

  final playbackManager = PlaybackManager(
    authRepository: authRepository,
    playerManager: playerManager,
    queueManager: queueManager,
    deviceManager: deviceManager,
    settingsRepository: settings,
    subsonicRepository: subsonicRepository,
    integration: mediaIntegration,
    methodChannel: methodChannelService,
    queuePrefetcher: queuePrefetcher,
  );

  final playbackActions = PlaybackActions(
    playbackManager: playbackManager,
    subsonicRepository: subsonicRepository,
    playlistRepository: playlistRepository,
  );

  final RemoteControlRepository? remoteControlRepository =
      RemoteControlRepository.platformSupported
      ? RemoteControlRepository(
          authRepository: authRepository,
          subsonicService: subsonicService,
          keyValueRepository: keyValueRepository,
          methodChannelService: methodChannelService,
          playbackActions: playbackActions,
          workaroundSettings: settings.workarounds,
        )
      : null;
  if (remoteControlRepository != null) {
    AppLifecycleListener(onResume: remoteControlRepository.onAppResumed);
  }

  return [
    Provider.value(value: methodChannelService),
    Provider.value(value: logRepository),
    Provider.value(value: playbackManager),
    Provider.value(value: playbackActions),
    if (remoteControlRepository != null)
      ChangeNotifierProvider.value(value: remoteControlRepository),
    ChangeNotifierProvider(
      create: (context) => ThemeManager(
        keyValue: keyValueRepository,
        appearanceSettings: settings.appearanceSettings,
      ),
      lazy: false,
    ),
    Provider.value(value: database),
    Provider.value(value: keyValueRepository),
    Provider(
      create: (context) => GitHubService(config: systemIntegrationConfig),
    ),
    Provider(
      create: (context) => VersionRepository(
        config: systemIntegrationConfig,
        github: context.read(),
        keyValue: keyValueRepository,
      ),
    ),
    Provider.value(value: subsonicService),
    ChangeNotifierProvider.value(value: authRepository),
    ChangeNotifierProvider.value(value: musicFoldersRepo),
    ChangeNotifierProvider.value(value: favoritesRepository),
    ChangeNotifierProvider.value(value: songDownloader),
    ChangeNotifierProvider.value(value: queuePrefetcher),
    Provider.value(value: compositeLocalSource),
    Provider.value(value: subsonicRepository),
    Provider.value(value: settings),
    Provider.value(value: coverRepository),
    Provider(
      create: (context) => Scrobbler.enable(
        playbackManager: context.read(),
        authRepository: context.read(),
        database: context.read(),
        subsonicService: context.read(),
      ),
      dispose: (context, value) => value.dispose(),
      lazy: false,
    ),
    if (!kIsWeb && Platform.isAndroid)
      Provider(
        create: (context) => AndroidAutoRepository(
          methodChannel: methodChannelService,
          playlistRepo: playlistRepository,
          coverRepository: coverRepository,
          playbackManager: context.read(),
          playbackActions: playbackActions,
        ),
        lazy: false,
      ),
    ChangeNotifierProvider.value(value: playlistRepository),
    ChangeNotifierProvider(
      create: (context) => VersionCheckerViewModel(
        keyValue: keyValueRepository,
        versionRepo: context.read(),
        settings: settings.versionChecking,
      )..check(),
    ),
    if (AppImageRepository.isAppImage)
      Provider(
        create: (context) => AppImageRepository(
          config: systemIntegrationConfig,
          keyValue: keyValueRepository,
        ),
      ),
    if (AppImageRepository.isAppImage)
      ChangeNotifierProvider(
        create: (context) =>
            IntegrateAppImageViewModel(appImageRepository: context.read())
              ..check(),
      ),
    if (AutoUpdateRepository.autoUpdatesSupported(systemIntegrationConfig))
      ChangeNotifierProvider(
        create: (context) => AutoUpdateRepository(
          config: systemIntegrationConfig,
          versionRepository: context.read(),
          github: context.read(),
          beforeExit: exitApp,
        ),
      ),
  ];
}
