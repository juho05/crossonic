/*
 * Copyright 2024-2026 Julian Hofmann (+ Crossonic contributors).
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

import 'dart:convert';
import 'dart:isolate';

import 'package:crossonic/data/repositories/logger/log.dart';
import 'package:crossonic/data/services/opensubsonic/auth.dart';
import 'package:crossonic/data/services/opensubsonic/exceptions.dart';
import 'package:crossonic/data/services/opensubsonic/models/album_info_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/album_list2_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/album_versions_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/albumid3_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/appears_on_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/artist_info2_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/artistid3_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/artists_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/child_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/genres_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/listenbrainz_config_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/lyrics_list_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/lyrics_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/music_folder_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/opensubsonic_extension_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/playlist_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/playlists_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/random_songs_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/remote_command_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/remote_control_info_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/remote_device_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/scan_status_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/search_result3_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/server_info.dart';
import 'package:crossonic/data/services/opensubsonic/models/songs_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/starred2_model.dart';
import 'package:crossonic/data/services/opensubsonic/models/token_info_model.dart';
import 'package:crossonic/utils/exceptions.dart';
import 'package:crossonic/utils/result.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

enum AlbumListType {
  random,
  newest,
  highest,
  frequent,
  recent,
  alphabeticalByName,
  alphabeticalByArtist,
  starred,
  byYear,
  byGenre,
}

enum SongsSortMode {
  title,
  random,
  release,
  added,
  lastPlayed,
  playCount,
  starred,
  bpm,
}

class SubsonicService {
  static const String _clientName = "crossonic";

  // maximum version allowed by airsonic-advanced
  static const String _protocolVersion = "1.15.0";

  static final http.Client _httpClient = http.Client();

  Future<Result<void>> updatePlaylist(
    Connection con,
    String playlistId, {
    String? name,
    String? comment,
    Iterable<String> songIdToAdd = const [],
    Iterable<int> songIndexToRemove = const [],
  }) async {
    return await _fetchJson(con, "updatePlaylist", {
      "playlistId": [playlistId],
      "name": name != null ? [name] : [],
      "comment": comment != null ? [comment] : [],
      "songIdToAdd": songIdToAdd,
      "songIndexToRemove": songIndexToRemove.map((i) => i.toString()),
    }, null);
  }

  Future<Result<void>> setPlaylistCover(
    Connection con,
    String id,
    String mime,
    Uint8List cover,
  ) async {
    final queryParams = generateQuery({
      "id": [id],
    }, con.auth);
    final queryStr = Uri(queryParameters: queryParams).query;
    try {
      final response = await http
          .post(
            Uri.parse(
              '${con.baseUri}/rest/crossonic/setPlaylistCover?$queryStr',
            ),
            body: cover,
            headers: {"Content-Type": mime},
          )
          .timeout(const Duration(minutes: 2));
      if (response.statusCode != 200 && response.statusCode != 201) {
        return Result.error(ServerException(response.statusCode));
      }
      final result = await _parseJsonResponse(response, null);
      switch (result) {
        case Err():
          return Result.error(result.error);
        case Ok():
          return const Result.ok(null);
      }
    } catch (e) {
      return Result.error(ConnectionException());
    }
  }

  Future<Result<PlaylistsModel>> getPlaylists(Connection con) async {
    return await _fetchObject(
      con,
      "getPlaylists",
      {},
      PlaylistsModel.fromJson,
      "playlists",
    );
  }

  Future<Result<PlaylistModel>> getPlaylist(Connection con, String id) async {
    return await _fetchObject(
      con,
      "getPlaylist",
      {
        "id": [id],
      },
      PlaylistModel.fromJson,
      "playlist",
    );
  }

  Future<Result<void>> deletePlaylist(Connection con, String id) async {
    return _fetchJson(con, "deletePlaylist", {
      "id": [id],
    }, null);
  }

  Future<Result<PlaylistModel?>> createPlaylist(
    Connection con, {
    String? playlistId,
    String? playlistName,
    Iterable<String> songIds = const [],
  }) async {
    return await _fetchObjectOptional(
      con,
      "createPlaylist",
      {
        "playlistId": playlistId != null ? [playlistId] : [],
        "name": playlistName != null ? [playlistName] : [],
        "songId": songIds,
      },
      PlaylistModel.fromJson,
      "playlist",
    );
  }

  Future<Result<ChildModel>> getSong(Connection con, String id) async {
    return await _fetchObject(
      con,
      "getSong",
      {
        "id": [id],
      },
      ChildModel.fromJson,
      "song",
    );
  }

  Future<Result<SongsModel>> getSongs(
    Connection con, {
    String? search,
    bool starred = false,
    int? minBpm,
    int? maxBpm,
    int? fromYear,
    int? toYear,
    List<String> genres = const [],
    List<String> artistIds = const [],
    List<String> albumIds = const [],
    SongsSortMode? orderBy,
    bool orderDesc = false,
    String? seed,
    int? count,
    int? offset,
    List<int> musicFolderIds = const [],
  }) async {
    return await _fetchObject(
      con,
      "crossonic/getSongs",
      {
        if (search != null) "search": [search],
        if (starred) "starred": [starred.toString()],
        if (minBpm != null) "minBpm": [minBpm.toString()],
        if (maxBpm != null) "maxBpm": [maxBpm.toString()],
        if (fromYear != null) "fromYear": [fromYear.toString()],
        if (toYear != null) "toYear": [toYear.toString()],
        "genre": genres,
        "artistId": artistIds,
        "albumId": albumIds,
        if (orderBy != null) "orderBy": [orderBy.name],
        if (orderDesc) "orderByDesc": [orderDesc.toString()],
        if (seed != null) "seed": [seed],
        if (count != null) "count": [count.toString()],
        if (offset != null) "offset": [offset.toString()],
        if (musicFolderIds.isNotEmpty)
          "musicFolderId": musicFolderIds.map((id) => id.toString()),
      },
      SongsModel.fromJson,
      "songs",
    );
  }

  Future<Result<SongsModel>> getSongsByGenre(
    Connection con,
    String genre, {
    int? count,
    int? offset,
    List<int> musicFolderIds = const [],
  }) async {
    return await _fetchObject(
      con,
      "getSongsByGenre",
      {
        "genre": [genre],
        "count": count != null ? [count.toString()] : [],
        "offset": offset != null ? [offset.toString()] : [],
        if (musicFolderIds.isNotEmpty)
          "musicFolderId": musicFolderIds.map((id) => id.toString()),
      },
      SongsModel.fromJson,
      "songsByGenre",
    );
  }

  Future<Result<LyricsModel>> getLyrics(
    Connection con,
    String artist,
    String title,
  ) async {
    return await _fetchObject(
      con,
      "getLyrics",
      {
        "title": [title],
        "artist": [artist],
      },
      LyricsModel.fromJson,
      "lyrics",
    );
  }

  Future<Result<LyricsListModel>> getLyricsBySongId(
    Connection con,
    String id,
  ) async {
    return await _fetchObject(
      con,
      "getLyricsBySongId",
      {
        "id": [id],
      },
      LyricsListModel.fromJson,
      "lyricsList",
    );
  }

  Future<Result<GenresModel>> getGenres(
    Connection con, {
    List<int> musicFolderIds = const [],
  }) async {
    return _fetchObject(
      con,
      "getGenres",
      {
        if (musicFolderIds.isNotEmpty)
          "musicFolderId": musicFolderIds.map((id) => id.toString()),
      },
      GenresModel.fromJson,
      "genres",
    );
  }

  Future<Result<void>> scrobble(
    Connection con,
    Iterable<({String songId, DateTime time, Duration listenDuration})>
    scrobbles,
    bool submission,
    bool includeListenDuration,
  ) async {
    if (scrobbles.isEmpty) return const Result.ok(null);
    assert(
      scrobbles.length == 1 || submission,
      "cannot set multiple now playing (submission == false) scrobbles",
    );
    return await _fetchJson(con, "scrobble", {
      "id": scrobbles.map((s) => s.songId),
      "time": scrobbles.map((s) => s.time.millisecondsSinceEpoch.toString()),
      "submission": [submission.toString()],
      "duration_ms": includeListenDuration
          ? scrobbles.map((s) => s.listenDuration.inMilliseconds.toString())
          : [],
    }, null);
  }

  Future<Result<ListenBrainzConfigModel>> getListenBrainzConfig(
    Connection con,
  ) async {
    return await _fetchObject(
      con,
      "crossonic/getListenBrainzConfig",
      {},
      ListenBrainzConfigModel.fromJson,
      "listenBrainzConfig",
    );
  }

  Future<Result<ListenBrainzConfigModel>> connectListenBrainz(
    Connection con,
    String token,
  ) async {
    return await _fetchObject(
      con,
      "crossonic/connectListenBrainz",
      {
        "token": [token],
      },
      ListenBrainzConfigModel.fromJson,
      "listenBrainzConfig",
    );
  }

  Future<Result<ListenBrainzConfigModel>> updateListenBrainzConfig(
    Connection con, {
    bool? scrobble,
    bool? syncFeedback,
  }) async {
    return await _fetchObject(
      con,
      "crossonic/updateListenBrainzConfig",
      {
        if (scrobble != null) "scrobble": [scrobble.toString()],
        if (syncFeedback != null) "syncFeedback": [syncFeedback.toString()],
      },
      ListenBrainzConfigModel.fromJson,
      "listenBrainzConfig",
    );
  }

  Future<Result<RemoteControlInfoModel>> getRemoteControlInfo(
    Connection con,
  ) async {
    return await _fetchObject(
      con,
      "crossonic/getRemoteControlInfo",
      {},
      RemoteControlInfoModel.fromJson,
      "remoteControlInfo",
    );
  }

  Future<Result<RemoteDeviceModel>> registerRemoteDevice(
    Connection con,
    String id,
    String name, {
    String? endpoint,
    String? p256dh,
    String? auth,
  }) async {
    return await _fetchObject(
      con,
      "crossonic/registerRemoteDevice",
      {
        "id": [id],
        "name": [name],
        if (endpoint != null) "endpoint": [endpoint],
        if (endpoint != null && p256dh != null) "p256dh": [p256dh],
        if (endpoint != null && auth != null) "auth": [auth],
      },
      RemoteDeviceModel.fromJson,
      "remoteDevice",
    );
  }

  Future<Result<void>> unregisterRemoteDevice(Connection con, String id) async {
    return await _fetchJson(con, "crossonic/unregisterRemoteDevice", {
      "id": [id],
    }, null);
  }

  Future<Result<RemoteCommandsModel>> getPendingRemoteCommands(
    Connection con,
    String deviceId,
  ) async {
    return await _fetchObject(
      con,
      "crossonic/getPendingRemoteCommands",
      {
        "device": [deviceId],
      },
      RemoteCommandsModel.fromJson,
      "remoteCommands",
    );
  }

  Future<Result<void>> ackRemoteCommand(
    Connection con,
    String id,
    String deviceId,
    String status, {
    String? error,
  }) async {
    return await _fetchJson(con, "crossonic/ackRemoteCommand", {
      "id": [id],
      "device": [deviceId],
      "status": [status],
      if (error != null) "error": [error],
    }, null);
  }

  Future<Result<RemoteCommandModel>> sendRemoteCommand(
    Connection con, {
    required String deviceId,
    required String commandId,
    required String action,
    String? targetId,
    int? index,
    String? songId,
    int? wait,
  }) async {
    return await _fetchObject(
      con,
      "crossonic/sendRemoteCommand",
      {
        "device": [deviceId],
        "commandId": [commandId],
        "action": [action],
        if (targetId != null) "id": [targetId],
        if (index != null) "index": [index.toString()],
        if (songId != null) "songId": [songId],
        if (wait != null) "wait": [wait.toString()],
      },
      RemoteCommandModel.fromJson,
      "remoteCommand",
    );
  }

  Future<Result<RemoteCommandModel>> getRemoteCommandStatus(
    Connection con,
    String id, {
    String? since,
    int? wait,
  }) async {
    return await _fetchObject(
      con,
      "crossonic/getRemoteCommandStatus",
      {
        "id": [id],
        if (since != null) "since": [since],
        if (wait != null) "wait": [wait.toString()],
      },
      RemoteCommandModel.fromJson,
      "remoteCommand",
    );
  }

  Future<Result<ScanStatusModel>> startScan(
    Connection con, {
    bool fullScan = false,
  }) async {
    return await _fetchObject(
      con,
      "startScan",
      {
        "fullScan": [fullScan.toString()],
      },
      ScanStatusModel.fromJson,
      "scanStatus",
    );
  }

  Future<Result<ScanStatusModel>> getScanStatus(Connection con) async {
    return await _fetchObject(
      con,
      "getScanStatus",
      {},
      ScanStatusModel.fromJson,
      "scanStatus",
    );
  }

  Future<Result<ArtistsModel>> getArtists(
    Connection con, {
    List<int> musicFolderIds = const [],
  }) async {
    return await _fetchObject(
      con,
      "getArtists",
      {
        if (musicFolderIds.isNotEmpty)
          "musicFolderId": musicFolderIds.map((id) => id.toString()),
      },
      ArtistsModel.fromJson,
      "artists",
    );
  }

  Future<Result<SearchResult3Model>> search3(
    Connection con,
    String query, {
    int? artistCount,
    int? artistOffset,
    int? albumCount,
    int? albumOffset,
    int? songCount,
    int? songOffset,
    bool? onlyAlbumArtists,
    List<int> musicFolderIds = const [],
  }) async {
    return _fetchObject(
      con,
      "search3",
      {
        "query": [query],
        "artistCount": artistCount != null ? [artistCount.toString()] : [],
        "artistOffset": artistOffset != null ? [artistOffset.toString()] : [],
        "albumCount": albumCount != null ? [albumCount.toString()] : [],
        "albumOffset": albumOffset != null ? [albumOffset.toString()] : [],
        "songCount": songCount != null ? [songCount.toString()] : [],
        "songOffset": songOffset != null ? [songOffset.toString()] : [],
        "onlyAlbumArtists": onlyAlbumArtists != null
            ? [onlyAlbumArtists.toString()]
            : [],
        if (musicFolderIds.isNotEmpty)
          "musicFolderId": musicFolderIds.map((id) => id.toString()),
      },
      SearchResult3Model.fromJson,
      "searchResult3",
    );
  }

  Future<Result<AlbumList2Model>> getAlbumList2(
    Connection con,
    AlbumListType type, {
    int? size,
    int? offset,
    int? fromYear,
    int? toYear,
    String? genre,
    String? seed,
    List<int> musicFolderIds = const [],
  }) async {
    return await _fetchObject(
      con,
      "getAlbumList2",
      {
        "type": [type.name],
        "size": size != null ? [size.toString()] : [],
        "offset": offset != null ? [offset.toString()] : [],
        "fromYear": fromYear != null ? [fromYear.toString()] : [],
        "toYear": toYear != null ? [toYear.toString()] : [],
        "genre": genre != null ? [genre] : [],
        "seed": seed != null ? [seed] : [],
        if (musicFolderIds.isNotEmpty)
          "musicFolderId": musicFolderIds.map((id) => id.toString()),
      },
      AlbumList2Model.fromJson,
      "albumList2",
    );
  }

  Future<Result<ArtistInfo2Model>> getArtistInfo2(
    Connection con,
    String id, {
    int? count,
    bool? includeNotPresent,
  }) {
    return _fetchObject(
      con,
      "getArtistInfo2",
      {
        "id": [id],
        "count": count != null ? [count.toString()] : [],
        "includeNotPresent": includeNotPresent != null
            ? [includeNotPresent.toString()]
            : [],
      },
      ArtistInfo2Model.fromJson,
      "artistInfo2",
    );
  }

  Future<Result<ArtistID3Model>> getArtist(Connection con, String id) async {
    return _fetchObject(
      con,
      "getArtist",
      {
        "id": [id],
      },
      ArtistID3Model.fromJson,
      "artist",
    );
  }

  Future<Result<AppearsOnModel>> getAppearsOn(
    Connection con,
    String artistId, {
    List<int> musicFolderIds = const [],
  }) async {
    return _fetchObject(
      con,
      "crossonic/getAppearsOn",
      {
        "artistId": [artistId],
        if (musicFolderIds.isNotEmpty)
          "musicFolderId": musicFolderIds.map((id) => id.toString()),
      },
      AppearsOnModel.fromJson,
      "appearsOn",
    );
  }

  Future<Result<AlbumVersionsModel>> getAlternateAlbumVersions(
    Connection con,
    String albumId, {
    List<int> musicFolderIds = const [],
  }) async {
    return _fetchObject(
      con,
      "crossonic/getAlternateAlbumVersions",
      {
        "albumId": [albumId],
        if (musicFolderIds.isNotEmpty)
          "musicFolderId": musicFolderIds.map((id) => id.toString()),
      },
      AlbumVersionsModel.fromJson,
      "albumVersions",
    );
  }

  Future<Result<AlbumInfoModel>> getAlbumInfo2(Connection con, String id) {
    return _fetchObject(
      con,
      "getAlbumInfo2",
      {
        "id": [id],
      },
      AlbumInfoModel.fromJson,
      "albumInfo",
    );
  }

  Future<Result<AlbumID3Model>> getAlbum(Connection con, String id) {
    return _fetchObject(
      con,
      "getAlbum",
      {
        "id": [id],
      },
      AlbumID3Model.fromJson,
      "album",
    );
  }

  Future<Result<void>> star(
    Connection con, {
    Iterable<String> ids = const [],
    Iterable<String> albumIds = const [],
    Iterable<String> artistIds = const [],
  }) async {
    return await _fetchJson(con, "star", {
      "id": ids,
      "albumId": albumIds,
      "artistId": artistIds,
    }, null);
  }

  Future<Result<void>> unstar(
    Connection con, {
    Iterable<String> ids = const [],
    Iterable<String> albumIds = const [],
    Iterable<String> artistIds = const [],
  }) async {
    return await _fetchJson(con, "unstar", {
      "id": ids,
      "albumId": albumIds,
      "artistId": artistIds,
    }, null);
  }

  Future<Result<Starred2Model>> getStarred2(
    Connection con, {
    List<int> musicFolderIds = const [],
  }) async {
    return await _fetchObject(
      con,
      "getStarred2",
      {
        if (musicFolderIds.isNotEmpty)
          "musicFolderId": musicFolderIds.map((id) => id.toString()),
      },
      Starred2Model.fromJson,
      "starred2",
    );
  }

  Future<Result<RandomSongsModel>> getRandomSongs(
    Connection con, {
    int? size,
    int? offset,
    String? seed,
    String? genre,
    int? fromYear,
    int? toYear,
    List<int> musicFolderIds = const [],
  }) async {
    return await _fetchObject(
      con,
      "getRandomSongs",
      {
        if (size != null) "size": [size.toString()],
        if (offset != null) "offset": [offset.toString()],
        if (seed != null) "seed": [seed],
        if (genre != null) "genre": [genre],
        if (fromYear != null) "fromYear": [fromYear.toString()],
        if (toYear != null) "toYear": [toYear.toString()],
        if (musicFolderIds.isNotEmpty)
          "musicFolderId": musicFolderIds.map((id) => id.toString()),
      },
      RandomSongsModel.fromJson,
      "randomSongs",
    );
  }

  Future<Result<MusicFoldersModel>> getMusicFolders(Connection con) async {
    return await _fetchObject(
      con,
      "getMusicFolders",
      {},
      MusicFoldersModel.fromJson,
      "musicFolders",
    );
  }

  Future<Result<void>> ping(Connection con) async {
    return _fetchJson(con, "ping", {}, null);
  }

  Future<Result<Iterable<OpenSubsonicExtensionModel>>>
  getOpenSubsonicExtensions(Connection con) async {
    return _fetchList(
      con,
      "getOpenSubsonicExtensions",
      {},
      OpenSubsonicExtensionModel.fromJson,
      "openSubsonicExtensions",
    );
  }

  Future<Result<TokenInfoModel>> tokenInfo(Connection con) async {
    return await _fetchObject(
      con,
      "tokenInfo",
      {},
      TokenInfoModel.fromJson,
      "tokenInfo",
    );
  }

  Future<Result<ServerInfo>> fetchServerInfo(Uri baseUri) async {
    final result = await _request(baseUri, "ping", {}, EmptyAuth(), false);
    switch (result) {
      case Err():
        return Result.error(result.error);
      case Ok<http.Response>():
    }
    final response = result.value;
    try {
      final json =
          response.headers["content-type"]?.contains("charset") ?? false
          ? response.body
          : utf8.decode(response.bodyBytes);
      Map<String, dynamic> body = jsonDecode(json);
      if (!body.containsKey("subsonic-response")) {
        return const Result.error(
          UnexpectedResponseException("subsonic-response object missing"),
        );
      }
      final res = body["subsonic-response"] as Map<String, dynamic>;
      if (!res.containsKey("version")) {
        return const Result.error(
          UnexpectedResponseException("version field missing"),
        );
      }

      final version = res["version"] as String;

      return Result.ok(
        ServerInfo(
          subsonicVersion: version,
          serverVersion: res.containsKey("serverVersion")
              ? res["serverVersion"]
              : null,
          type: res.containsKey("type") ? res["type"] : null,
          isOpenSubsonic:
              res.containsKey("openSubsonic") && res["openSubsonic"],
          isCrossonic: res.containsKey("crossonic") && res["crossonic"],
          crossonicVersion: res.containsKey("crossonicVersion")
              ? res["crossonicVersion"]
              : null,
        ),
      );
    } catch (e) {
      return Result.error(UnexpectedResponseException(e.toString()));
    }
  }

  Future<Result<T?>> _fetchObjectOptional<T>(
    Connection con,
    String endpointName,
    Map<String, Iterable<String>> queryParams,
    T Function(Map<String, dynamic>) fromJson,
    String responseKey,
  ) async {
    final result = await _fetchJson(
      con,
      endpointName,
      queryParams,
      responseKey,
      optionalResponse: true,
    );
    switch (result) {
      case Err():
        return Result.error(result.error);
      case Ok<dynamic>():
        if (result.value == null) {
          return Result.ok(null);
        }
        return Result.ok(fromJson(result.value));
    }
  }

  Future<Result<T>> _fetchObject<T>(
    Connection con,
    String endpointName,
    Map<String, Iterable<String>> queryParams,
    T Function(Map<String, dynamic>) fromJson,
    String responseKey,
  ) async {
    final result = await _fetchJson(
      con,
      endpointName,
      queryParams,
      responseKey,
    );
    switch (result) {
      case Err():
        return Result.error(result.error);
      case Ok<dynamic>():
        return Result.ok(fromJson(result.value));
    }
  }

  Future<Result<Iterable<T>>> _fetchList<T>(
    Connection con,
    String endpointName,
    Map<String, Iterable<String>> queryParams,
    T Function(Map<String, dynamic>) fromJson,
    String responseKey,
  ) async {
    final result = await _fetchJson(
      con,
      endpointName,
      queryParams,
      responseKey,
    );
    switch (result) {
      case Err():
        return Result.error(result.error);
      case Ok<dynamic>():
        final list = result.value as List<dynamic>;
        return Result.ok(
          list.map((dynamic obj) => fromJson(obj as Map<String, dynamic>)),
        );
    }
  }

  Future<Result<dynamic>> _fetchJson(
    Connection con,
    String endpointName,
    Map<String, Iterable<String>> queryParams,
    String? responseKey, {
    bool optionalResponse = false,
  }) async {
    try {
      final result = await _request(
        con.baseUri,
        endpointName,
        queryParams,
        con.auth,
        con.supportsPost,
      );
      switch (result) {
        case Err():
          return Result.error(result.error);
        case Ok<http.Response>():
      }
      return await _parseJsonResponse(
        result.value,
        responseKey,
        optionalResponse: optionalResponse,
      );
    } catch (e) {
      return Result.error(UnexpectedResponseException(e.toString()));
    }
  }

  static const _isolateDecodeThreshold = 32 * 1024;

  static Future<Map<String, dynamic>> _decodeBody(http.Response response) {
    final contentType = response.headers["content-type"]?.toLowerCase() ?? "";
    final hasCharset = contentType.contains("charset");
    final bytes = response.bodyBytes;
    Map<String, dynamic> decode() =>
        jsonDecode(hasCharset ? response.body : utf8.decode(bytes))
            as Map<String, dynamic>;
    if (kIsWeb ||
        (hasCharset && !contentType.contains("utf-8")) ||
        bytes.length < _isolateDecodeThreshold) {
      return Future.value(decode());
    }
    return Isolate.run(
      () => jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>,
    );
  }

  Future<Result<dynamic>> _parseJsonResponse(
    http.Response response,
    String? responseKey, {
    bool optionalResponse = false,
  }) async {
    final Map<String, dynamic> body = await _decodeBody(response);
    if (!body.containsKey("subsonic-response")) {
      return const Result.error(
        UnexpectedResponseException("subsonic-response object missing"),
      );
    }
    final res = body["subsonic-response"] as Map<String, dynamic>;
    if (!res.containsKey("status")) {
      return const Result.error(
        UnexpectedResponseException("status field missing"),
      );
    }
    if (res["status"] != "ok") {
      if (!res.containsKey("error")) {
        return const Result.error(
          UnexpectedResponseException("status not ok (no error message)"),
        );
      }
      final error = res["error"] as Map<String, dynamic>;
      final code = error["code"] as int;
      final message = error.containsKey("message")
          ? error["message"] as String
          : null;
      if (code == SubsonicErrorCode.incorrectCredentials.code ||
          code == SubsonicErrorCode.invalidAPIKey.code) {
        return Result.error(UnauthenticatedException());
      } else {
        return Result.error(
          SubsonicException(
            SubsonicErrorCode.fromCode(code),
            message ?? "no error message",
          ),
        );
      }
    }
    if (responseKey != null) {
      if (!res.containsKey(responseKey)) {
        if (optionalResponse) {
          return const Result.ok(null);
        }
        return Result.error(
          UnexpectedResponseException(
            "response does not contain expected field: $responseKey",
          ),
        );
      }
      return Result.ok(res[responseKey]);
    }
    return const Result.ok(null);
  }

  Future<Result<http.Response>> _request(
    Uri baseUri,
    String endpointName,
    Map<String, Iterable<String>> queryParams,
    SubsonicAuth auth,
    bool post,
  ) async {
    queryParams = generateQuery(queryParams, auth);
    final queryUri = Uri(queryParameters: queryParams);
    final sanitizedQueryUri = sanitizeUrl(queryUri);
    Log.debug(
      "${post ? "POST" : "GET"} $endpointName?${sanitizedQueryUri!.query}",
    );
    try {
      final response = post
          ? await _httpClient
                .post(
                  Uri.parse('$baseUri/rest/$endpointName'),
                  body: queryUri.query,
                  headers: {
                    "Content-Type": "application/x-www-form-urlencoded",
                  },
                )
                .timeout(const Duration(seconds: 15))
          : await _httpClient
                .get(Uri.parse('$baseUri/rest/$endpointName?${queryUri.query}'))
                .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200 && response.statusCode != 201) {
        if (response.statusCode == 401) {
          throw UnauthenticatedException();
        }
        throw ServerException(response.statusCode);
      }
      return Result.ok(response);
    } catch (e, st) {
      Log.error(
        "Failed to connect to server: ${post ? "POST" : "GET"} $endpointName?${sanitizedQueryUri.query}",
        e: sanitizeException(e),
        st: st,
      );
      return Result.error(ConnectionException());
    }
  }

  Map<String, Iterable<String>> generateQuery(
    Map<String, Iterable<String>> query,
    SubsonicAuth auth, {
    bool constantSalt = false,
  }) {
    final queryParams = constantSalt
        ? auth.queryParamsCacheFriendly
        : auth.queryParams;
    return {
      ...query,
      'c': [_clientName],
      'f': ['json'],
      'v': [_protocolVersion],
      ...queryParams.map((String key, String value) => MapEntry(key, [value])),
    };
  }

  Uri getCoverUri(
    Connection con,
    String id, {
    int? size,
    bool constantSalt = false,
  }) {
    final query = generateQuery(
      {
        "id": [id],
        "size": size != null ? [size.toString()] : [],
      },
      con.auth,
      constantSalt: constantSalt,
    );
    return Uri.parse(
      '${con.baseUri}/rest/getCoverArt${Uri(queryParameters: query)}',
    );
  }

  static Uri? sanitizeUrl(Uri? url) {
    if (url == null) return null;
    final query = Map.of(url.queryParametersAll);
    if (query.containsKey("p")) {
      query["p"] = ["xxx"];
    }
    if (query.containsKey("t")) {
      query["t"] = ["xxx"];
    }
    if (query.containsKey("s")) {
      query["s"] = ["xxx"];
    }
    if (query.containsKey("apiKey")) {
      query["apiKey"] = ["xxx"];
    }

    final userInfoParts = url.userInfo.split(":");
    for (var i = 1; i < userInfoParts.length; i++) {
      userInfoParts[i] = "xxx";
    }

    return url.replace(
      queryParameters: query,
      userInfo: userInfoParts.join(":"),
    );
  }

  // Handles xml-escaped (&amp;) and double-escaped (&amp;amp;) separators, so
  // it must run on the raw string, not parsed uris.
  static final _credentialParam = RegExp(
    r'([?&](?:amp;)*(?:p|t|s|apiKey)=)[^&<\s]*',
  );

  // redacts credential query params of urls embedded in arbitrary text
  static String sanitizeText(String text) =>
      text.replaceAllMapped(_credentialParam, (m) => "${m[1]}xxx");

  static Object sanitizeException(Object e) => e is http.ClientException
      ? http.ClientException(e.message, sanitizeUrl(e.uri))
      : e;
}
