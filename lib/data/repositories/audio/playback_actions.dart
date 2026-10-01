/*
 * Copyright 2024-2026 Julian Hofmann (+ Crossonic contributors).
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

import 'package:crossonic/data/repositories/audio/playback_manager.dart';
import 'package:crossonic/data/repositories/logger/log.dart';
import 'package:crossonic/data/repositories/playlist/playlist_repository.dart';
import 'package:crossonic/data/repositories/subsonic/models/album.dart';
import 'package:crossonic/data/repositories/subsonic/models/artist.dart';
import 'package:crossonic/data/repositories/subsonic/models/song.dart';
import 'package:crossonic/data/repositories/subsonic/subsonic_repository.dart';
import 'package:crossonic/utils/exceptions.dart';
import 'package:crossonic/utils/result.dart';

sealed class PlayTarget {
  const PlayTarget();

  const factory PlayTarget.songs(Iterable<Song> songs) = SongsPlayTarget;

  const factory PlayTarget.song(String id) = SongPlayTarget;

  const factory PlayTarget.album(String id, {Album? album}) = AlbumPlayTarget;

  const factory PlayTarget.albums(Iterable<Album> albums) = AlbumsPlayTarget;

  const factory PlayTarget.artist(String id, {Artist? artist}) =
      ArtistPlayTarget;

  const factory PlayTarget.playlist(String id) = PlaylistPlayTarget;

  static PlayTarget? fromId(String id) {
    if (id.startsWith("tr_")) return PlayTarget.song(id);
    if (id.startsWith("al_")) return PlayTarget.album(id);
    if (id.startsWith("ar_")) return PlayTarget.artist(id);
    if (id.startsWith("pl_")) return PlayTarget.playlist(id);
    return null;
  }
}

final class SongsPlayTarget extends PlayTarget {
  final Iterable<Song> songs;

  const SongsPlayTarget(this.songs);
}

final class SongPlayTarget extends PlayTarget {
  final String id;

  const SongPlayTarget(this.id);
}

final class AlbumPlayTarget extends PlayTarget {
  final String id;
  final Album? album;

  const AlbumPlayTarget(this.id, {this.album});
}

final class AlbumsPlayTarget extends PlayTarget {
  final Iterable<Album> albums;

  const AlbumsPlayTarget(this.albums);
}

final class ArtistPlayTarget extends PlayTarget {
  final String id;
  final Artist? artist;

  const ArtistPlayTarget(this.id, {this.artist});
}

final class PlaylistPlayTarget extends PlayTarget {
  final String id;

  const PlaylistPlayTarget(this.id);
}

class EmptyPlayTargetException extends AppException {
  EmptyPlayTargetException() : super("target contains no songs");
}

class PlaybackActions {
  final PlaybackManager _playbackManager;
  final SubsonicRepository _subsonic;
  final PlaylistRepository _playlists;

  PlaybackActions({
    required this._playbackManager,
    required SubsonicRepository subsonicRepository,
    required PlaylistRepository playlistRepository,
  }) : _subsonic = subsonicRepository,
       _playlists = playlistRepository;

  Future<void> playSongs(
    Iterable<Song> songs, {
    int index = 0,
    bool shuffle = false,
    bool autoplay = true,
    bool waitUntilLoaded = false,
  }) async {
    if (autoplay) {
      _playbackManager.player.playOnNextMediaChange();
    }
    final loaded = waitUntilLoaded ? _mediaChange() : null;
    if (shuffle) {
      await _playbackManager.queue.replace(List.of(songs)..shuffle());
    } else {
      await _playbackManager.queue.replace(songs, index);
    }
    await loaded;
  }

  // The player receives the new current song asynchronously after the queue was replaced.
  Future<void> _mediaChange() =>
      _playbackManager.player.nextMediaChange().timeout(
        _mediaChangeTimeout,
        onTimeout: () => Log.warn("player did not load the new queue in time"),
      );

  static const Duration _mediaChangeTimeout = Duration(seconds: 10);

  Future<void> enqueueSongs(Iterable<Song> songs, {required bool priority}) {
    return _playbackManager.queue.addAll(songs, priority);
  }

  Future<Result<void>> play(
    PlayTarget target, {
    int index = 0,
    String? songId,
    bool shuffle = false,
    bool shuffleReleases = false,
    bool autoplay = true,
    bool waitUntilLoaded = false,
  }) async {
    Future<void> songsLoaded(List<Song> songs, bool firstBatch) async {
      if (firstBatch) {
        if (autoplay) {
          _playbackManager.player.playOnNextMediaChange();
        }
        final loaded = waitUntilLoaded ? _mediaChange() : null;
        await _playbackManager.queue.replace(songs);
        await loaded;
        return;
      }
      await _playbackManager.queue.addAll(songs, false);
    }

    switch (target) {
      case ArtistPlayTarget():
        final artist = await _resolveArtist(target);
        switch (artist) {
          case Err():
            return Result.error(artist.error);
          case Ok():
        }
        return _subsonic.incrementallyLoadArtistSongs(
          artist.value,
          songsLoaded,
          shuffleReleases: shuffleReleases,
          shuffleSongs: shuffle,
        );
      case AlbumsPlayTarget():
        return _subsonic.incrementallyLoadSongs(
          target.albums,
          songsLoaded,
          shuffleAlbums: shuffleReleases,
          shuffleSongs: shuffle,
        );
      default:
    }

    final songs = await _resolveSongs(target);
    switch (songs) {
      case Err():
        return Result.error(songs.error);
      case Ok():
    }
    if (songs.value.isEmpty) {
      return Result.error(EmptyPlayTargetException());
    }
    await playSongs(
      songs.value,
      index: resolveStartIndex(songs.value, index, songId),
      shuffle: shuffle,
      autoplay: autoplay,
      waitUntilLoaded: waitUntilLoaded,
    );
    return const Result.ok(null);
  }

  Future<Result<void>> enqueue(
    PlayTarget target, {
    required bool priority,
  }) async {
    Future<void> songsLoaded(List<Song> songs, bool firstBatch) =>
        _playbackManager.queue.addAll(songs, priority);

    switch (target) {
      case ArtistPlayTarget():
        final artist = await _resolveArtist(target);
        switch (artist) {
          case Err():
            return Result.error(artist.error);
          case Ok():
        }
        return _subsonic.incrementallyLoadArtistSongs(
          artist.value,
          songsLoaded,
        );
      case AlbumsPlayTarget():
        return _subsonic.incrementallyLoadSongs(target.albums, songsLoaded);
      default:
    }

    final songs = await _resolveSongs(target);
    switch (songs) {
      case Err():
        return Result.error(songs.error);
      case Ok():
    }
    await enqueueSongs(songs.value, priority: priority);
    return const Result.ok(null);
  }

  static int resolveStartIndex(List<Song> songs, int index, String? songId) {
    final validIndex = index >= 0 && index < songs.length;
    if (songId == null) {
      return validIndex ? index : 0;
    }
    if (validIndex && songs[index].id == songId) {
      return index;
    }
    final i = songs.indexWhere((s) => s.id == songId);
    return i >= 0 ? i : 0;
  }

  Future<Result<Artist>> _resolveArtist(ArtistPlayTarget target) async {
    if (target.artist != null) return Result.ok(target.artist!);
    return _subsonic.getArtist(target.id);
  }

  Future<Result<List<Song>>> _resolveSongs(PlayTarget target) async {
    switch (target) {
      case SongsPlayTarget():
        return Result.ok(target.songs.toList());
      case SongPlayTarget():
        final result = await _subsonic.getSong(target.id);
        switch (result) {
          case Err():
            return Result.error(result.error);
          case Ok():
            return Result.ok([result.value]);
        }
      case AlbumPlayTarget():
        if (target.album != null) {
          return _subsonic.getAlbumSongs(target.album!);
        }
        final result = await _subsonic.getAlbum(target.id);
        switch (result) {
          case Err():
            return Result.error(result.error);
          case Ok():
            return Result.ok(result.value.songs ?? []);
        }
      case PlaylistPlayTarget():
        await _playlists.refresh(refreshIds: {target.id});
        final result = await _playlists.getPlaylist(target.id);
        switch (result) {
          case Err():
            return Result.error(result.error);
          case Ok():
        }
        if (result.value == null) {
          return Result.error(NotFoundException());
        }
        return Result.ok(result.value!.tracks);
      case AlbumsPlayTarget():
      case ArtistPlayTarget():
        throw UnsupportedError("resolved incrementally");
    }
  }
}
