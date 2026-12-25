import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/core/store/encrypted_store.dart';
import 'package:mobile_finance_assistant/core/store/store_key_vault.dart';

const Timeout limit = Timeout(Duration(seconds: 20));

/// A well-behaved key vault in memory. It counts every attempt to write.
class MemoryVault implements StoreKeyVault {
  MemoryVault([Uint8List? key])
    : key = key == null ? null : Uint8List.fromList(key);

  Uint8List? key;
  int writes = 0;

  @override
  Future<Uint8List?> read() async {
    final Uint8List? stored = key;
    return stored == null ? null : Uint8List.fromList(stored);
  }

  @override
  Future<void> write(Uint8List key) async {
    writes++;
    if (this.key != null) {
      throw StateError('a key is already stored');
    }
    this.key = Uint8List.fromList(key);
  }
}

/// A key vault whose behaviour is given by the test.
class ScriptedVault implements StoreKeyVault {
  ScriptedVault({required this.onRead, required this.onWrite});

  final Future<Uint8List?> Function() onRead;
  final Future<void> Function(Uint8List key) onWrite;
  int writes = 0;

  @override
  Future<Uint8List?> read() => onRead();

  @override
  Future<void> write(Uint8List key) {
    writes++;
    return onWrite(key);
  }
}

class NoEncryptionEngine extends StoreEngine {
  const NoEncryptionEngine();

  @override
  bool hasEncryption() => false;
}

class PlannedError implements Exception {}

const StoreStep notesStep = StoreStep(<String>[
  'CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT) STRICT',
]);
const List<StoreStep> notesOnly = <StoreStep>[notesStep];
const String allNotes = 'SELECT id, body FROM notes ORDER BY id';
const String addNote = 'INSERT INTO notes (id, body) VALUES (?, ?)';

const List<String> forbiddenStatements = <String>[
  'BEGIN',
  'BEGIN IMMEDIATE',
  'COMMIT',
  'END',
  'ROLLBACK',
  'SAVEPOINT a',
  'RELEASE a',
  'PRAGMA user_version',
  'PRAGMA user_version = 9',
  "ATTACH DATABASE ':memory:' AS other",
  'DETACH DATABASE other',
  'VACUUM',
];

final Uint8List keyA = Uint8List.fromList(
  List<int>.generate(32, (int i) => (i * 37 + 11) & 0xFF),
);
final Uint8List keyB = Uint8List.fromList(
  List<int>.generate(32, (int i) => (i * 53 + 200) & 0xFF),
);

Matcher problemIs(StoreProblem problem) => isA<StoreException>().having(
  (StoreException e) => e.problem,
  'problem',
  problem,
);

Matcher refusedWith(StoreProblem problem) => throwsA(problemIs(problem));

/// True when [needle] occurs in [haystack].
bool containsBytes(Uint8List haystack, List<int> needle) {
  final int last = haystack.length - needle.length;
  final int first = needle.first;
  for (int i = 0; i <= last; i++) {
    if (haystack[i] != first) {
      continue;
    }
    int j = 1;
    while (j < needle.length && haystack[i + j] == needle[j]) {
      j++;
    }
    if (j == needle.length) {
      return true;
    }
  }
  return false;
}

String hexOf(List<int> bytes) =>
    bytes.map((int b) => b.toRadixString(16).padLeft(2, '0')).join();

List<int> utf16Of(String text) => <int>[
  for (final int unit in text.codeUnits) ...<int>[unit & 0xFF, unit >> 8],
];

/// Everything that must never be seen in the files, by a readable label.
Map<String, List<int>> needlesFor(List<String> texts, Uint8List key) =>
    <String, List<int>>{
      for (final String text in texts) ...<String, List<int>>{
        'utf8 $text': utf8.encode(text),
        'utf16 $text': utf16Of(text),
      },
      'raw key': key,
      'hex key': utf8.encode(hexOf(key)),
      'upper hex key': utf8.encode(hexOf(key).toUpperCase()),
      'base64 key': utf8.encode(base64Encode(key)),
    };

/// Labels of the needles found in any file under [folder].
List<String> leaksIn(Directory folder, Map<String, List<int>> needles) {
  final List<String> found = <String>[];
  for (final File file in folder.listSync(recursive: true).whereType<File>()) {
    final Uint8List bytes = file.readAsBytesSync();
    needles.forEach((String label, List<int> needle) {
      if (containsBytes(bytes, needle)) {
        found.add('$label in ${file.path}');
      }
    });
  }
  return found;
}

List<String> filesIn(Directory folder) => folder.existsSync()
    ? folder
          .listSync(recursive: true)
          .whereType<File>()
          .map((File f) => f.path)
          .toList()
    : <String>[];

void copyFolder(Directory from, Directory to) {
  to.createSync(recursive: true);
  for (final File file in from.listSync().whereType<File>()) {
    file.copySync('${to.path}/${file.uri.pathSegments.last}');
  }
}

