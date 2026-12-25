import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/features/app_update/data/downloaded_updates.dart';
import 'package:mobile_finance_assistant/features/finance_entry/data/download_pieces.dart';

const Timeout limit = Timeout(Duration(seconds: 20));
const String partName = '0.1.9.140.apk.part';

/// Names that look close but belong to something else.
const List<String> foreignNames = <String>[
  '0.1.9.140.apk',
  '0.1.9.140.apk.part.old',
  '0.1.9.140.apk.part.100.tmp',
  '0.1.9.141.apk.part',
  '0.1.9.141.apk.part.100',
  '10.1.9.140.apk.part.100',
  'notes.txt',
];

Uint8List someBytes(int length) {
  final random = Random(7);
  return Uint8List.fromList(
    List<int>.generate(length, (_) => random.nextInt(256)),
  );
}

void main() {
  late Directory folder;
  late File part;
  final content = someBytes(500);

  setUp(() {
    folder = Directory.systemTemp.createTempSync('download_pieces_test');
    part = File('${folder.path}/$partName');
  });
  tearDown(() {
    if (folder.existsSync()) folder.deleteSync(recursive: true);
  });

  File pieceAt(int from) => File('${part.path}.$from');

  void putStart(int end) => part.writeAsBytesSync(content.sublist(0, end));

  void putPiece(int from, int end) =>
      pieceAt(from).writeAsBytesSync(content.sublist(from, end));

  void putForeign() {
    for (final name in foreignNames) {
      File('${folder.path}/$name').writeAsStringSync('foreign $name');
    }
  }

  void expectForeignUntouched() {
    for (final name in foreignNames) {
      final file = File('${folder.path}/$name');
      expect(file.existsSync(), isTrue, reason: '$name is gone');
      expect(file.readAsStringSync(), 'foreign $name');
    }
  }

  Set<String> names() => folder
      .listSync()
      .map((FileSystemEntity entity) => entity.uri.pathSegments.last)
      .toSet();

  test('M-18a nothing on the phone is zero bytes', () {
    expect(receivedBytes(part), 0);
  }, timeout: limit);

  test('M-18b the start and all pieces are added up', () {
    putStart(70);
    putPiece(200, 300);
    putPiece(400, 430);
    putPiece(300, 300); // asked for, but nothing has come yet
    expect(receivedBytes(part), 70 + 100 + 30);
  }, timeout: limit);

  test('M-18c pieces without a start are counted', () {
    putPiece(200, 300);
    putPiece(400, 430);
    expect(receivedBytes(part), 130);
  }, timeout: limit);

  test('M-18d overlapping bytes are counted once', () {
    putStart(150);
    putPiece(100, 200);
    expect(receivedBytes(part), 200);

    putStart(250); // the piece at 100 is now inside the start
    expect(receivedBytes(part), 250);

    putPiece(200, 220); // a short piece inside the start
    expect(receivedBytes(part), 250);
  }, timeout: limit);

  test('M-18e files with other names are not counted', () {
    putStart(70);
    putPiece(200, 300);
    putForeign();
    expect(receivedBytes(part), 170);
    expectForeignUntouched();
  }, timeout: limit);

  test(
    'M-19a pieces right after the start are joined one after another',
    () {
      putStart(100);
      putPiece(300, 400);
      putPiece(100, 200);
      putPiece(200, 300);
      joinPieces(part);
      expect(part.readAsBytesSync(), content.sublist(0, 400));
      expect(names(), <String>{partName});
    },
    timeout: limit,
  );

  test('M-19b a piece behind a gap waits', () {
    putStart(99); // one byte is missing
    putPiece(100, 200);
    putPiece(300, 350);
    joinPieces(part);
    expect(part.readAsBytesSync(), content.sublist(0, 99));
    expect(pieceAt(100).readAsBytesSync(), content.sublist(100, 200));
    expect(pieceAt(300).readAsBytesSync(), content.sublist(300, 350));
    expect(receivedBytes(part), 99 + 100 + 50);
  }, timeout: limit);

  test(
    'M-19c an unfinished piece does not pull the next one too early',
    () {
      putStart(100);
      putPiece(100, 140);
      putPiece(200, 300);
      joinPieces(part);
      expect(receivedBytes(part), 240);
      final start = part.readAsBytesSync();
      expect(start, content.sublist(0, start.length));
      expect(start.length, lessThanOrEqualTo(140));
      expect(pieceAt(200).readAsBytesSync(), content.sublist(200, 300));
    },
    timeout: limit,
  );

  test('M-19d joining leaves files with other names alone', () {
    putStart(100);
    putPiece(100, 200);
    putForeign();
    joinPieces(part);
    expect(part.readAsBytesSync(), content.sublist(0, 200));
    expectForeignUntouched();
  }, timeout: limit);

  test('M-19e positions are compared as numbers, not as text', () {
    final long = someBytes(1100);
    part.writeAsBytesSync(long.sublist(0, 900));
    pieceAt(900).writeAsBytesSync(long.sublist(900, 1000));
    pieceAt(1000).writeAsBytesSync(long.sublist(1000, 1100));
    joinPieces(part);
    expect(part.readAsBytesSync(), long);
    expect(names(), <String>{partName});
  }, timeout: limit);

  test(
    'M-20a joining stopped at any byte is finished by the next one',
    () {
      for (var written = 0; written <= 100; written++) {
        putStart(100 + written);
        putPiece(100, 200);
        putPiece(200, 260);
        expect(receivedBytes(part), 260, reason: 'before, $written written');
        joinPieces(part);
        expect(
          part.readAsBytesSync(),
          content.sublist(0, 260),
          reason: '$written bytes were written before the stop',
        );
        expect(receivedBytes(part), 260, reason: 'after, $written written');
      }
    },
    timeout: limit,
  );

  test('M-20b a piece inside the start does not shorten it', () {
    putStart(260);
    putPiece(100, 200);
    putPiece(200, 230);
    joinPieces(part);
    expect(part.readAsBytesSync(), content.sublist(0, 260));
  }, timeout: limit);

  test('M-20c joining twice changes nothing', () {
    putStart(150);
    putPiece(100, 200);
    putPiece(300, 400);
    joinPieces(part);
    joinPieces(part);
    expect(part.readAsBytesSync(), content.sublist(0, 200));
    expect(pieceAt(300).readAsBytesSync(), content.sublist(300, 400));
  }, timeout: limit);

  test(
    'M-21a discarding removes the start and all pieces, nothing else',
    () {
      putStart(100);
      putPiece(100, 200);
      putPiece(400, 430);
      putForeign();
      discardDownload(part);
      expect(names(), foreignNames.toSet());
      expectForeignUntouched();
      expect(receivedBytes(part), 0);
    },
    timeout: limit,
  );

  test('M-21b discarding removes pieces that have no start', () {
    putPiece(100, 200);
    putPiece(400, 430);
    discardDownload(part);
    expect(names(), isEmpty);
  }, timeout: limit);

  void putNames(List<String> wanted) {
    for (final name in wanted) {
      File('${folder.path}/$name').writeAsBytesSync(<int>[1, 2, 3]);
    }
  }

  test('M-22a pieces of installed and older versions are removed', () {
    putNames(<String>[
      '0.1.8.139.apk.part',
      '0.1.8.139.apk.part.1048576',
      '0.1.9.140.apk',
      '0.1.9.140.apk.part.1048576',
      '0.1.9.140.apk.part.2097152',
    ]);
    removeInstalledPackages(folder, installedVersionCode: 140);
    expect(names(), isEmpty);
  }, timeout: limit);

  test('M-22b of the newer versions only the newest keeps its pieces', () {
    final newest = <String>[
      '0.1.11.142.apk.part',
      '0.1.11.142.apk.part.1048576',
      '0.1.11.142.apk.part.36700160',
    ];
    putNames(<String>[
      '0.1.9.140.apk.part.1048576',
      '0.1.10.141.apk.part',
      '0.1.10.141.apk.part.1048576',
      ...newest,
    ]);
    removeInstalledPackages(folder, installedVersionCode: 140);
    expect(names(), newest.toSet());
  }, timeout: limit);

  test('M-22c the newest version may have pieces only', () {
    putNames(<String>[
      '0.1.10.141.apk',
      '0.1.10.141.apk.part.36700160',
      '0.1.11.142.apk.part.1048576',
    ]);
    removeInstalledPackages(folder, installedVersionCode: 140);
    expect(names(), <String>{'0.1.11.142.apk.part.1048576'});
  }, timeout: limit);

  test('M-22d version codes are compared as numbers', () {
    putNames(<String>[
      '0.1.9.99.apk.part.1048576',
      '0.1.10.100.apk.part.1048576',
    ]);
    removeInstalledPackages(folder, installedVersionCode: 98);
    expect(names(), <String>{'0.1.10.100.apk.part.1048576'});
  }, timeout: limit);
}
