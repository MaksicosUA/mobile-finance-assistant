import 'dart:io';
import 'dart:math';

/// The name a download is saved under: the delivered version, whose fourth
/// part is the Android `versionCode` (ADR 0013), and `.part` until all of it is
/// here and verified. A piece that came ahead of the rest has its place in the
/// file after that.
final RegExp _packageName = RegExp(
  r'^\d+\.\d+\.\d+\.(\d+)\.apk(\.part(\.\d+)?)?$',
);

/// Removes the packages in [updates] that have done their work (issue 0016).
///
/// A package no newer than the running build is installed or was passed over:
/// this build could not be running otherwise. A newer one stays, because
/// Android may still be reading it, and deleting it there is what issue 0010
/// was, and a part of it is worth continuing (issue 0017). When several are newer
/// only the newest can still be wanted.
///
/// Anything whose name this app would not have written is left alone. A file
/// that refuses to go is left for the next start.
void removeInstalledPackages(
  Directory updates, {
  required int? installedVersionCode,
  void Function(File file) delete = _delete,
}) {
  if (installedVersionCode == null || !updates.existsSync()) return;
  final packages = <(int, File)>[];
  for (final entry in updates.listSync(followLinks: false)) {
    if (entry is! File) continue;
    final match = _packageName.firstMatch(entry.uri.pathSegments.last);
    final versionCode = int.tryParse(match?.group(1) ?? '');
    if (versionCode != null) packages.add((versionCode, entry));
  }
  final newest = packages.fold(0, (code, entry) => max(code, entry.$1));
  for (final (versionCode, file) in packages) {
    if (versionCode == newest && versionCode > installedVersionCode) continue;
    try {
      delete(file);
    } on FileSystemException {
      continue;
    }
  }
}

void _delete(File file) => file.deleteSync();