void main() {
  late Directory root;
  late Directory home;
  late File base;
  final List<EncryptedStore> opened = <EncryptedStore>[];

  setUp(() {
    root = Directory.systemTemp.createTempSync('encrypted_store_test_');
    home = Directory('${root.path}/home')..createSync();
    base = File('${home.path}/store.db');
  });

  tearDown(() {
    for (final EncryptedStore store in opened) {
      store.close();
    }
    opened.clear();
    if (root.existsSync()) {
      root.deleteSync(recursive: true);
    }
  });

  Future<EncryptedStore> openStore(
    StoreKeyVault keys, {
    File? file,
    List<StoreStep> steps = notesOnly,
    StoreEngine engine = const StoreEngine(),
  }) async {
    final EncryptedStore store = await EncryptedStore.open(
      file: file ?? base,
      keys: keys,
      steps: steps,
      engine: engine,
    );
    opened.add(store);
    return store;
  }

  /// Opening must fail with a StoreException, which is returned.
  Future<StoreException> refusal(
    StoreKeyVault keys, {
    File? file,
    List<StoreStep> steps = notesOnly,
    StoreEngine engine = const StoreEngine(),
  }) async {
    Object? thrown;
    try {
      await openStore(keys, file: file, steps: steps, engine: engine);
    } catch (e) {
      thrown = e;
    }
    expect(thrown, isA<StoreException>());
    return thrown! as StoreException;
  }

  /// Creates a closed base with two notes and returns its bytes.
  Future<Uint8List> seedBase({Uint8List? key}) async {
    final EncryptedStore store = await openStore(MemoryVault(key ?? keyA));
    store.execute(addNote, <Object?>[1, 'first']);
    store.execute(addNote, <Object?>[2, 'second']);
    store.close();
    return base.readAsBytesSync();
  }

  const List<Map<String, Object?>> seededNotes = <Map<String, Object?>>[
    <String, Object?>{'id': 1, 'body': 'first'},
    <String, Object?>{'id': 2, 'body': 'second'},
  ];

  /// A closed base of many pages. Returns its bytes and fills [rows].
  Future<Uint8List> seedLargeBase(List<Map<String, Object?>> rows) async {
    final EncryptedStore store = await openStore(MemoryVault(keyA));
    store.write<void>(() {
      for (int i = 1; i <= 120; i++) {
        final String body = 'row $i;' * 60;
        store.execute(addNote, <Object?>[i, body]);
        rows.add(<String, Object?>{'id': i, 'body': body});
      }
    });
    store.close();
    return base.readAsBytesSync();
  }

  int damagedCount = 0;

  /// Puts [bytes] into a fresh folder, opens and reads everything. The answer
  /// is either the refusal `unreadable` with an untouched file (true) or
  /// exactly the original rows (false).
  Future<bool> damageIsRefused(
    Uint8List bytes,
    List<Map<String, Object?>> original,
    String reason,
  ) async {
    damagedCount++;
    final File file = File('${root.path}/damaged$damagedCount/store.db')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes, flush: true);
    final MemoryVault vault = MemoryVault(keyA);
    EncryptedStore? store;
    List<Map<String, Object?>>? rows;
    Object? error;
    try {
      store = await openStore(vault, file: file);
      rows = store.select(allNotes);
    } catch (e) {
      error = e;
    }
    store?.close();
    expect(vault.writes, 0, reason: reason);
    expect(vault.key, keyA, reason: reason);
    if (error == null) {
      expect(rows, original, reason: reason);
      return false;
    }
    expect(error, problemIs(StoreProblem.unreadable), reason: reason);
    expect(file.readAsBytesSync(), bytes, reason: reason);
    return true;
  }

  group('encryption of the files', () {
    test('H-01 text, names and key are not found in the files', () async {
      const String latin = 'otter-lantern-5521';
      const String cyrillic = 'синий-кит-7731';
      final MemoryVault vault = MemoryVault();
      final EncryptedStore store = await openStore(
        vault,
        steps: const <StoreStep>[
          StoreStep(<String>[
            'CREATE TABLE zebra_ledger (walrus_amount TEXT, badger_blob BLOB)',
          ]),
        ],
      );
      store.execute(
        'INSERT INTO zebra_ledger (walrus_amount, badger_blob) VALUES (?, ?)',
        <Object?>[latin, Uint8List.fromList(utf8.encode('blob-ferret-9043'))],
      );
      store.execute(
        'INSERT INTO zebra_ledger (walrus_amount) VALUES (?)',
        <Object?>[cyrillic],
      );
      final Map<String, List<int>> needles = needlesFor(const <String>[
        latin,
        cyrillic,
        'blob-ferret-9043',
        'zebra_ledger',
        'walrus_amount',
        'badger_blob',
      ], vault.key!);
      // The search itself works.
      expect(
        containsBytes(
          Uint8List.fromList(utf8.encode('xx otter-lantern-5521 yy')),
          needles['utf8 $latin']!,
        ),
        isTrue,
      );
      expect(filesIn(home), isNotEmpty);
      expect(leaksIn(home, needles), isEmpty);
      store.close();
      expect(base.existsSync(), isTrue);
      expect(leaksIn(home, needles), isEmpty);
    }, timeout: limit);

    test('H-02 nothing is found in the middle of a large write', () async {
      const String marker = 'pelican-harbor-8812';
      const String oldMarker = 'heron-meadow-3307';
      final MemoryVault vault = MemoryVault();
      final EncryptedStore store = await openStore(
        vault,
        steps: const <StoreStep>[
          StoreStep(<String>[
            'CREATE TABLE zebra_ledger '
                '(id INTEGER PRIMARY KEY, walrus_amount TEXT)',
          ]),
        ],
      );
      store.execute('INSERT INTO zebra_ledger VALUES (?, ?)', <Object?>[
        0,
        oldMarker * 100,
      ]);
      final Map<String, List<int>> needles = needlesFor(const <String>[
        marker,
        oldMarker,
        'zebra_ledger',
        'walrus_amount',
      ], vault.key!);
      final String body = marker * 105;
      List<String>? leaks;
      store.write<void>(() {
        store.execute(
          'UPDATE zebra_ledger SET walrus_amount = ? WHERE id = 0',
          <Object?>[body],
        );
        for (int i = 1; i <= 1500; i++) {
          store.execute('INSERT INTO zebra_ledger VALUES (?, ?)', <Object?>[
            i,
            body,
          ]);
        }
        leaks = leaksIn(home, needles);
      });
      expect(leaks, isEmpty);
    }, timeout: limit);

    test('H-03 leftovers of a failed creation reveal nothing', () async {
      const String marker = 'puffin-orchard-6194';
      final MemoryVault vault = MemoryVault(keyA);
      final StoreException error = await refusal(
        vault,
        steps: const <StoreStep>[
          StoreStep(<String>[
            'CREATE TABLE zebra_ledger (walrus_amount TEXT)',
            "INSERT INTO zebra_ledger VALUES ('puffin-orchard-6194')",
          ]),
          StoreStep(<String>['INSERT INTO missing_table VALUES (1)']),
        ],
      );
      expect(error.problem, StoreProblem.stepFailed);
      expect(
        leaksIn(
          home,
          needlesFor(const <String>[
            marker,
            'zebra_ledger',
            'walrus_amount',
          ], keyA),
        ),
        isEmpty,
      );
    }, timeout: limit);
  });

  group('the key', () {
    test('H-04 every new base gets its own key of 32 bytes', () async {
      final Set<String> seen = <String>{};
      for (int i = 0; i < 4; i++) {
        final MemoryVault vault = MemoryVault();
        final EncryptedStore store = await openStore(
          vault,
          file: File('${root.path}/base$i/store.db'),
        );
        store.close();
        expect(vault.writes, 1);
        expect(vault.key, hasLength(32));
        expect(vault.key!.toSet().length, greaterThan(1));
        seen.add(hexOf(vault.key!));
      }
      expect(seen, hasLength(4));
    }, timeout: limit);

    test('H-05 the key is saved and read back before any file', () async {
      Uint8List? stored;
      final List<String> events = <String>[];
      final List<String> filesSeen = <String>[];
      bool readBack = false;
      final ScriptedVault vault = ScriptedVault(
        onRead: () async {
          events.add('read');
          // Reads after the first reading back are not restricted.
          if (!readBack) {
            filesSeen.addAll(filesIn(home));
          }
          final Uint8List? key = stored;
          readBack = readBack || key != null;
          return key == null ? null : Uint8List.fromList(key);
        },
        onWrite: (Uint8List key) async {
          events.add('write');
          filesSeen.addAll(filesIn(home));
          stored = Uint8List.fromList(key);
        },
      );
      await openStore(vault);
      expect(events.where((String e) => e == 'write'), hasLength(1));
      expect(readBack, isTrue);
      expect(filesSeen, isEmpty);
      expect(base.existsSync(), isTrue);
    }, timeout: limit);

    test('H-06 opening again never writes a key', () async {
      final MemoryVault vault = MemoryVault();
      (await openStore(vault)).close();
      final Uint8List first = Uint8List.fromList(vault.key!);
      for (int i = 0; i < 3; i++) {
        (await openStore(vault)).close();
      }
      expect(vault.writes, 1);
      expect(vault.key, first);
    }, timeout: limit);

    test('H-07 a lost key is refused and the file stays', () async {
      final Uint8List before = await seedBase();
      final MemoryVault empty = MemoryVault();
      final StoreException error = await refusal(empty);
      expect(error.problem, StoreProblem.keyLost);
      expect(base.readAsBytesSync(), before);
      expect(empty.writes, 0);
      expect(empty.key, isNull);
      // The base is still good once the key is back.
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      expect(store.select(allNotes), seededNotes);
    }, timeout: limit);

    test('H-08 a wrong key is refused and the file stays', () async {
      final Uint8List before = await seedBase();
      final Uint8List nearly = Uint8List.fromList(keyA);
      nearly[31] ^= 1;
      for (final Uint8List wrong in <Uint8List>[keyB, nearly, Uint8List(32)]) {
        final MemoryVault vault = MemoryVault(wrong);
        final StoreException error = await refusal(vault);
        expect(error.problem, StoreProblem.unreadable);
        expect(base.readAsBytesSync(), before);
        expect(vault.writes, 0);
        expect(vault.key, wrong);
      }
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      expect(store.select(allNotes), seededNotes);
    }, timeout: limit);

    test('H-09 a key without a file gives a new base with that key', () async {
      final MemoryVault vault = MemoryVault(keyA);
      final EncryptedStore store = await openStore(vault);
      expect(store.select(allNotes), isEmpty);
      store.execute(addNote, <Object?>[1, 'first']);
      store.close();
      expect(vault.writes, 0);
      expect(vault.key, keyA);
      // The file really uses this key: another one does not open it.
      expect(
        (await refusal(MemoryVault(keyB))).problem,
        StoreProblem.unreadable,
      );
      final EncryptedStore again = await openStore(MemoryVault(keyA));
      expect(again.select(allNotes), <Map<String, Object?>>[
        <String, Object?>{'id': 1, 'body': 'first'},
      ]);
    }, timeout: limit);
  });

  group('a key vault that fails', () {
    final List<Object> failures = <Object>[
      Exception('vault is locked'),
      StateError('vault is broken'),
      const FormatException('vault content is strange'),
    ];

    test('H-10a a vault that cannot be read creates nothing', () async {
      for (final Object failure in failures) {
        final ScriptedVault vault = ScriptedVault(
          onRead: () async => throw failure,
          onWrite: (Uint8List key) async {},
        );
        final StoreException error = await refusal(vault);
        expect(error.problem, StoreProblem.keyUnavailable);
        expect(vault.writes, 0);
        expect(filesIn(home), isEmpty);
      }
    }, timeout: limit);

    test('H-10b a vault that cannot be read leaves the base alone', () async {
      final Uint8List before = await seedBase();
      for (final Object failure in failures) {
        final ScriptedVault vault = ScriptedVault(
          onRead: () async => throw failure,
          onWrite: (Uint8List key) async {},
        );
        final StoreException error = await refusal(vault);
        expect(error.problem, StoreProblem.keyUnavailable);
        expect(vault.writes, 0);
        expect(base.readAsBytesSync(), before);
      }
    }, timeout: limit);

    test('H-11 a vault that cannot save the key gives no file', () async {
      for (final Object failure in failures) {
        final ScriptedVault vault = ScriptedVault(
          onRead: () async => null,
          onWrite: (Uint8List key) async => throw failure,
        );
        final StoreException error = await refusal(vault);
        expect(error.problem, StoreProblem.keyUnavailable);
        expect(filesIn(home), isEmpty);
      }
    }, timeout: limit);

    test('H-12 a vault that forgets the key at once gives no file', () async {
      final ScriptedVault vault = ScriptedVault(
        onRead: () async => null,
        onWrite: (Uint8List key) async {},
      );
      final StoreException error = await refusal(vault);
      expect(error.problem, StoreProblem.keyUnavailable);
      expect(vault.writes, greaterThan(0));
      expect(filesIn(home), isEmpty);
    }, timeout: limit);

    test('H-13a a key of a wrong length leaves the base alone', () async {
      final Uint8List before = await seedBase();
      for (final int length in <int>[0, 1, 16, 31, 33, 64]) {
        final MemoryVault vault = MemoryVault(Uint8List(length));
        final StoreException error = await refusal(vault);
        expect(error.problem, StoreProblem.keyUnavailable, reason: '$length');
        expect(vault.writes, 0);
        expect(vault.key, hasLength(length));
        expect(base.readAsBytesSync(), before);
      }
    }, timeout: limit);

    test('H-13b a key of a wrong length creates no base', () async {
      for (final int length in <int>[0, 31, 33]) {
        final MemoryVault vault = MemoryVault(Uint8List(length));
        final StoreException error = await refusal(vault);
        expect(error.problem, StoreProblem.keyUnavailable, reason: '$length');
        expect(vault.writes, 0);
        expect(filesIn(home), isEmpty);
      }
    }, timeout: limit);

    test('H-13c a key cut while being saved creates no base', () async {
      Uint8List? stored;
      final ScriptedVault vault = ScriptedVault(
        onRead: () async => stored,
        onWrite: (Uint8List key) async {
          stored = Uint8List.fromList(key.sublist(0, 31));
        },
      );
      final StoreException error = await refusal(vault);
      expect(error.problem, StoreProblem.keyUnavailable);
      expect(filesIn(home), isEmpty);
    }, timeout: limit);
  });

  group('a build without encryption', () {
    test('H-14a nothing is created', () async {
      final MemoryVault vault = MemoryVault();
      final StoreException error = await refusal(
        vault,
        engine: const NoEncryptionEngine(),
      );
      expect(error.problem, StoreProblem.noEncryption);
      expect(vault.writes, 0);
      expect(vault.key, isNull);
      expect(filesIn(home), isEmpty);
    }, timeout: limit);

    test('H-14b an existing base is neither opened nor changed', () async {
      final Uint8List before = await seedBase();
      final MemoryVault vault = MemoryVault(keyA);
      final StoreException error = await refusal(
        vault,
        steps: const <StoreStep>[
          notesStep,
          StoreStep(<String>['CREATE TABLE later (id INTEGER)']),
        ],
        engine: const NoEncryptionEngine(),
      );
      expect(error.problem, StoreProblem.noEncryption);
      expect(vault.writes, 0);
      expect(base.readAsBytesSync(), before);
    }, timeout: limit);
  });

  group('damaged files', () {
    test('H-15a an empty file is refused and stays empty', () async {
      base.writeAsBytesSync(<int>[]);
      final MemoryVault vault = MemoryVault(keyA);
      final StoreException error = await refusal(vault);
      expect(error.problem, StoreProblem.unreadable);
      expect(base.existsSync(), isTrue);
      expect(base.lengthSync(), 0);
      expect(vault.writes, 0);
    }, timeout: limit);

    test('H-15b an empty file without a key creates no key', () async {
      base.writeAsBytesSync(<int>[]);
      final MemoryVault vault = MemoryVault();
      await refusal(vault); // Which reason is given is not promised.
      expect(base.existsSync(), isTrue);
      expect(base.lengthSync(), 0);
      expect(vault.writes, 0);
      expect(vault.key, isNull);
    }, timeout: limit);

    test('H-16 a truncated file is refused and stays as it is', () async {
      final List<Map<String, Object?>> rows = <Map<String, Object?>>[];
      final Uint8List whole = await seedLargeBase(rows);
      final Set<int> lengths = <int>{
        1,
        15,
        16,
        100,
        1000,
        whole.length ~/ 3,
        whole.length ~/ 2,
        whole.length - 4096,
        whole.length - 512,
        whole.length - 1,
      };
      for (final int length in lengths) {
        final Uint8List cut = Uint8List.fromList(whole.sublist(0, length));
        expect(
          await damageIsRefused(cut, rows, 'cut to $length'),
          isTrue,
          reason: 'cut to $length of ${whole.length}',
        );
      }
    }, timeout: limit);

    Future<void> flipQuarter(int quarter) async {
      final List<Map<String, Object?>> rows = <Map<String, Object?>>[];
      final Uint8List whole = await seedLargeBase(rows);
      final int size = whole.length ~/ 4;
      final Set<int> places = <int>{
        if (quarter == 0) ...<int>[0, 1, 15, 16, 20, 24, 40, 99],
        for (int i = 0; i < 12; i++) quarter * size + (size * i) ~/ 12 + i * 7,
        if (quarter == 3) whole.length - 1,
      };
      for (final int place in places) {
        final Uint8List damaged = Uint8List.fromList(whole);
        damaged[place] ^= 1 << (place % 8);
        await damageIsRefused(damaged, rows, 'bit flipped in byte $place');
      }
    }

    test(
      'H-17a a flipped bit in the first quarter never changes data',
      () => flipQuarter(0),
      timeout: limit,
    );

    test(
      'H-17b a flipped bit in the second quarter never changes data',
      () => flipQuarter(1),
      timeout: limit,
    );

    test(
      'H-17c a flipped bit in the third quarter never changes data',
      () => flipQuarter(2),
      timeout: limit,
    );

    test(
      'H-17d a flipped bit in the last quarter never changes data',
      () => flipQuarter(3),
      timeout: limit,
    );

    test('H-18 a ruined middle is refused at the latest when read', () async {
      final List<Map<String, Object?>> rows = <Map<String, Object?>>[];
      final Uint8List damaged = Uint8List.fromList(await seedLargeBase(rows));
      for (int i = damaged.length ~/ 3; i < damaged.length * 2 ~/ 3; i++) {
        damaged[i] ^= 0xFF;
      }
      expect(await damageIsRefused(damaged, rows, 'ruined middle'), isTrue);
    }, timeout: limit);

    test('H-19 swapped pieces of the file never change data', () async {
      final List<Map<String, Object?>> rows = <Map<String, Object?>>[];
      final Uint8List whole = await seedLargeBase(rows);
      for (final int piece in <int>[16, 1024, 4096]) {
        final Uint8List damaged = Uint8List.fromList(whole);
        final int first = whole.length ~/ 3 ~/ piece * piece;
        final int second = whole.length * 2 ~/ 3 ~/ piece * piece;
        damaged.setRange(first, first + piece, whole, second);
        damaged.setRange(second, second + piece, whole, first);
        await damageIsRefused(damaged, rows, 'swapped pieces of $piece');
      }
    }, timeout: limit);

    test('H-20 a file that was never a base is refused and stays', () async {
      final Uint8List text = Uint8List.fromList(
        utf8.encode('just some plain text\n' * 500),
      );
      base.writeAsBytesSync(text);
      final MemoryVault vault = MemoryVault(keyA);
      final StoreException error = await refusal(vault);
      expect(error.problem, StoreProblem.unreadable);
      expect(base.readAsBytesSync(), text);
      expect(vault.writes, 0);
    }, timeout: limit);
  });

  group('a write is whole or nothing', () {
    test('H-21 a statement that fails half way leaves no rows', () async {
      await seedBase();
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      expect(
        () => store.execute(
          "INSERT INTO notes VALUES (3, 'c'), (4, 'd'), (1, 'again')",
        ),
        refusedWith(StoreProblem.statementRefused),
      );
      expect(store.select(allNotes), seededNotes);
      store.close();
      final EncryptedStore again = await openStore(MemoryVault(keyA));
      expect(again.select(allNotes), seededNotes);
    }, timeout: limit);

    test('H-22a an error from the action cancels it and comes out', () async {
      await seedBase();
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      final PlannedError planned = PlannedError();
      expect(
        () => store.write<void>(() {
          store.execute(addNote, <Object?>[3, 'third']);
          store.execute('DELETE FROM notes WHERE id = 1');
          store.execute("UPDATE notes SET body = 'changed' WHERE id = 2");
          throw planned;
        }),
        throwsA(same(planned)),
      );
      expect(store.select(allNotes), seededNotes);
      // The base is still usable.
      store.write<void>(() => store.execute(addNote, <Object?>[3, 'later']));
      store.close();
      final EncryptedStore again = await openStore(MemoryVault(keyA));
      expect(again.select(allNotes), <Map<String, Object?>>[
        ...seededNotes,
        <String, Object?>{'id': 3, 'body': 'later'},
      ]);
    }, timeout: limit);

    test('H-22b a refused statement cancels the write around it', () async {
      await seedBase();
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      expect(
        () => store.write<void>(() {
          store.execute(addNote, <Object?>[3, 'third']);
          store.execute(addNote, <Object?>[1, 'again']);
        }),
        refusedWith(StoreProblem.statementRefused),
      );
      expect(store.select(allNotes), seededNotes);
      store.execute(addNote, <Object?>[3, 'later']);
      expect(store.select(allNotes), hasLength(3));
    }, timeout: limit);

    test('H-23 a large write is cancelled completely', () async {
      await seedBase();
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      final PlannedError planned = PlannedError();
      final String body = 'large' * 400;
      expect(
        () => store.write<void>(() {
          store.execute('DELETE FROM notes');
          for (int i = 10; i < 1510; i++) {
            store.execute(addNote, <Object?>[i, body]);
          }
          throw planned;
        }),
        throwsA(same(planned)),
      );
      expect(store.select(allNotes), seededNotes);
      store.close();
      final EncryptedStore again = await openStore(MemoryVault(keyA));
      expect(again.select(allNotes), seededNotes);
    }, timeout: limit);

    Future<void> copyInTheMiddle(int rowCount) async {
      await seedBase();
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      final Directory copy = Directory('${root.path}/copy');
      final String body = 'large' * 400;
      store.write<void>(() {
        store.execute('DELETE FROM notes WHERE id = 1');
        store.execute("UPDATE notes SET body = 'changed' WHERE id = 2");
        for (int i = 0; i < rowCount; i++) {
          store.execute(addNote, <Object?>[10 + i, body]);
        }
        copyFolder(home, copy);
      });
      final EncryptedStore copied = await openStore(
        MemoryVault(keyA),
        file: File('${copy.path}/store.db'),
      );
      expect(copied.version, 1);
      expect(copied.select(allNotes), seededNotes);
      // The original write went through.
      expect(
        store.select('SELECT count(*) AS n FROM notes'),
        <Map<String, Object?>>[
          <String, Object?>{'n': rowCount + 1},
        ],
      );
    }

    test(
      'H-24a a copy taken inside a small write has the old state',
      () => copyInTheMiddle(1),
      timeout: limit,
    );

    test(
      'H-24b a copy taken inside a large write has the old state',
      () => copyInTheMiddle(1500),
      timeout: limit,
    );

    test('H-25 a write sees its changes, answers and is kept', () async {
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      final int count = store.write<int>(() {
        store.execute(addNote, <Object?>[1, 'first']);
        expect(store.select(allNotes), hasLength(1));
        store.execute(addNote, <Object?>[2, 'second']);
        return store.select(allNotes).length;
      });
      expect(count, 2);
      expect(store.write<String?>(() => null), isNull);
      store.close();
      final EncryptedStore again = await openStore(MemoryVault(keyA));
      expect(again.select(allNotes), seededNotes);
    }, timeout: limit);

    test('H-26 a write inside a write cancels everything', () async {
      await seedBase();
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      expect(
        () => store.write<void>(() {
          store.execute(addNote, <Object?>[3, 'outer']);
          store.write<void>(() {
            store.execute(addNote, <Object?>[4, 'inner']);
          });
        }),
        throwsStateError,
      );
      expect(store.select(allNotes), seededNotes);
      store.write<void>(() => store.execute(addNote, <Object?>[3, 'later']));
      expect(store.select(allNotes), hasLength(3));
    }, timeout: limit);

    test('H-27a an async action is refused and cancelled', () async {
      await seedBase();
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      expect(() {
        store.write<Future<void>>(() async {
          store.execute(addNote, <Object?>[3, 'third']);
        });
      }, throwsStateError);
      expect(store.select(allNotes), seededNotes);
      store.execute(addNote, <Object?>[3, 'later']);
      expect(store.select(allNotes), hasLength(3));
    }, timeout: limit);

    test('H-27b a Future hidden behind Object is refused as well', () async {
      await seedBase();
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      expect(() {
        store.write<Object?>(() {
          store.execute(addNote, <Object?>[3, 'third']);
          return Future<int>.value(1);
        });
      }, throwsStateError);
      expect(store.select(allNotes), seededNotes);
    }, timeout: limit);

    test('H-28a a COMMIT attempt does not save half of a write', () async {
      await seedBase();
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      final PlannedError planned = PlannedError();
      expect(
        () => store.write<void>(() {
          store.execute(addNote, <Object?>[3, 'third']);
          for (final String sql in <String>['COMMIT', 'END']) {
            expect(
              () => store.execute(sql),
              refusedWith(StoreProblem.statementRefused),
            );
          }
          throw planned;
        }),
        throwsA(same(planned)),
      );
      expect(store.select(allNotes), seededNotes);
    }, timeout: limit);

    test('H-28b INSERT OR ROLLBACK does not break a write apart', () async {
      await seedBase();
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      expect(
        () => store.write<void>(() {
          store.execute(addNote, <Object?>[3, 'third']);
          try {
            store.execute("INSERT OR ROLLBACK INTO notes VALUES (1, 'again')");
          } on StoreException {
            // The action goes on as if nothing had happened.
          }
          store.execute(addNote, <Object?>[4, 'fourth']);
          throw PlannedError();
        }),
        throwsA(anything),
      );
      expect(store.select(allNotes), seededNotes);
      store.execute(addNote, <Object?>[3, 'later']);
      expect(store.select(allNotes), hasLength(3));
    }, timeout: limit);
  });

  group('steps', () {
    const StoreStep logStep = StoreStep(<String>[
      'CREATE TABLE IF NOT EXISTS log (entry TEXT)',
      "INSERT INTO log VALUES ('step two')",
    ]);
    const StoreStep colorStep = StoreStep(<String>[
      'ALTER TABLE notes ADD COLUMN color TEXT',
      "UPDATE notes SET color = 'grey'",
    ]);

    test('H-29 a base without steps has version 0', () async {
      final MemoryVault vault = MemoryVault();
      final EncryptedStore store = await openStore(
        vault,
        steps: const <StoreStep>[],
      );
      expect(store.version, 0);
      expect(store.select('SELECT 1 AS one'), <Map<String, Object?>>[
        <String, Object?>{'one': 1},
      ]);
      store.close();
      final EncryptedStore again = await openStore(
        vault,
        steps: const <StoreStep>[],
      );
      expect(again.version, 0);
    }, timeout: limit);

    test('H-30 a new base runs all steps in order', () async {
      final EncryptedStore store = await openStore(
        MemoryVault(keyA),
        steps: const <StoreStep>[
          StoreStep(<String>[
            'CREATE TABLE trail (id INTEGER PRIMARY KEY, mark TEXT)',
            "INSERT INTO trail (mark) VALUES ('1a')",
            "INSERT INTO trail (mark) VALUES ('1b')",
          ]),
          StoreStep(<String>["INSERT INTO trail (mark) VALUES ('2')"]),
          StoreStep(<String>["INSERT INTO trail (mark) VALUES ('3')"]),
        ],
      );
      expect(store.version, 3);
      expect(
        store.select('SELECT mark FROM trail ORDER BY id'),
        <Map<String, Object?>>[
          <String, Object?>{'mark': '1a'},
          <String, Object?>{'mark': '1b'},
          <String, Object?>{'mark': '2'},
          <String, Object?>{'mark': '3'},
        ],
      );
    }, timeout: limit);

    test('H-31 only missing steps run, once, and data is kept', () async {
      await seedBase();
      for (int i = 0; i < 3; i++) {
        final EncryptedStore store = await openStore(
          MemoryVault(keyA),
          steps: const <StoreStep>[notesStep, logStep, colorStep],
        );
        expect(store.version, 3);
        expect(store.select('SELECT entry FROM log'), <Map<String, Object?>>[
          <String, Object?>{'entry': 'step two'},
        ]);
        expect(
          store.select('SELECT id, body, color FROM notes ORDER BY id'),
          <Map<String, Object?>>[
            <String, Object?>{'id': 1, 'body': 'first', 'color': 'grey'},
            <String, Object?>{'id': 2, 'body': 'second', 'color': 'grey'},
          ],
        );
        store.close();
      }
    }, timeout: limit);

    Future<void> expectVersionOne() async {
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      expect(store.version, 1);
      expect(store.select('SELECT * FROM notes ORDER BY id'), seededNotes);
      expect(
        () => store.select('SELECT entry FROM log'),
        refusedWith(StoreProblem.statementRefused),
      );
      store.close();
    }

    test('H-32a a failing third step also undoes the second', () async {
      await seedBase();
      final StoreException error = await refusal(
        MemoryVault(keyA),
        steps: const <StoreStep>[
          notesStep,
          logStep,
          StoreStep(<String>['INSERT INTO missing_table VALUES (1)']),
        ],
      );
      expect(error.problem, StoreProblem.stepFailed);
      await expectVersionOne();
      // A corrected step goes through afterwards.
      final EncryptedStore store = await openStore(
        MemoryVault(keyA),
        steps: const <StoreStep>[notesStep, logStep, colorStep],
      );
      expect(store.version, 3);
      expect(store.select('SELECT entry FROM log'), hasLength(1));
    }, timeout: limit);

    test('H-32b a failure inside a step undoes its first half', () async {
      await seedBase();
      final StoreException error = await refusal(
        MemoryVault(keyA),
        steps: const <StoreStep>[
          notesStep,
          StoreStep(<String>[
            'CREATE TABLE log (entry TEXT)',
            'ALTER TABLE notes ADD COLUMN color TEXT',
            'DELETE FROM notes WHERE id = 1',
            "INSERT INTO notes (id, body) VALUES (2, 'duplicate')",
            'DELETE FROM notes',
          ]),
        ],
      );
      expect(error.problem, StoreProblem.stepFailed);
      await expectVersionOne();
    }, timeout: limit);

    test('H-33a forbidden statements in a step fail the creation', () async {
      for (int i = 0; i < forbiddenStatements.length; i++) {
        final String sql = forbiddenStatements[i];
        final File file = File('${root.path}/step$i/store.db');
        final StoreException error = await refusal(
          MemoryVault(keyA),
          file: file,
          steps: <StoreStep>[
            notesStep,
            StoreStep(<String>[sql]),
          ],
        );
        expect(error.problem, StoreProblem.stepFailed, reason: sql);
        expect(file.existsSync(), isFalse, reason: sql);
      }
    }, timeout: limit);

    test('H-33b a COMMIT in a step does not save half of it', () async {
      await seedBase();
      final StoreException error = await refusal(
        MemoryVault(keyA),
        steps: const <StoreStep>[
          notesStep,
          StoreStep(<String>[
            'CREATE TABLE log (entry TEXT)',
            'DELETE FROM notes',
            'COMMIT',
            "INSERT INTO log VALUES ('late')",
          ]),
        ],
      );
      expect(error.problem, StoreProblem.stepFailed);
      await expectVersionOne();
    }, timeout: limit);

    test('H-33c two statements in one line of a step fail it', () async {
      await seedBase();
      final StoreException error = await refusal(
        MemoryVault(keyA),
        steps: const <StoreStep>[
          notesStep,
          StoreStep(<String>[
            'CREATE TABLE log (entry TEXT); DELETE FROM notes',
          ]),
        ],
      );
      expect(error.problem, StoreProblem.stepFailed);
      await expectVersionOne();
    }, timeout: limit);

    test('H-34 a newer base is refused and not changed', () async {
      const List<StoreStep> all = <StoreStep>[notesStep, logStep, colorStep];
      final EncryptedStore newer = await openStore(
        MemoryVault(keyA),
        steps: all,
      );
      newer.execute(addNote, <Object?>[1, 'from the future']);
      newer.close();
      final Uint8List before = base.readAsBytesSync();
      for (final int known in <int>[2, 1, 0]) {
        final MemoryVault vault = MemoryVault(keyA);
        final StoreException error = await refusal(
          vault,
          steps: all.sublist(0, known),
        );
        expect(error.problem, StoreProblem.newerVersion, reason: '$known');
        expect(base.readAsBytesSync(), before);
        expect(vault.writes, 0);
      }
      final EncryptedStore again = await openStore(
        MemoryVault(keyA),
        steps: all,
      );
      expect(again.version, 3);
      expect(again.select(allNotes), <Map<String, Object?>>[
        <String, Object?>{'id': 1, 'body': 'from the future'},
      ]);
    }, timeout: limit);
  });

  group('no double', () {
    test('H-35 a double is not accepted', () async {
      final EncryptedStore store = await openStore(
        MemoryVault(keyA),
        steps: const <StoreStep>[
          StoreStep(<String>['CREATE TABLE loose (v)']),
        ],
      );
      for (final double value in <double>[
        1.5,
        1.0,
        -0.0,
        double.nan,
        double.infinity,
      ]) {
        expect(
          () => store.execute('INSERT INTO loose VALUES (?)', <Object?>[value]),
          refusedWith(StoreProblem.valueRefused),
          reason: '$value',
        );
        expect(
          () =>
              store.select('SELECT v FROM loose WHERE v = ?', <Object?>[value]),
          refusedWith(StoreProblem.valueRefused),
          reason: '$value',
        );
      }
      expect(store.select('SELECT v FROM loose'), isEmpty);
    }, timeout: limit);

    test('H-36 a double is not returned', () async {
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      for (final String sql in <String>[
        'SELECT 1.5 AS v',
        'SELECT 2.0 AS v',
        "SELECT 'fine' AS t, 0.1 AS v",
        "SELECT 1 AS v UNION ALL SELECT 1.5",
      ]) {
        expect(
          () => store.select(sql),
          refusedWith(StoreProblem.valueRefused),
          reason: sql,
        );
      }
      // The base is still usable.
      store.execute(addNote, <Object?>[1, '1.5']);
      expect(store.select(allNotes), <Map<String, Object?>>[
        <String, Object?>{'id': 1, 'body': '1.5'},
      ]);
    }, timeout: limit);

    test('H-37 a number turned into a fraction never comes back', () async {
      final EncryptedStore store = await openStore(
        MemoryVault(keyA),
        steps: const <StoreStep>[
          StoreStep(<String>['CREATE TABLE reals (v REAL)']),
        ],
      );
      void attempt(String sql, [List<Object?> values = const <Object?>[]]) {
        // Refusing on write or only on read are both allowed here.
        try {
          store.execute(sql, values);
        } on StoreException {
          // Refused on write.
        }
        try {
          final List<Map<String, Object?>> rows = store.select(
            'SELECT v FROM reals',
          );
          for (final Map<String, Object?> row in rows) {
            expect(row['v'], isNot(isA<double>()), reason: sql);
          }
        } on StoreException catch (e) {
          expect(e.problem, StoreProblem.valueRefused, reason: sql);
        }
        store.execute('DELETE FROM reals');
      }

      attempt('INSERT INTO reals VALUES (1.5)');
      attempt('INSERT INTO reals VALUES (?)', <Object?>[3]);
      attempt('INSERT INTO reals VALUES (?)', <Object?>['2.5']);
    }, timeout: limit);

    test('H-38 values of other types are not accepted', () async {
      await seedBase();
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      for (final Object value in <Object>[
        true,
        DateTime.utc(2026, 1, 2),
        BigInt.one,
        const Duration(days: 1),
        <int>[1, 2, 3],
        <String, Object?>{'a': 1},
      ]) {
        expect(
          () => store.execute(addNote, <Object?>[3, value]),
          refusedWith(StoreProblem.valueRefused),
          reason: '${value.runtimeType}',
        );
      }
      expect(store.select(allNotes), seededNotes);
    }, timeout: limit);
  });

  group('unfinished creation', () {
    test('H-39 after a failed creation the next one starts over', () async {
      final MemoryVault vault = MemoryVault();
      final StoreException error = await refusal(
        vault,
        steps: const <StoreStep>[
          notesStep,
          StoreStep(<String>[
            "INSERT INTO notes VALUES (1, 'from the failed creation')",
            'INSERT INTO missing_table VALUES (1)',
          ]),
        ],
      );
      expect(error.problem, StoreProblem.stepFailed);
      expect(base.existsSync(), isFalse);
      expect(vault.writes, 1);
      final Uint8List key = Uint8List.fromList(vault.key!);

      final EncryptedStore store = await openStore(vault);
      expect(store.version, 1);
      expect(store.select(allNotes), isEmpty);
      expect(vault.writes, 1);
      expect(vault.key, key);
      expect(base.existsSync(), isTrue);
      expect(File('${base.path}.new').existsSync(), isFalse);
    }, timeout: limit);

    test('H-40a a damaged leftover does not stop a new base', () async {
      final File leftover = File('${base.path}.new');
      for (final List<int> content in <List<int>>[
        <int>[],
        utf8.encode('half a file ' * 700),
      ]) {
        leftover.writeAsBytesSync(content);
        final MemoryVault vault = MemoryVault(keyA);
        final EncryptedStore store = await openStore(vault);
        expect(store.version, 1);
        expect(store.select(allNotes), isEmpty);
        expect(leftover.existsSync(), isFalse);
        expect(vault.writes, 0);
        store.close();
        base.deleteSync();
      }
    }, timeout: limit);

    test('H-40b a readable leftover is not taken as the base', () async {
      await seedBase();
      final File leftover = File('${base.path}.new');
      base.renameSync(leftover.path);
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      expect(store.version, 1);
      expect(store.select(allNotes), isEmpty);
      expect(leftover.existsSync(), isFalse);
      expect(base.existsSync(), isTrue);
    }, timeout: limit);

    test('H-40c a leftover without a key does not stop a new base', () async {
      final File leftover = File('${base.path}.new')
        ..writeAsStringSync('half a file ' * 700);
      final MemoryVault vault = MemoryVault();
      final EncryptedStore store = await openStore(vault);
      expect(store.select(allNotes), isEmpty);
      expect(vault.writes, 1);
      expect(leftover.existsSync(), isFalse);
    }, timeout: limit);

    test('H-40d a leftover next to a base does not harm the base', () async {
      await seedBase();
      File('${base.path}.new').writeAsStringSync('half a file ' * 700);
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      expect(store.version, 1);
      expect(store.select(allNotes), seededNotes);
    }, timeout: limit);

    test('H-41 a finished base has its name and no .new file', () async {
      final EncryptedStore store = await openStore(MemoryVault());
      expect(base.existsSync(), isTrue);
      expect(File('${base.path}.new').existsSync(), isFalse);
      store.close();
      expect(base.existsSync(), isTrue);
      expect(File('${base.path}.new').existsSync(), isFalse);
    }, timeout: limit);

    test('H-42 other files in the folder are never touched', () async {
      final Map<String, String> neighbours = <String, String>{
        'store.db.bak': 'backup',
        'store.db.new.txt': 'similar name',
        'other.new': 'somebody else',
        'notes.txt': 'notes',
      };
      neighbours.forEach((String name, String content) {
        File('${home.path}/$name').writeAsStringSync(content);
      });
      void check() {
        neighbours.forEach((String name, String content) {
          final File file = File('${home.path}/$name');
          expect(file.existsSync(), isTrue, reason: name);
          expect(file.readAsStringSync(), content, reason: name);
        });
      }

      await refusal(
        MemoryVault(keyA),
        steps: const <StoreStep>[
          StoreStep(<String>['INSERT INTO missing_table VALUES (1)']),
        ],
      );
      check();
      (await openStore(MemoryVault(keyA))).close();
      check();
      (await openStore(MemoryVault(keyA))).close();
      check();
      await refusal(MemoryVault());
      check();
      await refusal(MemoryVault(keyB));
      check();
    }, timeout: limit);
  });

  group('messages', () {
    test('H-43 the text of an exception is only the reason', () {
      const Map<StoreProblem, String> names = <StoreProblem, String>{
        StoreProblem.noEncryption: 'noEncryption',
        StoreProblem.keyUnavailable: 'keyUnavailable',
        StoreProblem.keyLost: 'keyLost',
        StoreProblem.unreadable: 'unreadable',
        StoreProblem.newerVersion: 'newerVersion',
        StoreProblem.stepFailed: 'stepFailed',
        StoreProblem.storageUnavailable: 'storageUnavailable',
        StoreProblem.valueRefused: 'valueRefused',
        StoreProblem.statementRefused: 'statementRefused',
      };
      expect(StoreProblem.values.toSet(), names.keys.toSet());
      names.forEach((StoreProblem problem, String name) {
        expect(StoreException(problem).toString(), 'StoreException: $name');
      });
    }, timeout: limit);

    test('H-44a refused statements do not repeat text or values', () async {
      await seedBase();
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      const String secret = 'heron-secret-4417';
      final Map<void Function(), String> calls = <void Function(), String>{
        () => store.execute(addNote, <Object?>[1, secret]): 'statementRefused',
        () => store.execute("INSERT INTO nowhere VALUES ('$secret')"):
            'statementRefused',
        () => store.select("SELEKT '$secret'"): 'statementRefused',
        () => store.execute("ATTACH DATABASE '$secret' AS other"):
            'statementRefused',
        () => store.execute(addNote, <Object?>[secret, 77.125]): 'valueRefused',
        () => store.select("SELECT '$secret' AS t, 77.125 AS v"):
            'valueRefused',
      };
      calls.forEach((void Function() call, String name) {
        Object? thrown;
        try {
          call();
        } catch (e) {
          thrown = e;
        }
        expect(thrown, isA<StoreException>());
        expect(thrown.toString(), 'StoreException: $name');
      });
    }, timeout: limit);

    test('H-44b failures of opening do not repeat secrets', () async {
      final String keyText = base64Encode(keyA);
      final StoreException vaultError = await refusal(
        ScriptedVault(
          onRead: () async => throw FormatException('bad key', keyText),
          onWrite: (Uint8List key) async {},
        ),
      );
      expect(vaultError.toString(), 'StoreException: keyUnavailable');

      final StoreException stepError = await refusal(
        MemoryVault(keyA),
        steps: const <StoreStep>[
          StoreStep(<String>["INSERT INTO nowhere VALUES ('heron-secret')"]),
        ],
      );
      expect(stepError.toString(), 'StoreException: stepFailed');

      await seedBase();
      final StoreException wrongKey = await refusal(MemoryVault(keyB));
      expect(wrongKey.toString(), 'StoreException: unreadable');
    }, timeout: limit);

    test('H-44c a closed base does not repeat text or values', () async {
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      store.close();
      for (final void Function() call in <void Function()>[
        () => store.execute('INSERT INTO heron_table VALUES (?)', <Object?>[
          'heron-secret',
        ]),
        () => store.select('SELECT v FROM heron_table WHERE v = ?', <Object?>[
          'heron-secret',
        ]),
      ]) {
        Object? thrown;
        try {
          call();
        } catch (e) {
          thrown = e;
        }
        expect(thrown, isA<StateError>());
        expect(thrown.toString(), isNot(contains('heron')));
      }
    }, timeout: limit);
  });

  group('folder and storage', () {
    test('H-45 missing folders are created', () async {
      final File deep = File('${root.path}/a/b/c/store.db');
      final EncryptedStore store = await openStore(
        MemoryVault(keyA),
        file: deep,
      );
      store.execute(addNote, <Object?>[1, 'deep']);
      store.close();
      expect(deep.existsSync(), isTrue);
      final EncryptedStore again = await openStore(
        MemoryVault(keyA),
        file: deep,
      );
      expect(again.select(allNotes), hasLength(1));
    }, timeout: limit);

    test(
      'H-46a a folder that cannot be created is a storage problem',
      () async {
        final File blocker = File('${root.path}/blocker')
          ..writeAsStringSync('a file, not a folder');
        final StoreException error = await refusal(
          MemoryVault(keyA),
          file: File('${blocker.path}/store.db'),
        );
        expect(error.problem, StoreProblem.storageUnavailable);
        expect(blocker.readAsStringSync(), 'a file, not a folder');
      },
      timeout: limit,
    );

    test('H-46b a folder in place of the file is refused and stays', () async {
      final File inside = File('${base.path}/inside.txt')
        ..createSync(recursive: true)
        ..writeAsStringSync('inside');
      await refusal(MemoryVault(keyA)); // The reason is not promised.
      expect(inside.readAsStringSync(), 'inside');
    }, timeout: limit);
  });

  group('values and statements', () {
    Future<void> roundTrip(List<Object?> values) async {
      const List<StoreStep> steps = <StoreStep>[
        StoreStep(<String>[
          'CREATE TABLE anything (id INTEGER PRIMARY KEY, v)',
        ]),
      ];
      final EncryptedStore store = await openStore(
        MemoryVault(keyA),
        steps: steps,
      );
      final List<Map<String, Object?>> expected = <Map<String, Object?>>[];
      for (int i = 0; i < values.length; i++) {
        store.execute('INSERT INTO anything VALUES (?, ?)', <Object?>[
          i,
          values[i],
        ]);
        expected.add(<String, Object?>{'v': values[i]});
      }
      const String sql = 'SELECT v FROM anything ORDER BY id';
      expect(store.select(sql), expected);
      store.close();
      final EncryptedStore again = await openStore(
        MemoryVault(keyA),
        steps: steps,
      );
      final List<Map<String, Object?>> rows = again.select(sql);
      expect(rows, expected);
      for (int i = 0; i < values.length; i++) {
        if (values[i] is Uint8List) {
          expect(rows[i]['v'], isA<Uint8List>());
        }
      }
    }

    test(
      'H-47a text with quotes and other alphabets comes back the same',
      () => roundTrip(<Object?>[
        '',
        ' spaces around ',
        "it's",
        '"double" `back` [square]',
        "'); DROP TABLE anything; --",
        'question ? mark ?1 :name @name \$name',
        'line\nbreak\r\ttab \\ backslash',
        'Кириллица, їжак, ёлка',
        'ქართული עברית العربية',
        '漢字 かな 한국어',
        '👩‍👩‍👧 🦊 𝒳',
        'e\u0301 is not \u00e9',
        '0012.50',
        'long ' * 20000,
      ]),
      timeout: limit,
    );

    test(
      'H-47b text with a zero character is not cut',
      () => roundTrip(<Object?>['before\u0000after', '\u0000']),
      timeout: limit,
    );

    test(
      'H-47c whole numbers come back the same',
      () => roundTrip(<Object?>[
        0,
        -1,
        9007199254740993,
        9223372036854775807,
        -9223372036854775807 - 1,
      ]),
      timeout: limit,
    );

    test(
      'H-47d bytes and null come back the same',
      () => roundTrip(<Object?>[
        null,
        Uint8List(0),
        Uint8List.fromList(<int>[0, 0, 1, 0]),
        Uint8List.fromList(List<int>.generate(256, (int i) => i)),
        Uint8List.fromList(
          List<int>.generate(50000, (int i) => (i * 31) & 0xFF),
        ),
      ]),
      timeout: limit,
    );

    test('H-48 rows keep the order and names of the statement', () async {
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      expect(store.select(allNotes), <Map<String, Object?>>[]);
      for (final int id in <int>[2, 3, 1]) {
        store.execute(addNote, <Object?>[id, 'n$id']);
      }
      expect(
        store.select(
          'SELECT body AS title, id FROM notes WHERE id > ? ORDER BY id DESC',
          <Object?>[1],
        ),
        <Map<String, Object?>>[
          <String, Object?>{'title': 'n3', 'id': 3},
          <String, Object?>{'title': 'n2', 'id': 2},
        ],
      );
    }, timeout: limit);

    test('H-49 wrong statements are refused and change nothing', () async {
      await seedBase();
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      for (final String sql in <String>[
        'INSERT INTO',
        'nonsense',
        "INSERT INTO nowhere VALUES (1, 'x')",
        "INSERT INTO notes (nothing) VALUES ('x')",
        "INSERT INTO notes VALUES (1, 'taken')",
      ]) {
        expect(
          () => store.execute(sql),
          refusedWith(StoreProblem.statementRefused),
          reason: sql,
        );
      }
      for (final String sql in <String>[
        'SELECT',
        'SELECT nothing FROM notes',
        'SELECT 1 AS v FROM nowhere',
      ]) {
        expect(
          () => store.select(sql),
          refusedWith(StoreProblem.statementRefused),
          reason: sql,
        );
      }
      expect(store.select(allNotes), seededNotes);
    }, timeout: limit);

    test('H-50a forbidden statements are refused by execute', () async {
      await seedBase();
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      for (final String sql in forbiddenStatements) {
        expect(
          () => store.execute(sql),
          refusedWith(StoreProblem.statementRefused),
          reason: sql,
        );
      }
      expect(store.version, 1);
      expect(store.select(allNotes), seededNotes);
      store.write<void>(() => store.execute(addNote, <Object?>[3, 'later']));
      expect(store.select(allNotes), hasLength(3));
    }, timeout: limit);

    test('H-50b forbidden statements are refused by select', () async {
      await seedBase();
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      for (final String sql in forbiddenStatements) {
        expect(
          () => store.select(sql),
          refusedWith(StoreProblem.statementRefused),
          reason: sql,
        );
      }
      expect(store.select(allNotes), seededNotes);
    }, timeout: limit);

    test('H-50c disguised forbidden statements are refused', () async {
      await seedBase();
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      final File outside = File('${root.path}/outside.db');
      for (final String sql in <String>[
        'pragma user_version = 9',
        'PrAgMa user_version',
        '  \n\t BEGIN',
        '/* harmless */ PRAGMA user_version = 9',
        '-- harmless\nCOMMIT',
        "attach database '${outside.path}' as other",
        "VACUUM INTO '${outside.path}'",
      ]) {
        expect(
          () => store.execute(sql),
          refusedWith(StoreProblem.statementRefused),
          reason: sql,
        );
        expect(
          () => store.select(sql),
          refusedWith(StoreProblem.statementRefused),
          reason: sql,
        );
      }
      expect(outside.existsSync(), isFalse);
      store.close();
      final EncryptedStore again = await openStore(MemoryVault(keyA));
      expect(again.version, 1);
      expect(again.select(allNotes), seededNotes);
    }, timeout: limit);

    test('H-51 a second statement in the same text is refused', () async {
      await seedBase();
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      for (final String sql in <String>[
        "INSERT INTO notes VALUES (3, 'c'); INSERT INTO notes VALUES (4, 'd')",
        "INSERT INTO notes VALUES (3, 'c'); DELETE FROM notes",
        "INSERT INTO notes VALUES (3, 'c');\n-- more\nCOMMIT",
      ]) {
        expect(
          () => store.execute(sql),
          refusedWith(StoreProblem.statementRefused),
          reason: sql,
        );
        expect(store.select(allNotes), seededNotes, reason: sql);
      }
      expect(
        () => store.select('SELECT id FROM notes; DELETE FROM notes'),
        refusedWith(StoreProblem.statementRefused),
      );
      expect(store.select(allNotes), seededNotes);
    }, timeout: limit);

    test('H-52 forbidden words inside text are only text', () async {
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      store.execute("INSERT INTO notes VALUES (1, 'BEGIN; COMMIT; PRAGMA x')");
      store.execute(addNote, <Object?>[2, 'VACUUM; DROP TABLE notes']);
      expect(store.select(allNotes), <Map<String, Object?>>[
        <String, Object?>{'id': 1, 'body': 'BEGIN; COMMIT; PRAGMA x'},
        <String, Object?>{'id': 2, 'body': 'VACUUM; DROP TABLE notes'},
      ]);
      expect(
        store.select(
          "SELECT CASE WHEN id = 1 THEN 'one' ELSE 'other' END AS v "
          'FROM notes ORDER BY id',
        ),
        <Map<String, Object?>>[
          <String, Object?>{'v': 'one'},
          <String, Object?>{'v': 'other'},
        ],
      );
    }, timeout: limit);

    test('H-53 links between tables are checked', () async {
      const List<StoreStep> steps = <StoreStep>[
        StoreStep(<String>[
          'CREATE TABLE parents (id INTEGER PRIMARY KEY)',
          'CREATE TABLE children (id INTEGER PRIMARY KEY, '
              'parent INTEGER NOT NULL REFERENCES parents (id))',
        ]),
      ];
      const String links =
          'SELECT p.id AS p, c.id AS c FROM parents p '
          'JOIN children c ON c.parent = p.id';
      const List<Map<String, Object?>> linked = <Map<String, Object?>>[
        <String, Object?>{'p': 1, 'c': 10},
      ];
      final EncryptedStore first = await openStore(
        MemoryVault(keyA),
        steps: steps,
      );
      first.execute('INSERT INTO parents VALUES (1)');
      first.execute('INSERT INTO children VALUES (10, 1)');

      void check(EncryptedStore store) {
        for (final String sql in <String>[
          'INSERT INTO children VALUES (11, 2)',
          'DELETE FROM parents WHERE id = 1',
        ]) {
          expect(
            () => store.execute(sql),
            refusedWith(StoreProblem.statementRefused),
            reason: sql,
          );
        }
        expect(store.select(links), linked);
        expect(store.select('SELECT id FROM children'), hasLength(1));
      }

      check(first);
      first.close();
      check(await openStore(MemoryVault(keyA), steps: steps));
    }, timeout: limit);

    test('H-54 a STRICT table refuses a wrong type', () async {
      final EncryptedStore store = await openStore(
        MemoryVault(keyA),
        steps: const <StoreStep>[
          StoreStep(<String>['CREATE TABLE counts (n INTEGER) STRICT']),
        ],
      );
      store.execute('INSERT INTO counts VALUES (?)', <Object?>[5]);
      expect(
        () => store.execute('INSERT INTO counts VALUES (?)', <Object?>['five']),
        refusedWith(StoreProblem.statementRefused),
      );
      expect(store.select('SELECT n FROM counts'), <Map<String, Object?>>[
        <String, Object?>{'n': 5},
      ]);
    }, timeout: limit);
  });

  group('closing', () {
    test('H-55 a second close does nothing and data stays', () async {
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      store.execute(addNote, <Object?>[1, 'first']);
      store.execute(addNote, <Object?>[2, 'second']);
      store.close();
      final Uint8List before = base.readAsBytesSync();
      store.close();
      expect(base.readAsBytesSync(), before);
      final EncryptedStore again = await openStore(MemoryVault(keyA));
      store.close();
      expect(again.select(allNotes), seededNotes);
    }, timeout: limit);

    test('H-56 a closed base answers with StateError', () async {
      final EncryptedStore store = await openStore(MemoryVault(keyA));
      store.close();
      bool actionRan = false;
      expect(
        () => store.execute(addNote, <Object?>[1, 'late']),
        throwsStateError,
      );
      expect(() => store.select(allNotes), throwsStateError);
      expect(
        () => store.write<void>(() {
          actionRan = true;
        }),
        throwsStateError,
      );
      expect(actionRan, isFalse);
      final EncryptedStore again = await openStore(MemoryVault(keyA));
      expect(again.select(allNotes), isEmpty);
    }, timeout: limit);
  });
}
