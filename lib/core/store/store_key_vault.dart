import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the key of the phone's store lives.
///
/// There is no way to replace or delete a key here: without it the file it
/// belongs to can never be read again (ADR 0040).
abstract interface class StoreKeyVault {
  /// The key, or null when none has been written yet.
  Future<Uint8List?> read();

  Future<void> write(Uint8List key);
}

/// Keeps the key in the platform's secure storage, in a namespace of its own.
final class SecureStoreKeyVault implements StoreKeyVault {
  const SecureStoreKeyVault({
    this._storage = const FlutterSecureStorage(
      aOptions: AndroidOptions(
        // A storage that cannot be read must say so and not start over empty.
        resetOnError: false,
        storageNamespace: 'mobile_finance_assistant_store_v1',
      ),
    ),
  });

  static const String _name = 'store.key.v1';

  final FlutterSecureStorage _storage;

  @override
  Future<Uint8List?> read() async {
    final written = await _storage.read(key: _name);
    if (written == null) return null;
    try {
      return base64Decode(written);
    } on FormatException {
      // The original carries what it could not read, which is the key.
      throw const FormatException('The stored key cannot be read.');
    }
  }

  @override
  Future<void> write(Uint8List key) async {
    if (await _storage.read(key: _name) != null) {
      throw StateError('A stored key is never replaced.');
    }
    await _storage.write(key: _name, value: base64Encode(key));
  }
}
