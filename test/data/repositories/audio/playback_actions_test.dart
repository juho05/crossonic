import 'dart:async';

import 'package:crossonic/data/repositories/audio/playback_actions.dart';
import 'package:crossonic/data/repositories/audio/playback_manager.dart';
import 'package:crossonic/data/repositories/audio/player_manager.dart';
import 'package:crossonic/data/repositories/audio/queue/queue_manager.dart';
import 'package:crossonic/data/repositories/playlist/models/playlist.dart';
import 'package:crossonic/data/repositories/playlist/playlist_repository.dart';
import 'package:crossonic/data/repositories/subsonic/models/album.dart';
import 'package:crossonic/data/repositories/subsonic/models/artist.dart';
import 'package:crossonic/data/repositories/subsonic/models/song.dart';
import 'package:crossonic/data/repositories/subsonic/subsonic_repository.dart';
import 'package:crossonic/utils/exceptions.dart';
import 'package:crossonic/utils/result.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockSubsonicRepository extends Mock implements SubsonicRepository {}

class MockPlaylistRepository extends Mock implements PlaylistRepository {}

class MockPlaybackManager extends Mock implements PlaybackManager {}

class MockPlayerManager extends Mock implements PlayerManager {}

class MockQueueManager extends Mock implements QueueManager {}

Song makeSong(String id) => Song(
  id: id,
  coverId: 'c',
  title: 'T',
  displayArtist: 'A',
  artists: const [],
  album: null,
  genres: const [],
  duration: null,
  bpm: null,
  trackNr: null,
  discNr: null,
  trackGain: null,
  albumGain: null,
  fallbackGain: null,
  originalDate: null,
  releaseDate: null,
  contentType: null,
  sampleRate: null,
  bitDepth: null,
  bitRate: null,
);

Album makeAlbum({String id = 'al_1', List<Song>? songs}) => Album(
  id: id,
  name: 'Album $id',
  coverId: 'c',
  songs: songs,
  songCount: songs?.length ?? 0,
  displayArtist: 'A',
  artists: const [],
  discTitles: const {},
  releaseType: ReleaseType.album,
  releaseDate: null,
  originalDate: null,
  version: null,
  musicBrainzId: null,
);

Artist makeArtist({String id = 'ar_1', List<Album>? albums}) => Artist(
  id: id,
  name: 'Artist $id',
  coverId: 'c',
  albums: albums,
  albumCount: albums?.length,
  genres: const [],
);

Playlist makePlaylist(String id) => Playlist(
  id: id,
  name: 'Playlist',
  comment: null,
  created: DateTime(2026),
  changed: DateTime(2026),
  duration: Duration.zero,
  songCount: 0,
  coverId: null,
  download: false,
);

