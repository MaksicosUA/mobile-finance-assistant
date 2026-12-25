import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import 'store_key_vault.dart';

/// One step in how the store is laid out. Its number is its place in the list,
/// counted from 1.
final class StoreStep {
  const StoreStep(this.statements);

  final List<String> statements;
}

enum StoreProblem {
  /// This build has a database library that would write plain text.
  noEncryption,

  /// The key storage did not answer, did not keep the key, or gave something
  /// that is no key.
  keyUnavailable,

  /// There is a store and no key to it.
  keyLost,

  /// Another key's store, or a damaged one: nobody can tell the two apart.
  unreadable,

  /// Written by a newer version of the app.
  newerVersion,

  /// A step could not be carried out. The store is as it was before.
  stepFailed,

  /// The phone would not create, read or write the file.
  storageUnavailable,

  /// A `double`, or a type the store does not keep.
  valueRefused,

  /// A statement that is wrong, breaks a rule of its table or is not allowed.
  statementRefused,
}

/// Says what went wrong and nothing else.
///
/// The library's own exception carries the statement and its values, so the key
/// and people's amounts. It never leaves this file (ADR 0040).
final class StoreException implements Exception {
  const StoreException(this.problem);

  final StoreProblem problem;

  @override
  String toString() => 'StoreException: ${problem.name}';
}

/// What the database library of this build can do.
class StoreEngine {
  const StoreEngine();

  /// Whether it encrypts. One that does not ignores a key without a word.
  bool hasEncryption() {
    final database = sqlite3.openInMemory();
    try {
      return database.select('PRAGMA cipher').isNotEmpty;
    } on SqliteException {
      return false;
    } finally {
      database.close();
    }
  }
}

/// The encrypted database on the phone.
///
/// A file that does not open is refused and left exactly as it is. Only what is
/// left of an unfinished creation, a file of its own, is ever cleared away.
final class EncryptedStore {
  EncryptedStore._(this._database, this.version);

  /// Opens the store in [file], or creates it, and brings it up to [steps].
  ///
  /// Throws nothing but a [StoreException].
  static Future<EncryptedStore> open({
    required File file,
    required StoreKeyVault keys,
    required List<StoreStep> steps,
    StoreEngine engine = const StoreEngine(),
  }) async {
    if (!engine.hasEncryption()) {
      throw const StoreException(StoreProblem.noEncryption);
    }
    var key = await _readKey(keys);
    return _guarded(StoreProblem.unreadable, () async {
      final kind = FileSystemEntity.typeSync(file.path);
      if (kind == FileSystemEntityType.notFound) {
        // A journal without its store is what is left of a store.
        if (_journalOf(file).existsSync()) {
          throw const StoreException(StoreProblem.unreadable);
        }
        key ??= await _makeKey(keys);
        _create(file, key!, steps);
      } else if (kind != FileSystemEntityType.file) {
        throw const StoreException(StoreProblem.storageUnavailable);
      } else if (key == null) {
        throw const StoreException(StoreProblem.keyLost);
      }
      final version = _versionOf(file, key!);
      if (version > steps.length) {
        throw const StoreException(StoreProblem.newerVersion);
      }
      final database = _connect(file, key!, OpenMode.readWrite);
      try {
        _carryOut(database, steps, from: version);
        return EncryptedStore._(database, steps.length);
      } on Object {
        database.close();
        rethrow;
      }
    });
  }

  final Database _database;

  /// The number of the last step that was carried out, 0 without any.
  final int version;

  bool _closed = false;
  bool _writing = false;

  /// Why the write under way must not be kept, although its action went on.
  Object? _spoiled;

  /// Carries out one statement, whole or not at all.
  void execute(String sql, [List<Object?> values = const []]) {
    _run(sql, values);
  }

  /// The rows [sql] gives, by the names of their columns.
  List<Map<String, Object?>> select(
    String sql, [
    List<Object?> values = const [],
  ]) => _run(sql, values);

  /// Keeps everything [action] does, or nothing of it.
  T write<T>(T Function() action) {
    _requireOpen();
    if (_writing) {
      final error = StateError('A write cannot begin inside another one.');
      _spoiled ??= error;
      throw error;
    }
    _guardedSync(() => _database.execute('BEGIN IMMEDIATE'));
    _writing = true;
    _spoiled = null;
    try {
      final result = action();
      if (result is Future) {
        // Whatever it does after its first pause would be outside the write.
        unawaited(result.then<void>((_) {}, onError: (_) {}));
        throw StateError('A write cannot wait for anything.');
      }
      if (_spoiled case final spoiled?) throw spoiled;
      _guardedSync(() => _database.execute('COMMIT'));
      return result;
    } on Object {
      _rollBack(_database);
      rethrow;
    } finally {
      _writing = false;
      _spoiled = null;
    }
  }

