import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/app/app.dart';
import 'package:mobile_finance_assistant/app/settings/app_settings.dart';
import 'package:mobile_finance_assistant/app/settings/app_settings_controller.dart';
import 'package:mobile_finance_assistant/features/app_update/application/app_update_controller.dart';
import 'package:mobile_finance_assistant/features/app_update/data/app_update_installer.dart';
import 'package:mobile_finance_assistant/features/app_update/data/downloaded_updates.dart';
import 'package:mobile_finance_assistant/features/auth/application/auth_controller.dart';

/// Packages the app downloaded for itself, and what is left of them once the
/// new version runs (issue 0016). The files are real, in a temporary folder.
void main() {
  late Directory cache;
  late Directory updates;

  setUp(() {
    cache = Directory.systemTemp.createTempSync('mfa_updates_');
    updates = Directory('${cache.path}/updates')..createSync();
  });

  tearDown(() => cache.deleteSync(recursive: true));

  File package(int versionCode) =>
      File('${updates.path}/0.1.9.$versionCode.apk')
        ..writeAsBytesSync(const [1, 2, 3]);

  List<String> left() =>
      [for (final entry in updates.listSync()) entry.uri.pathSegments.last]
        ..sort();

  test('every package up to the running version is removed', () {
    package(100);
    package(110);
    package(120);

    removeInstalledPackages(updates, installedVersionCode: 120);

    expect(updates.listSync(), isEmpty);
  });

  test('a newer package stays: Android may still be reading it', () {
    package(130);

    removeInstalledPackages(updates, installedVersionCode: 120);

    expect(left(), ['0.1.9.130.apk']);
  });

  test('of several newer packages only the newest stays', () {
    package(110);
    package(130);
    package(140);

    removeInstalledPackages(updates, installedVersionCode: 120);

    expect(left(), ['0.1.9.140.apk']);
  });

  test('an unfinished download goes and stays by the same rule', () {
    for (final code in [100, 120, 130, 140]) {
      File('${updates.path}/0.1.9.$code.apk.part').writeAsBytesSync(const [1]);
    }
    package(130);
    package(140);

    removeInstalledPackages(updates, installedVersionCode: 120);

    expect(left(), ['0.1.9.140.apk', '0.1.9.140.apk.part']);
  });

  test('versions are compared as numbers, not as letters', () {
    package(999);
    package(9999);
    package(10001);

    removeInstalledPackages(updates, installedVersionCode: 1000);

    expect(left(), ['0.1.9.10001.apk']);
  });

  test('what is not a package of ours is left alone', () {
    for (final name in [
      'notes.txt',
      'latest.apk',
      '0.1.9.apk',
      '0.1.9.100.apk.tmp',
      'x0.1.9.100.apk',
    ]) {
      File('${updates.path}/$name').writeAsStringSync('kept');
    }
    Directory('${updates.path}/0.1.9.100.apk').createSync();

    removeInstalledPackages(updates, installedVersionCode: 120);

    // Five files and the folder.
    expect(updates.listSync(), hasLength(6));
    expect(Directory('${updates.path}/0.1.9.100.apk').existsSync(), isTrue);
  });

  test('nothing beside the folder is touched', () {
    final export = File('${cache.path}/exports/0.1.9.100.apk')
      ..createSync(recursive: true);
    final snapshot = File('${cache.path}/0.1.9.100.apk')..createSync();
    package(100);

    removeInstalledPackages(updates, installedVersionCode: 120);

    expect(left(), isEmpty);
    expect(export.existsSync(), isTrue);
    expect(snapshot.existsSync(), isTrue);
  });

  test('an empty or a missing folder is a normal state', () {
    removeInstalledPackages(updates, installedVersionCode: 120);
    updates.deleteSync();
    removeInstalledPackages(updates, installedVersionCode: 120);

    expect(updates.existsSync(), isFalse);
  });

  test('one package that will not go does not keep the others', () {
    package(100);
    package(110);
    package(120);

    removeInstalledPackages(
      updates,
      installedVersionCode: 120,
      delete: (file) {
        if (file.path.endsWith('.110.apk')) {
          throw const FileSystemException('synthetic refusal');
        }
        file.deleteSync();
      },
    );

    expect(left(), ['0.1.9.110.apk']);
  });

  test('a build that does not know its version removes nothing', () {
    package(100);

    removeInstalledPackages(updates, installedVersionCode: null);

    expect(left(), ['0.1.9.100.apk']);
  });

  testWidgets('opening the app cleans up with nobody signed in', (
    tester,
  ) async {
    package(100);
    package(130);

    await _openApp(tester, _Folder(() async => updates));

    expect(left(), ['0.1.9.130.apk']);
  });

  testWidgets('the app opens when the folder cannot be read', (tester) async {
    package(100);

    await _openApp(
      tester,
      _Folder(() async => throw const FileSystemException('synthetic')),
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(Scaffold), findsWidgets);
    expect(left(), ['0.1.9.100.apk']);
  });
}

Future<void> _openApp(WidgetTester tester, AppUpdateInstaller installer) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        initialAppSettingsProvider.overrideWithValue(const AppSettings()),
        authControllerProvider.overrideWith(_SignedOutAuth.new),
        installedVersionCodeProvider.overrideWithValue(120),
        appUpdateInstallerProvider.overrideWithValue(installer),
      ],
      child: const FinanceApp(),
    ),
  );
  // The synthetic Home answers after 350 ms, and its timer must not outlive the
  // test.
  await tester.pump(const Duration(seconds: 1));
  await tester.pump();
}

final class _SignedOutAuth extends AuthController {
  @override
  AuthState build() => const AuthSignedOut();
}

/// Only the folder is asked for at start-up; anything else is a mistake.
final class _Folder implements AppUpdateInstaller {
  _Folder(this._folder);

  final Future<Directory> Function() _folder;

  @override
  Future<Directory> downloadDirectory() => _folder();

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
