import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/core/store/secure_store_key_vault.dart';

void main() {
  final key = Uint8List.fromList(List.generate(32, (index) => 255 - index));

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('nothing is there until it is written', () async {
    expect(await const SecureStoreKeyVault().read(), isNull);
  });

  test('the same 32 bytes come back', () async {
    const vault = SecureStoreKeyVault();

    await vault.write(key);

    expect(await vault.read(), key);
    expect(await const SecureStoreKeyVault().read(), key);
  });

  test('an entry that is not a key is refused, not taken for none', () async {
    const vault = SecureStoreKeyVault();
    await vault.write(key);
    final all = await secureStoreKeyStorage.readAll();
    final name = all.keys.single;

    for (final broken in ['', 'not base64!', 'AAAA' * 100]) {
      FlutterSecureStorage.setMockInitialValues({name: broken});
      await expectLater(vault.read(), throwsFormatException, reason: broken);
    }
  });
}