  void close() {
    if (_closed) return;
    if (_writing) throw StateError('A store cannot close inside a write.');
    _closed = true;
    _database.close();
  }

  void _requireOpen() {
    if (_closed) throw StateError('The store is closed.');
  }

  List<Map<String, Object?>> _run(String sql, List<Object?> values) {
    _requireOpen();
    if (_spoiled case final spoiled?) throw spoiled;
    if (!values.every(_isKept)) {
      throw const StoreException(StoreProblem.valueRefused);
    }
    try {
      return _guardedSync(() => _single(_database, sql, values));
    } on StoreException catch (error) {
      // Some failures end the whole transaction. What followed would then be
      // kept on its own.
      if (_writing && _database.autocommit) _spoiled ??= error;
      rethrow;
    }
  }

  static Future<Uint8List?> _readKey(StoreKeyVault keys) async {
    final Uint8List? key;
    try {
      key = await keys.read();
    } on Object {
      throw const StoreException(StoreProblem.keyUnavailable);
    }
    if (key != null && key.length != _keyLength) {
      throw const StoreException(StoreProblem.keyUnavailable);
    }
    return key;
  }

  /// A new key, in its place before anything is written with it.
  static Future<Uint8List> _makeKey(StoreKeyVault keys) async {
    final random = Random.secure();
    final key = Uint8List.fromList(
      List.generate(_keyLength, (_) => random.nextInt(256)),
    );
    try {
      await keys.write(Uint8List.fromList(key));
    } on Object {
      throw const StoreException(StoreProblem.keyUnavailable);
    }
    final kept = await _readKey(keys);
    if (kept == null || _hex(kept) != _hex(key)) {
      throw const StoreException(StoreProblem.keyUnavailable);
    }
    return key;
  }

  /// Builds a new store beside its place and moves it there once it is whole.
  static void _create(File file, Uint8List key, List<StoreStep> steps) {
    file.parent.createSync(recursive: true);
    final draft = _draftOf(file);
    _clear(draft);
    try {
      final database = _connect(draft, key, OpenMode.readWriteCreate);
      try {
        // Without a word written an empty store would be an empty file.
        database.execute('PRAGMA application_id = $_applicationId');
        _carryOut(database, steps, from: 0);
      } finally {
        database.close();
      }
      draft.renameSync(file.path);
    } on Object {
      _clear(draft);
      rethrow;
    }
  }

  /// Proves that [key] opens [file] without touching it, and tells its version.
  static int _versionOf(File file, Uint8List key) {
    final journal = _journalOf(file);
    if (!journal.existsSync()) {
      return _look(_connect(file, key, OpenMode.readOnly, untouched: true));
    }
    // The app was closed in the middle of a write, and opening undoes it. With
    // a wrong key that would ruin the file, so it is tried on a copy.
    final draft = _draftOf(file);
    _clear(draft);
    try {
      file.copySync(draft.path);
      journal.copySync(_journalOf(draft).path);
      return _look(_connect(draft, key, OpenMode.readWrite));
    } finally {
      _clear(draft);
    }
  }

  static int _look(Database database) {
    try {
      database.select('SELECT count(*) FROM sqlite_schema');
      // An emptied file, even one of a single byte, passes for a new database.
      // Taking it for one would show someone that all they had is gone.
      final mark = database
          .select('PRAGMA application_id')
          .single
          .values
          .single;
      if (mark != _applicationId) {
        throw const StoreException(StoreProblem.unreadable);
      }
      return database.userVersion;
    } finally {
      database.close();
    }
  }

  static Database _connect(
    File file,
    Uint8List key,
    OpenMode mode, {
    bool untouched = false,
  }) {
    final address = Uri.file(
      file.absolute.path,
    ).replace(queryParameters: untouched ? const {'immutable': '1'} : null);
    final database = sqlite3.open(address.toString(), uri: true, mode: mode);
    try {
      database
        ..execute("PRAGMA cipher = 'chacha20'")
        ..execute("PRAGMA key = 'raw:${_hex(key)}'")
        // What does not fit in memory would otherwise go to files of its own.
        ..execute('PRAGMA temp_store = MEMORY')
        ..execute('PRAGMA foreign_keys = ON')
        ..execute('PRAGMA synchronous = FULL');
      return database;
    } on Object {
      database.close();
      rethrow;
    }
  }

