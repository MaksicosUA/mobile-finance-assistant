import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/core/store/encrypted_store.dart';

/// The encrypted store on real files (ADR 0040). Every line in it is made up.
void main() {
  late Directory folder;
  late _Vault vault;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('mfa_store_');
    vault = _Vault();
  });

  tearDown(() => folder.deleteSync(recursive: true));

  File fileIn(Directory folder) => File('${folder.path}/store.db');

  Future<EncryptedStore> open({
    Directory? from,
    StoreKeyVault? keys,
    List<StoreMigration>? migrations,
    String? Function()? cipher,
  }) => EncryptedStore.open(
    file: fileIn(from ?? folder),
    keys: keys ?? vault,
    migrations: migrations ?? [_notes],
    cipherForTesting: cipher,
  );

  /// Everything SQLite left in [from], by file name.
  Map<String, String> bytesIn(Directory from) => {
    for (final entry in from.listSync().whereType<File>())
      entry.uri.pathSegments.last: base64Encode(entry.readAsBytesSync()),
  };

  void expectNowhere(Directory from, String text) {
    for (final entry in from.listSync().whereType<File>()) {
      final bytes = latin1.decode(entry.readAsBytesSync());
      expect(bytes, isNot(contains(text)), reason: entry.path);
      expect(bytes, isNot(startsWith('SQLite format 3')), reason: entry.path);
    }
  }

  Future<void> fill({int notes = 1, String text = 'secret-line'}) async {
    final store = await open();
    store.write((writer) {
      for (var index = 0; index < notes; index++) {
        writer.execute('INSERT INTO note(words) VALUES (?)', ['$text $index']);
      }
    });
    store.close();
  }

  /// What the disk holds when the app is killed inside a write.
  Future<Directory> killedInsideAWrite() async {
    await fill(notes: 3);
    final killed = Directory('${folder.path}/killed')..createSync();
    final store = await open();
    final before = fileIn(folder).lengthSync();
    try {
      store.write((writer) {
        writer.execute('DELETE FROM note');
        // More than SQLite keeps in memory, so half of it reaches the file.
        for (var index = 0; index < 6000; index++) {
          writer.execute('INSERT INTO note(words) VALUES (?)', ['x' * 1000]);
        }
        for (final file in folder.listSync().whereType<File>()) {
          file.copySync('${killed.path}/${file.uri.pathSegments.last}');
        }
        throw const _Stop();
      });
    } on _Stop {
      store.close();
    }
    expect(fileIn(killed).lengthSync(), greaterThan(before));
    expect(killed.listSync(), hasLength(2), reason: 'a journal beside it');
    return killed;
  }

  group('what is on the disk', () {
    test('a closed store shows nothing of what it holds', () async {
      await fill();

      expect(fileIn(folder).lengthSync(), greaterThan(0));
      expectNowhere(folder, 'secret-line');
      expectNowhere(folder, 'note');
    });

    test('nor does a store in the middle of a write', () async {
      await fill();
      final store = await open();

      store.write((writer) {
        writer.execute("UPDATE note SET words = 'other-secret'");
        expect(folder.listSync(), hasLength(2), reason: 'a journal beside it');
        expectNowhere(folder, 'secret-line');
        expectNowhere(folder, 'other-secret');
      });
      store.close();
    });

    test('a store killed inside a write shows nothing either', () async {
      final killed = await killedInsideAWrite();

      expectNowhere(killed, 'secret-line');
      expectNowhere(killed, 'xxxxxxxx');
    });
  });

  group('the key', () {
    test('is made once, of 32 bytes, and differs between phones', () async {
      final other = _Vault();
      final elsewhere = Directory('${folder.path}/elsewhere')..createSync();

      (await open()).close();
      (await open()).close();
      (await open(from: elsewhere, keys: other)).close();

      expect(vault.key, hasLength(32));
      expect(other.key, hasLength(32));
      expect(other.key, isNot(vault.key));
      expect(vault.writes, 1);
    });

    test('that is another one is refused and the file stays', () async {
      await fill();
      final before = bytesIn(folder);

      await expectLater(
        open(keys: _Vault(_otherKey)),
        _failsWith(StoreFailureKind.cannotUnlock),
      );

      expect(bytesIn(folder), before);
    });

    test('that is lost is not replaced', () async {
      await fill();
      final before = bytesIn(folder);
      final empty = _Vault();

      await expectLater(
        open(keys: empty),
        _failsWith(StoreFailureKind.keyMissing),
      );

      expect(empty.writes, 0);
      expect(bytesIn(folder), before);
    });

    test('without a file makes a new store with the same key', () async {
      await fill();
      final key = vault.key;
      fileIn(folder).deleteSync();

      final store = await open();

      expect(store.select('SELECT * FROM note'), isEmpty);
      expect(vault.key, key);
      expect(vault.writes, 1);
      store.close();
    });

    test('that cannot be kept means no store', () async {
      for (final broken in [
        _Vault()..readFails = true,
        _Vault()..writeFails = true,
        _Vault()..forgets = true,
        _Vault()..garbles = true,
        _Vault(Uint8List(31)),
        _Vault(Uint8List(0)),
      ]) {
        await expectLater(
          open(keys: broken),
          _failsWith(StoreFailureKind.keyUnavailable),
        );
        expect(folder.listSync(), isEmpty);
      }
    });
  });

  test('a library that does not encrypt gets no file', () async {
    for (final cipher in [null, '', 'none']) {
      final keys = _Vault();
      await expectLater(
        open(keys: keys, cipher: () => cipher),
        _failsWith(StoreFailureKind.noEncryption),
      );
      expect(folder.listSync(), isEmpty);
      expect(keys.writes, 0);
    }
  });

  group('a damaged file', () {
    Future<List<Map<String, Object?>>> readAll() async {
      final store = await open();
      try {
        return store.select('SELECT id, words FROM note ORDER BY id');
      } finally {
        store.close();
      }
    }

    test('is refused and never read wrongly, whichever page it is', () async {
      await fill(notes: 400);
      final right = await readAll();
      final sound = fileIn(folder).readAsBytesSync();
      expect(right, hasLength(400));
      expect(sound.length, greaterThan(5 * 4096));

      final offsets = [
        for (var page = 0; page < sound.length; page += 4096) page + 2000,
        sound.length - 1,
        30,
        0,
      ];
      for (final offset in offsets) {
        final damaged = Uint8List.fromList(sound)..[offset] ^= 1;
        fileIn(folder).writeAsBytesSync(damaged);
        await expectLater(
          readAll(),
          throwsA(
            isA<StoreFailure>().having(
              (failure) => failure.kind,
              'kind',
              isIn([StoreFailureKind.cannotUnlock, StoreFailureKind.damaged]),
            ),
          ),
          reason: 'byte $offset',
        );
        expect(fileIn(folder).readAsBytesSync(), damaged);
      }

      // The first bytes hold a few settings in the clear. Whatever happens to
      // them, what is read is either right or refused.
      for (var offset = 0; offset < 100; offset++) {
        fileIn(
          folder,
        ).writeAsBytesSync(Uint8List.fromList(sound)..[offset] ^= 0xFF);
        try {
          expect(await readAll(), right, reason: 'byte $offset');
        } on StoreFailure {
          continue;
        }
      }
    });

    test('cut in half is refused and left as it is', () async {
      await fill(notes: 400);
      final sound = fileIn(folder).readAsBytesSync();
      for (final length in [
        sound.length ~/ 2,
        sound.length ~/ 8192 * 4096,
        100,
      ]) {
        final cut = sound.sublist(0, length);
        fileIn(folder).writeAsBytesSync(cut);

        await expectLater(
          readAll(),
          throwsA(isA<StoreFailure>()),
          reason: '$length bytes',
        );
        expect(fileIn(folder).readAsBytesSync(), cut);
      }
    });
  });

  group('a write', () {
    late EncryptedStore store;

    setUp(() async {
      await fill();
      store = await open();
    });

    tearDown(() => store.close());

    List<Object?> words() => [
      for (final row in store.select('SELECT words FROM note ORDER BY id'))
        row['words'],
    ];

    test('is kept whole and gives back what it was asked for', () {
      final count = store.write((writer) {
        writer
          ..execute('INSERT INTO note(words) VALUES (?)', ['second'])
          ..execute('INSERT INTO note(words) VALUES (?)', ['third']);
        return writer.select('SELECT count(*) AS n FROM note').single['n'];
      });

      expect(count, 3);
      expect(words(), ['secret-line 0', 'second', 'third']);
    });

    test('that fails at its third step leaves none of the five', () {
      expect(
        () => store.write((writer) {
          for (var step = 1; step <= 5; step++) {
            if (step == 3) throw const _Stop();
            writer.execute('INSERT INTO note(words) VALUES (?)', [
              'step $step',
            ]);
          }
        }),
        throwsA(isA<_Stop>()),
      );

      expect(words(), ['secret-line 0']);
      store.write(
        (writer) => writer.execute("INSERT INTO note(words) VALUES ('after')"),
      );
      expect(words(), ['secret-line 0', 'after']);
    });

    test('the database refuses leaves nothing too', () {
      expect(
        () => store.write((writer) {
          writer
            ..execute("INSERT INTO note(words) VALUES ('kept?')")
            ..execute('INSERT INTO note(words) VALUES (?)', [null]);
        }),
        _failsWith(StoreFailureKind.refused),
      );

      expect(words(), ['secret-line 0']);
    });

    test('cannot be started inside another', () {
      expect(
        () => store.write((writer) {
          writer.execute("INSERT INTO note(words) VALUES ('outer')");
          store.write((inner) {});
        }),
        throwsStateError,
      );

      expect(words(), ['secret-line 0']);
    });

    test('that waits for something is refused', () {
      expect(
        () => store.write((writer) async {
          writer.execute("INSERT INTO note(words) VALUES ('before')");
          await null;
        }),
        throwsStateError,
      );

      expect(words(), ['secret-line 0']);
    });

    test('is over when it is over', () {
      late StoreWriter kept;
      store.write((writer) => kept = writer);

      expect(
        () => kept.execute("INSERT INTO note(words) VALUES ('late')"),
        throwsStateError,
      );
      expect(() => kept.select('SELECT 1'), throwsStateError);
      expect(words(), ['secret-line 0']);
    });

    test('is the only way to change anything', () {
      for (final sql in [
        "INSERT INTO note(words) VALUES ('sneaked')",
        'DELETE FROM note',
        "UPDATE note SET words = 'x' RETURNING id",
        'DROP TABLE note',
      ]) {
        expect(
          () => store.select(sql),
          throwsA(isA<StoreFailure>()),
          reason: sql,
        );
      }

      expect(words(), ['secret-line 0']);
    });

    test('that points at a row that is not there is refused', () async {
      store.close();
      store = await open(
        migrations: [
          _notes,
          (writer) => writer.execute(
            'CREATE TABLE mark(note_id INTEGER NOT NULL REFERENCES note(id)) '
            'STRICT',
          ),
        ],
      );

      expect(
        () => store.write(
          (writer) => writer.execute('INSERT INTO mark VALUES (999)'),
        ),
        _failsWith(StoreFailureKind.refused),
      );
      store.write((writer) => writer.execute('INSERT INTO mark VALUES (1)'));
      expect(store.select('SELECT * FROM mark'), hasLength(1));
    });

    test('takes text, whole numbers and nothing, and no double', () {
      const insert = 'INSERT INTO note(words) VALUES (?)';
      const num disguised = 0.5;
      for (final value in <Object?>[
        0.1,
        1.0,
        disguised,
        double.nan,
        [0.1],
        ['text'],
        DateTime.utc(2027),
        true,
        BigInt.one,
      ]) {
        expect(
          () => store.write((writer) => writer.execute(insert, [value])),
          throwsArgumentError,
          reason: '${value.runtimeType}',
        );
        expect(
          () => store.select('SELECT ?', [value]),
          throwsArgumentError,
          reason: '${value.runtimeType}',
        );
      }

      expect(store.select('SELECT ? AS a, ? AS b, ? AS c', ['x', 7, null]), [
        {'a': 'x', 'b': 7, 'c': null},
      ]);
      expect(words(), ['secret-line 0']);
    });

    test('and no sum made by the database', () {
      store.write((writer) {
        writer
          ..execute('DELETE FROM note')
          ..execute("INSERT INTO note(words) VALUES ('0.1'), ('0.2')");
        expect(
          () => writer.select('SELECT SUM(words) AS total FROM note'),
          throwsStateError,
        );
      });

      expect(
        () => store.select('SELECT SUM(words) AS total FROM note'),
        throwsStateError,
      );
      expect(store.select('SELECT count(*) AS n FROM note').single['n'], 2);
    });
  });

  group('the app was killed inside a write', () {
    test('and what was there before is whole', () async {
      final killed = await killedInsideAWrite();

      final store = await open(from: killed);

      expect(
        [
          for (final row in store.select('SELECT words FROM note'))
            row['words'],
        ],
        ['secret-line 0', 'secret-line 1', 'secret-line 2'],
      );
      store.close();
    });

    test('and another key touches nothing before the right one', () async {
      final killed = await killedInsideAWrite();
      final before = bytesIn(killed);

      await expectLater(
        open(from: killed, keys: _Vault(_otherKey)),
        _failsWith(StoreFailureKind.cannotUnlock),
      );

      expect(bytesIn(killed), before);
      final store = await open(from: killed);
      expect(store.select('SELECT * FROM note'), hasLength(3));
      store.close();
    });
  });

  group('the shape of the store', () {
    StoreMigration table(String name, List<String> log) => (writer) {
      log.add(name);
      writer.execute('CREATE TABLE $name(id INTEGER PRIMARY KEY) STRICT');
    };

    List<Object?> tables(EncryptedStore store) => [
      for (final row in store.select(
        "SELECT name FROM sqlite_schema WHERE type = 'table' ORDER BY name",
      ))
        row['name'],
    ];

    test('grows by the steps it has not seen, once each', () async {
      final log = <String>[];
      await fill();

      for (var opened = 0; opened < 2; opened++) {
        final store = await open(
          migrations: [_notes, table('second', log), table('third', log)],
        );
        expect(tables(store), ['note', 'second', 'third']);
        expect(store.select('SELECT * FROM note'), hasLength(1));
        store.close();
      }

      expect(log, ['second', 'third']);
    });

    test('stays at the last whole step when one fails', () async {
      final log = <String>[];
      await fill();

      await expectLater(
        open(
          migrations: [
            _notes,
            table('second', log),
            (writer) {
              table('third', log)(writer);
              writer.execute('CREATE TABLE note(id INTEGER) STRICT');
            },
          ],
        ),
        _failsWith(StoreFailureKind.failed),
      );
      final store = await open(migrations: [_notes, table('second', log)]);
      expect(tables(store), ['note', 'second']);
      expect(store.select('SELECT * FROM note'), hasLength(1));
      store.close();

      final repaired = await open(
        migrations: [_notes, table('second', log), table('third', log)],
      );
      expect(tables(repaired), ['note', 'second', 'third']);
      expect(log, ['second', 'third', 'third']);
      repaired.close();
    });

    test('of a newer app is refused and stays', () async {
      final log = <String>[];
      (await open(
        migrations: [_notes, table('second', log), table('third', log)],
      )).close();
      final before = bytesIn(folder);

      await expectLater(
        open(migrations: [_notes]),
        _failsWith(StoreFailureKind.newerVersion),
      );

      expect(bytesIn(folder), before);
    });
  });

  test('no refusal tells the key, the content or the place', () async {
    await fill();
    final store = await open();
    final told = <String>[];
    Future<void> collect(Object? Function() attempt) async {
      try {
        await Future.sync(attempt);
        fail('It was not refused.');
      } on TestFailure {
        rethrow;
      } on Object catch (error) {
        told.add('$error');
      }
    }

    await collect(() => store.select('SELECT nothing FROM secret_table'));
    await collect(
      () => store.write(
        (writer) => writer.execute(
          'INSERT INTO note(id, words) VALUES (1, ?)',
          ['secret-amount'],
        ),
      ),
    );
    await collect(() => store.select('SELECT ?', [12345.67]));
    await collect(
      () => store.write((writer) => throw store.select('SELEC secret')),
    );
    store.close();
    await collect(() => store.select('SELECT 1'));
    await collect(() => open(keys: _Vault(_otherKey)));
    await collect(() => open(keys: _Vault()));
    await collect(() => open(keys: _Vault()..readFails = true));
    await collect(() => open(migrations: []));
    await collect(() => open(cipher: () => null));

    expect(told, hasLength(10));
    final key = vault.key!;
    final hex = [
      for (final byte in key) byte.toRadixString(16).padLeft(2, '0'),
    ].join();
    for (final message in told) {
      for (final secret in [
        hex,
        hex.toUpperCase(),
        base64Encode(key),
        'secret',
        '12345',
        'raw:',
        folder.path,
      ]) {
        expect(message, isNot(contains(secret)));
      }
    }
  });
}

final _otherKey = Uint8List.fromList(List.generate(32, (index) => index));

void _notes(StoreWriter writer) => writer.execute(
  'CREATE TABLE note(id INTEGER PRIMARY KEY, words TEXT NOT NULL) STRICT',
);

Matcher _failsWith(StoreFailureKind kind) => throwsA(
  isA<StoreFailure>().having((failure) => failure.kind, 'kind', kind),
);

final class _Stop implements Exception {
  const _Stop();
}

/// The phone's own safe, and the ways it can let the app down.
final class _Vault implements StoreKeyVault {
  _Vault([this.key]);

  Uint8List? key;
  int writes = 0;
  bool readFails = false;
  bool writeFails = false;
  bool forgets = false;
  bool garbles = false;

  @override
  Future<Uint8List?> read() async {
    if (readFails) throw const FileSystemException('secret vault path');
    final stored = key;
    if (stored == null) return null;
    final copy = Uint8List.fromList(stored);
    if (garbles) copy[0] ^= 1;
    return copy;
  }

  @override
  Future<void> write(Uint8List value) async {
    writes++;
    if (writeFails) throw const FileSystemException('secret vault path');
    if (!forgets) key = Uint8List.fromList(value);
  }
}