void main() {
  setUpAll(() {
    registerFallbackValue(const <Song>[]);
    registerFallbackValue(makeArtist());
    registerFallbackValue(makeAlbum());
  });

  late MockSubsonicRepository subsonic;
  late MockPlaylistRepository playlists;
  late MockPlaybackManager playback;
  late MockPlayerManager player;
  late MockQueueManager queue;
  late PlaybackActions actions;

  final songs = [makeSong('tr_a'), makeSong('tr_b'), makeSong('tr_c')];

  setUp(() {
    subsonic = MockSubsonicRepository();
    playlists = MockPlaylistRepository();
    playback = MockPlaybackManager();
    player = MockPlayerManager();
    queue = MockQueueManager();

    when(() => playback.player).thenReturn(player);
    when(() => playback.queue).thenReturn(queue);
    when(() => player.playOnNextMediaChange()).thenReturn(null);
    when(() => queue.replace(any(), any())).thenAnswer((_) async {});
    when(() => queue.addAll(any(), any())).thenAnswer((_) async {});

    actions = PlaybackActions(
      playbackManager: playback,
      subsonicRepository: subsonic,
      playlistRepository: playlists,
    );
  });

  group('PlayTarget.fromId', () {
    test('resolves by prefix', () {
      expect(PlayTarget.fromId('tr_x'), isA<SongPlayTarget>());
      expect(PlayTarget.fromId('al_x'), isA<AlbumPlayTarget>());
      expect(PlayTarget.fromId('ar_x'), isA<ArtistPlayTarget>());
      expect(PlayTarget.fromId('pl_x'), isA<PlaylistPlayTarget>());
    });

    test('returns null for unknown prefixes', () {
      expect(PlayTarget.fromId('xx_x'), isNull);
      expect(PlayTarget.fromId(''), isNull);
    });
  });

  group('resolveStartIndex', () {
    test('keeps index without songId', () {
      expect(PlaybackActions.resolveStartIndex(songs, 2, null), 2);
    });

    test('falls back to 0 for an out of range index', () {
      expect(PlaybackActions.resolveStartIndex(songs, 5, null), 0);
      expect(PlaybackActions.resolveStartIndex(songs, -1, null), 0);
    });

    test('keeps index when songId matches', () {
      expect(PlaybackActions.resolveStartIndex(songs, 1, 'tr_b'), 1);
    });

    test('uses first occurrence of songId when index does not match', () {
      final list = [...songs, makeSong('tr_a')];
      expect(PlaybackActions.resolveStartIndex(list, 2, 'tr_a'), 0);
      expect(PlaybackActions.resolveStartIndex(list, 9, 'tr_c'), 2);
    });

    test('falls back to 0 when songId is missing', () {
      expect(PlaybackActions.resolveStartIndex(songs, 2, 'tr_x'), 0);
    });
  });

  group('playSongs', () {
    test(
      'autoplay enables playOnNextMediaChange and replaces at index',
      () async {
        await actions.playSongs(songs, index: 1);
        verify(() => player.playOnNextMediaChange()).called(1);
        verify(() => queue.replace(songs, 1)).called(1);
      },
    );

    test('autoplay false only replaces the queue', () async {
      await actions.playSongs(songs, autoplay: false);
      verifyNever(() => player.playOnNextMediaChange());
      verify(() => queue.replace(songs, 0)).called(1);
    });

    test('waitUntilLoaded completes after the player loaded', () async {
      final loaded = Completer<void>();
      when(() => player.nextMediaChange()).thenAnswer((_) => loaded.future);
      var done = false;
      final future = actions
          .playSongs(songs, autoplay: false, waitUntilLoaded: true)
          .then((_) => done = true);
      await pumpEventQueue();
      verify(() => queue.replace(songs, 0)).called(1);
      expect(done, isFalse);

      loaded.complete();
      await future;
      expect(done, isTrue);
    });

    test('shuffle replaces with a shuffled copy', () async {
      await actions.playSongs(songs, index: 2, shuffle: true);
      final replaced =
          verify(() => queue.replace(captureAny(), 0)).captured.single
              as List<Song>;
      expect(replaced, unorderedEquals(songs));
      expect(replaced, isNot(same(songs)));
    });
  });

  group('play', () {
    test('album id: fetches album and resolves index with songId', () async {
      when(
        () => subsonic.getAlbum('al_1'),
      ).thenAnswer((_) async => Result.ok(makeAlbum(songs: songs)));

      final result = await actions.play(
        const PlayTarget.album('al_1'),
        index: 0,
        songId: 'tr_c',
      );

      expect(result, isA<Ok>());
      verify(() => player.playOnNextMediaChange()).called(1);
      verify(() => queue.replace(songs, 2)).called(1);
    });

    test('album model with songs does not fetch again', () async {
      final album = makeAlbum(songs: songs);
      when(
        () => subsonic.getAlbumSongs(album),
      ).thenAnswer((_) async => Result.ok(songs));

      await actions.play(PlayTarget.album(album.id, album: album), index: 1);

      verifyNever(() => subsonic.getAlbum(any()));
      verify(() => queue.replace(songs, 1)).called(1);
    });

    test('song id: plays the single song', () async {
      when(
        () => subsonic.getSong('tr_b'),
      ).thenAnswer((_) async => Result.ok(songs[1]));

      final result = await actions.play(
        const PlayTarget.song('tr_b'),
        autoplay: false,
      );

      expect(result, isA<Ok>());
      verifyNever(() => player.playOnNextMediaChange());
      verify(() => queue.replace([songs[1]], 0)).called(1);
    });

    test('playlist: refreshes before reading from the database', () async {
      when(
        () => playlists.refresh(refreshIds: {'pl_1'}),
      ).thenAnswer((_) async {});
      when(() => playlists.getPlaylist('pl_1')).thenAnswer(
        (_) async => Result.ok((playlist: makePlaylist('pl_1'), tracks: songs)),
      );

      final result = await actions.play(const PlayTarget.playlist('pl_1'));

      expect(result, isA<Ok>());
      verifyInOrder([
        () => playlists.refresh(refreshIds: {'pl_1'}),
        () => playlists.getPlaylist('pl_1'),
      ]);
      verify(() => queue.replace(songs, 0)).called(1);
    });

    test('playlist not found returns NotFoundException', () async {
      when(
        () => playlists.refresh(refreshIds: any(named: 'refreshIds')),
      ).thenAnswer((_) async {});
      when(
        () => playlists.getPlaylist('pl_x'),
      ).thenAnswer((_) async => const Result.ok(null));

      final result = await actions.play(const PlayTarget.playlist('pl_x'));

      expect((result as Err).error, isA<NotFoundException>());
      verifyNever(() => queue.replace(any(), any()));
    });

    test('empty target returns an error without touching the queue', () async {
      when(
        () => subsonic.getAlbum('al_1'),
      ).thenAnswer((_) async => Result.ok(makeAlbum(songs: const [])));

      final result = await actions.play(const PlayTarget.album('al_1'));

      expect((result as Err).error, isA<EmptyPlayTargetException>());
      verifyNever(() => player.playOnNextMediaChange());
      verifyNever(() => queue.replace(any(), any()));
    });

    test('fetch errors are returned', () async {
      when(
        () => subsonic.getAlbum('al_1'),
      ).thenAnswer((_) async => Result.error(ConnectionException()));

      final result = await actions.play(const PlayTarget.album('al_1'));

      expect((result as Err).error, isA<ConnectionException>());
    });

    test(
      'artist id: first batch replaces, later batches are appended',
      () async {
        final artist = makeArtist(albums: [makeAlbum()]);
        when(
          () => subsonic.getArtist('ar_1'),
        ).thenAnswer((_) async => Result.ok(artist));
        when(
          () => subsonic.incrementallyLoadArtistSongs(
            any(),
            any(),
            shuffleReleases: any(named: 'shuffleReleases'),
            shuffleSongs: any(named: 'shuffleSongs'),
          ),
        ).thenAnswer((invocation) async {
          final cb =
              invocation.positionalArguments[1]
                  as Future<void> Function(List<Song>, bool);
          await cb([songs[0]], true);
          await cb([songs[1], songs[2]], false);
          return const Result.ok(null);
        });

        final result = await actions.play(
          const PlayTarget.artist('ar_1'),
          shuffle: true,
          autoplay: false,
        );

        expect(result, isA<Ok>());
        verify(
          () => subsonic.incrementallyLoadArtistSongs(
            artist,
            any(),
            shuffleReleases: false,
            shuffleSongs: true,
          ),
        ).called(1);
        verifyNever(() => player.playOnNextMediaChange());
        verifyInOrder([
          () => queue.replace([songs[0]], 0),
          () => queue.addAll([songs[1], songs[2]], false),
        ]);
      },
    );
  });

  group('enqueue', () {
    test('album id: adds all songs with priority', () async {
      when(
        () => subsonic.getAlbum('al_1'),
      ).thenAnswer((_) async => Result.ok(makeAlbum(songs: songs)));

      final result = await actions.enqueue(
        const PlayTarget.album('al_1'),
        priority: true,
      );

      expect(result, isA<Ok>());
      verify(() => queue.addAll(songs, true)).called(1);
      verifyNever(() => queue.replace(any(), any()));
    });

    test('artist model: every batch is appended', () async {
      final artist = makeArtist(albums: [makeAlbum()]);
      when(
        () => subsonic.incrementallyLoadArtistSongs(
          any(),
          any(),
          shuffleReleases: any(named: 'shuffleReleases'),
          shuffleSongs: any(named: 'shuffleSongs'),
        ),
      ).thenAnswer((invocation) async {
        final cb =
            invocation.positionalArguments[1]
                as Future<void> Function(List<Song>, bool);
        await cb([songs[0]], true);
        await cb([songs[1]], false);
        return const Result.ok(null);
      });

      await actions.enqueue(
        PlayTarget.artist(artist.id, artist: artist),
        priority: false,
      );

      verifyNever(() => subsonic.getArtist(any()));
      verify(() => queue.addAll([songs[0]], false)).called(1);
      verify(() => queue.addAll([songs[1]], false)).called(1);
    });
  });
}
