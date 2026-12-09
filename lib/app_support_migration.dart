import 'dart:io';

/// Moves the old Windows support directory to the Lumen Bridge one.
///
/// `path_provider` derives the application support path from the executable's
/// CompanyName/ProductName. Renaming them changes
/// `%APPDATA%\LM Chat\lm_chat` to `%APPDATA%\Lumen Bridge\Lumen Bridge`, which
/// would otherwise hide the sync identity, relay state and secure storage.
/// Called once from `main()` before `AppState` touches the filesystem.
Future<void> migrateLegacySupportDirectory({
  Directory? legacy,
  Directory? current,
}) async {
  if (legacy == null || current == null) {
    if (!Platform.isWindows) return;
    final appData = Platform.environment['APPDATA'];
    if (appData == null || appData.isEmpty) return;
    final sep = Platform.pathSeparator;
    legacy ??= Directory('$appData${sep}LM Chat${sep}lm_chat');
    current ??= Directory('$appData${sep}Lumen Bridge${sep}Lumen Bridge');
  }

  final source = legacy;
  final target = current;
  if (!await source.exists()) return;
  if (!await target.exists()) {
    await target.parent.create(recursive: true);
    try {
      await source.rename(target.path);
      return;
    } on FileSystemException {
      // A file can be locked during an upgrade; fall back to copying below.
    }
  }
  await _copyMissing(source, target);
}

Future<void> _copyMissing(Directory from, Directory to) async {
  await to.create(recursive: true);
  await for (final entity in from.list(followLinks: false)) {
    final name = entity.uri.pathSegments.where((part) => part.isNotEmpty).last;
    final targetPath = '${to.path}${Platform.pathSeparator}$name';
    if (entity is Link) continue;
    if (entity is File) {
      final target = File(targetPath);
      if (!await target.exists()) await entity.copy(targetPath);
    } else if (entity is Directory) {
      await _copyMissing(entity, Directory(targetPath));
    }
  }
}
