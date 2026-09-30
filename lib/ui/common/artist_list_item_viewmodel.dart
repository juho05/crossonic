/*
 * Copyright 2024-2026 Julian Hofmann (+ Crossonic contributors).
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/.
 */

import 'dart:async';

import 'package:crossonic/data/repositories/audio/playback_actions.dart';
import 'package:crossonic/data/repositories/subsonic/favorites_repository.dart';
import 'package:crossonic/data/repositories/subsonic/models/artist.dart';
import 'package:crossonic/data/repositories/subsonic/models/song.dart';
import 'package:crossonic/data/repositories/subsonic/subsonic_repository.dart';
import 'package:crossonic/utils/result.dart';
import 'package:material_ui/material_ui.dart';

class ArtistListItemViewModel extends ChangeNotifier {
  final FavoritesRepository _favorites;
  final SubsonicRepository _subsonic;
  final PlaybackActions _playbackActions;

  final Artist artist;

  bool _favorite = false;

  bool get favorite => _favorite;

  ArtistListItemViewModel({
    required FavoritesRepository favoritesRepository,
    required SubsonicRepository subsonicRepository,
    required this._playbackActions,
    required this.artist,
  }) : _favorites = favoritesRepository,
       _subsonic = subsonicRepository {
    _favorites.addListener(_updateFavoriteStatus);
    _updateFavoriteStatus();
  }

  Future<Result<void>> toggleFavorite() async {
    _favorite = !favorite;
    notifyListeners();
    final result = await _favorites.setFavorite(
      FavoriteType.artist,
      artist.id,
      favorite,
    );
    if (result is Err) {
      _favorite = !favorite;
      notifyListeners();
    }
    return result;
  }

  void _updateFavoriteStatus() {
    final favorite = _favorites.isFavorite(FavoriteType.artist, artist.id);
    if (favorite != _favorite) {
      _favorite = favorite;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _favorites.removeListener(_updateFavoriteStatus);
    super.dispose();
  }

  Future<Result<void>> onAddToQueue(bool priority) async {
    return _playbackActions.enqueue(
      PlayTarget.artist(artist.id, artist: artist),
      priority: priority,
    );
  }

  Future<Result<void>> play({
    bool shuffleAlbums = false,
    bool shuffleSongs = false,
  }) async {
    return _playbackActions.play(
      PlayTarget.artist(artist.id, artist: artist),
      shuffle: shuffleSongs,
      shuffleReleases: shuffleAlbums,
    );
  }

  Future<Result<List<Song>>> getSongs() async {
    final result = await _subsonic.getArtistSongs(artist);
    switch (result) {
      case Err():
        return Result.error(result.error);
      case Ok():
        return Result.ok(result.value.expand((l) => l).toList());
    }
  }
}