  /// Carries out the steps after [from], all of them or none.
  static void _carryOut(
    Database database,
    List<StoreStep> steps, {
    required int from,
  }) {
    if (from == steps.length) return;
    try {
      database.execute('BEGIN IMMEDIATE');
      for (final step in steps.skip(from)) {
        for (final statement in step.statements) {
          _single(database, statement, const []);
          if (database.autocommit) {
            throw const StoreException(StoreProblem.stepFailed);
          }
        }
      }
      database
        ..execute('PRAGMA user_version = ${steps.length}')
        ..execute('COMMIT');
    } on Object catch (error) {
      _rollBack(database);
      final problem = _problemOf(error, StoreProblem.stepFailed);
      throw StoreException(
        problem == StoreProblem.statementRefused ||
                problem == StoreProblem.valueRefused
            ? StoreProblem.stepFailed
            : problem,
      );
    }
  }

  static List<Map<String, Object?>> _single(
    Database database,
    String sql,
    List<Object?> values,
  ) {
    if (_forbidden.hasMatch(sql.replaceFirst(_leading, ''))) {
      throw const StoreException(StoreProblem.statementRefused);
    }
    final statement = database.prepare(sql, checkNoTail: true);
    try {
      final rows = [
        for (final row in statement.select(values))
          {for (final name in row.keys) name: row[name]},
      ];
      if (rows.any((row) => row.values.any((value) => value is double))) {
        throw const StoreException(StoreProblem.valueRefused);
      }
      return rows;
    } finally {
      statement.close();
    }
  }

  static void _rollBack(Database database) {
    if (database.autocommit) return;
    try {
      database.execute('ROLLBACK');
    } on SqliteException {
      // Nothing was committed, so the next opening undoes it.
    }
  }

  /// Removes what is left of an unfinished creation or of a tried copy.
  static void _clear(File draft) {
    for (final file in [draft, _journalOf(draft)]) {
      if (file.existsSync()) file.deleteSync();
    }
  }

  static File _draftOf(File file) => File('${file.path}.new');

  static File _journalOf(File file) => File('${file.path}-journal');

  static String _hex(Uint8List bytes) =>
      [for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')].join();

  static bool _isKept(Object? value) => switch (value) {
    null || int() || Uint8List() => true,
    // Half of a character cannot be written down and would come back changed.
    String() => !_halfCharacter.hasMatch(value),
    _ => false,
  };

  static Future<T> _guarded<T>(
    StoreProblem otherwise,
    Future<T> Function() work,
  ) async {
    try {
      return await work();
    } on Object catch (error) {
      throw StoreException(_problemOf(error, otherwise));
    }
  }

  static T _guardedSync<T>(T Function() work) {
    try {
      return work();
    } on Object catch (error) {
      throw StoreException(_problemOf(error, StoreProblem.statementRefused));
    }
  }

  static StoreProblem _problemOf(Object error, StoreProblem otherwise) =>
      switch (error) {
        StoreException(:final problem) => problem,
        FileSystemException() => StoreProblem.storageUnavailable,
        SqliteException(:final extendedResultCode, :final resultCode) =>
          _damaged.contains(extendedResultCode) || _damaged.contains(resultCode)
              ? StoreProblem.unreadable
              : _outOfReach.contains(resultCode)
              ? StoreProblem.storageUnavailable
              : otherwise,
        _ => otherwise,
      };
}

const int _keyLength = 32;

/// Marks the file as this app's: "MFA1" in letters.
const int _applicationId = 0x4d464131;

/// CORRUPT, NOTADB, and the two read errors that mean altered bytes.
const Set<int> _damaged = {11, 26, 8202, 8458};

/// BUSY, LOCKED, READONLY, IOERR, FULL and CANTOPEN.
const Set<int> _outOfReach = {5, 6, 8, 10, 13, 14};

/// Spaces, comments and empty statements before the first word.
final RegExp _leading = RegExp(
  r'^(?:[\s;\uFEFF]|--[^\n]*(?:\n|$)|/\*[\s\S]*?\*/)+',
);

/// Statements that would end a write early, change how the file is kept, or
/// write a copy of it elsewhere.
final RegExp _forbidden = RegExp(
  r'^(?:BEGIN|COMMIT|END|ROLLBACK|SAVEPOINT|RELEASE|PRAGMA|ATTACH|DETACH|VACUUM)\b',
  caseSensitive: false,
);

final RegExp _halfCharacter = RegExp(
  r'[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]',
);
