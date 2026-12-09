import 'package:crossonic/data/repositories/audio/queue/queue_manager.dart';
import 'package:crossonic/data/repositories/auth/auth_repository.dart';
import 'package:crossonic/data/repositories/keyvalue/key_value_repository.dart';
import 'package:crossonic/data/repositories/song/song_repository.dart';
import 'package:crossonic/data/repositories/subsonic/favorites_repository.dart';
import 'package:crossonic/data/repositories/subsonic/models/song.dart';
import 'package:crossonic/data/services/database/database.dart';
import 'package:crossonic/data/services/opensubsonic/subsonic_service.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockAuthRepository extends Mock implements AuthRepository {}

class MockSubsonicService extends Mock implements SubsonicService {}

Song makeSong(String id, String title) => Song(
  id: id,
  coverId: 'cover-$id',
  title: title,
  displayArtist: 'Test Artist',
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

void main() {
  late Database database;
  late MockAuthRepository auth;
  late FavoritesRepository favorites;
  late QueueManager queue;

  Future<void> seedSong(Song song) async {
    await database.managers.songTable.create(
      (o) => o(
        id: song.id,
        coverId: song.coverId,
        title: song.title,
        displayArtist: song.displayArtist,
        updated: DateTime.now(),
      ),
    );
  }

  setUp(() async {
    database = Database(NativeDatabase.memory());
    auth = MockAuthRepository();
    favorites = FavoritesRepository(
      auth: auth,
      subsonic: MockSubsonicService(),
      database: database,
    );
    queue = QueueManager(
      db: database,
      songRepo: SongRepository(db: database, favorites: favorites),
      keyValue: KeyValueRepository(database: database),
    );

    await seedSong(makeSong('song-a', 'Song A'));
    await seedSong(makeSong('song-b', 'Song B'));
    await seedSong(makeSong('song-c', 'Song C'));
    await queue.init();
  });

  tearDown(() async {
    queue.dispose();
    favorites.dispose();
    await database.close();
  });

  test('archives the previous Default queue before replacing it', () async {
    await queue.replace([
      makeSong('song-a', 'Song A'),
      makeSong('song-b', 'Song B'),
    ], 1);
    await queue.setLoop(true);

    await queue.replace([makeSong('song-c', 'Song C')]);

    final queues = await queue.getQueues();
    final archived = queues.singleWhere((item) => !item.isDefault);

    expect(archived.name, matches(RegExp(r'^\d{2}\.\d{2} \d{2}:\d{2}$')));
    expect(archived.songCount, 2);
    expect(archived.currentIndex, 1);

    await queue.switchQueue(archived.id);
    expect((await queue.getRegularSongs()).map((song) => song.id), [
      'song-a',
      'song-b',
    ]);
    expect(queue.currentIndex, 1);
    expect(queue.looping.value, isTrue);

    await queue.switchQueue('crossonic_default');
    expect((await queue.getRegularSongs()).map((song) => song.id), ['song-c']);
  });

  test('archives Default when replacing from a saved queue', () async {
    await queue.replace([
      makeSong('song-a', 'Song A'),
      makeSong('song-b', 'Song B'),
    ], 1);
    final saved = await queue.createNewQueue('Saved queue');

    await queue.replace([makeSong('song-c', 'Song C')]);

    final queues = await queue.getQueues();
    expect(queues.where((item) => !item.isDefault), hasLength(2));
    expect(queues.any((item) => item.id == saved.id), isTrue);

    await queue.switchQueue(saved.id);
    expect((await queue.getRegularSongs()).map((song) => song.id), [
      'song-a',
      'song-b',
    ]);
    expect(queue.currentIndex, 1);
  });

  test('does not create an archive when Default is empty', () async {
    await queue.replace([makeSong('song-c', 'Song C')]);

    final queues = await queue.getQueues();

    expect(queues, hasLength(1));
    expect(queues.single.isDefault, isTrue);
  });
}
