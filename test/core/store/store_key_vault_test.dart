import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/core/store/encrypted_store.dart';
import 'package:mobile_finance_assistant/core/store/store_key_vault.dart';

const Timeout limit = Timeout(Duration(seconds: 20));
const String keyName = 'store.key.v1';
const FlutterSecureStorage storage = FlutterSecureStorage();

final Uint8List keyA = Uint8List.fromList(
  List<int>.generate(32, (int i) => (i * 37 + 11) & 0xFF),
);
final Uint8List keyB = Uint8List.fromList(
  List<int>.generate(32, (int i) => (i * 53 + 200) & 0xFF),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const SecureStoreKeyVault vault = SecureStoreKeyVault(storage: storage);

  void fillStorage(Map<String, String> values) {
    // A growable copy: the replacement may write into the given map.
    FlutterSecureStorage.setMockInitialValues(Map<String, String>.of(values));
  }

  setUp(() => fillStorage(<String, String>{}));

  Future<Object?> errorOf(Future<Object?> Function() call) async {
    try {
      await call();
    } catch (e) {
      return e;
    }
    return null;
  }

  test('H-57 an empty storage has no key', () async {
    expect(await vault.read(), isNull);
    expect(await storage.readAll(), isEmpty);
  }, timeout: limit);

  test('H-58a a key is stored as base64 under its name', () async {
    await vault.write(keyA);
    expect(await storage.readAll(), <String, String>{
      keyName: base64Encode(keyA),
    });
    expect(await vault.read(), keyA);
    // Another vault, made without arguments, sees the same key.
    expect(await const SecureStoreKeyVault().read(), keyA);
  }, timeout: limit);

  test('H-58b keys of extreme bytes come back the same', () async {
    for (final int byte in <int>[0x00, 0xFF, 0xFB]) {
      fillStorage(<String, String>{});
      final Uint8List key = Uint8List(32)..fillRange(0, 32, byte);
      await vault.write(key);
      expect(await storage.read(key: keyName), base64Encode(key));
      expect(await vault.read(), key);
    }
  }, timeout: limit);

  test('H-58c a key stored earlier is read', () async {
    fillStorage(<String, String>{keyName: base64Encode(keyB)});
    expect(await vault.read(), keyB);
  }, timeout: limit);

  test('H-59a a stored key is never replaced', () async {
    await vault.write(keyA);
    for (final Uint8List key in <Uint8List>[keyB, keyA]) {
      expect(await errorOf(() => vault.write(key)), isA<StateError>());
      expect(await storage.readAll(), <String, String>{
        keyName: base64Encode(keyA),
      });
    }
    expect(await vault.read(), keyA);
  }, timeout: limit);

  test('H-59b strange content is not replaced by a new key', () async {
    fillStorage(<String, String>{keyName: '%%% not a key %%%'});
    // The kind of the error is not promised for this content.
    expect(await errorOf(() => vault.write(keyA)), isNotNull);
    expect(await storage.readAll(), <String, String>{
      keyName: '%%% not a key %%%',
    });
  }, timeout: limit);

  test('H-60a strange content is an error and not a missing key', () async {
    for (final String content in <String>[
      '%%% not a key %%%',
      'ключ',
      'abc',
      '${base64Encode(keyA)}!',
    ]) {
      fillStorage(<String, String>{keyName: content});
      expect(
        await errorOf(() => vault.read()),
        isA<FormatException>(),
        reason: content,
      );
      expect(await storage.readAll(), <String, String>{keyName: content});
    }
  }, timeout: limit);

  test('H-60b empty or short content is not a missing key', () async {
    for (final String content in <String>[
      '',
      base64Encode(keyA.sublist(0, 31)),
    ]) {
      fillStorage(<String, String>{keyName: content});
      // Either a FormatException or bytes, but never null.
      Uint8List? answer;
      Object? error;
      try {
        answer = await vault.read();
      } catch (e) {
        error = e;
      }
      if (error == null) {
        expect(answer, isNotNull, reason: '"$content"');
      } else {
        expect(error, isA<FormatException>(), reason: '"$content"');
      }
    }
  }, timeout: limit);

  test('H-61a a refused write does not reveal the keys', () async {
    await vault.write(keyA);
    final String text = '${await errorOf(() => vault.write(keyB))}';
    for (final Uint8List key in <Uint8List>[keyA, keyB]) {
      expect(text, isNot(contains(base64Encode(key))));
      expect(text, isNot(contains(key.join(', '))));
    }
  }, timeout: limit);

  test('H-61b strange content is not repeated in the message', () async {
    // A real key with one spoiled character is still a secret.
    final String spoiled = '${base64Encode(keyA).substring(0, 42)}!=';
    fillStorage(<String, String>{keyName: spoiled});
    final Object? error = await errorOf(() => vault.read());
    expect(error, isA<FormatException>());
    expect('$error', isNot(contains(spoiled)));
    expect('$error', isNot(contains(spoiled.substring(0, 12))));
    expect('$error', isNot(contains(spoiled.substring(30, 42))));
  }, timeout: limit);

  test('H-62 other entries of the storage are not touched', () async {
    fillStorage(<String, String>{'other.entry': 'keep me'});
    expect(await vault.read(), isNull);
    await vault.write(keyA);
    expect(await vault.read(), keyA);
    expect(await storage.readAll(), <String, String>{
      'other.entry': 'keep me',
      keyName: base64Encode(keyA),
    });
  }, timeout: limit);

  group('together with the base', () {
    late Directory root;
    late File base;
    final List<EncryptedStore> opened = <EncryptedStore>[];

    setUp(() {
      root = Directory.systemTemp.createTempSync('store_key_vault_test_');
      base = File('${root.path}/store.db');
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

    Future<EncryptedStore> openStore() async {
      final EncryptedStore store = await EncryptedStore.open(
        file: base,
        keys: vault,
        steps: const <StoreStep>[
          StoreStep(<String>['CREATE TABLE notes (body TEXT) STRICT']),
        ],
      );
      opened.add(store);
      return store;
    }

    Future<void> seedBase() async {
      final EncryptedStore store = await openStore();
      store.execute('INSERT INTO notes VALUES (?)', <Object?>['kept']);
      store.close();
    }

    test('H-63a a base opens again with the stored key', () async {
      await seedBase();
      // A copy, because the replacement may hand out its own map.
      final Map<String, String> stored = Map<String, String>.of(
        await storage.readAll(),
      );
      expect(stored.keys, <String>[keyName]);
      expect(base64Decode(stored[keyName]!), hasLength(32));
      final EncryptedStore again = await openStore();
      expect(again.select('SELECT body FROM notes'), <Map<String, Object?>>[
        <String, Object?>{'body': 'kept'},
      ]);
      expect(await storage.readAll(), stored);
    }, timeout: limit);

    test('H-63b a spoiled stored key is refused and nothing changes', () async {
      await seedBase();
      final Uint8List before = base.readAsBytesSync();
      fillStorage(<String, String>{keyName: '%%% not a key %%%'});
      expect(
        await errorOf(openStore),
        isA<StoreException>().having(
          (StoreException e) => e.problem,
          'problem',
          StoreProblem.keyUnavailable,
        ),
      );
      expect(base.readAsBytesSync(), before);
      expect(await storage.readAll(), <String, String>{
        keyName: '%%% not a key %%%',
      });
    }, timeout: limit);

    test('H-63c a wiped storage is a lost key and gets no new one', () async {
      await seedBase();
      final Uint8List before = base.readAsBytesSync();
      fillStorage(<String, String>{});
      expect(
        await errorOf(openStore),
        isA<StoreException>().having(
          (StoreException e) => e.problem,
          'problem',
          StoreProblem.keyLost,
        ),
      );
      expect(base.readAsBytesSync(), before);
      expect(await storage.readAll(), isEmpty);
    }, timeout: limit);
  });
}
