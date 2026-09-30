/*
 * Copyright 2024-2026 Julian Hofmann (+ Crossonic contributors).
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

import 'package:crossonic/data/repositories/auth/models/server_features.dart';
import 'package:crossonic/data/repositories/settings/transcoding.dart';
import 'package:flutter_system_integration/flutter_system_integration.dart';

class ServerSupport {
  // auth types
  bool get apiKeyAuth => _features.apiKeyAuthentication.contains(1);
  bool get tokenAuth => _features.supportsTokenAuth;
  bool get passwordAuth => _features.supportsPasswordAuth;

  // OpenSubsonic
  bool get formPost => _features.formPost.contains(1);
  bool get transcodeOffset => _features.transcodeOffset.contains(1);
  bool get songLyricsById => _features.songLyrics.contains(1);
  bool get emptySearchString => _features.isOpenSubsonic;

  // Crossonic
  bool get changePlaylistCover => _features.isCrossonic;
  bool get scrobbleDuration => _features.isCrossonic;
  bool get listenBrainzConfig => _features.isCrossonic;
  bool get timeOffsetMs =>
      _features.isMinCrossonicVersion(const Version(major: 0, minor: 1));
  bool get searchOnlyAlbumArtistsParam =>
      _features.isMinCrossonicVersion(const Version(major: 0, minor: 3));
  bool get appearsOn =>
      _features.isMinCrossonicVersion(const Version(major: 0, minor: 3));
  bool get listenBrainzSettings =>
      _features.isMinCrossonicVersion(const Version(major: 0, minor: 3));
  bool get getSongs =>
      _features.isMinCrossonicVersion(const Version(major: 0, minor: 3));
  bool get getAlternateAlbumVersions =>
      _features.isMinCrossonicVersion(const Version(major: 0, minor: 3));
  bool get randomSeed =>
      _features.isMinCrossonicVersion(const Version(major: 0, minor: 3));

  bool get scanType =>
      _features.isMinCrossonicVersion(const Version(major: 0, minor: 2)) ||
      _features.isNavidrome;

  bool get musicFolders =>
      !_features.isCrossonic ||
      _features.isMinCrossonicVersion(const Version(major: 0, minor: 4));

  bool get multipleActiveMusicFolders =>
      _features.isNavidrome ||
      _features.isMinCrossonicVersion(const Version(major: 0, minor: 4));

  bool get getGenresMusicFolderIds =>
      _features.isMinCrossonicVersion(const Version(major: 0, minor: 4));

  bool get remoteControl =>
      _features.isMinCrossonicVersion(const Version(major: 0, minor: 5));

  List<TranscodingCodec> get transcodeCodecs => _features.isCrossonic
      ? [
          TranscodingCodec.serverDefault,
          TranscodingCodec.raw,
          TranscodingCodec.mp3,
          TranscodingCodec.opus,
          TranscodingCodec.vorbis,
        ]
      : [TranscodingCodec.serverDefault, TranscodingCodec.raw];
  bool get albumMBIDIsReleaseGroupMBID => _features.isCrossonic;

  final ServerFeatures _features;
  ServerSupport({required this._features});
}
