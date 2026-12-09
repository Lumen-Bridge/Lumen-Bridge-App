import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_support_migration.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lm_chat_support_');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('moves the old LM Chat support directory to Lumen Bridge', () async {
    final legacy = Directory('${root.path}/LM Chat/lm_chat');
    final current = Directory('${root.path}/Lumen Bridge/Lumen Bridge');
    await Directory('${legacy.path}/sync').create(recursive: true);
    await File('${legacy.path}/sync/peers.json').writeAsString('{"peers":[]}');
    await File('${legacy.path}/flutter_secure_storage.dat')
        .writeAsBytes([1, 2, 3]);

    await migrateLegacySupportDirectory(legacy: legacy, current: current);

    expect(await legacy.exists(), isFalse);
    expect(
      await File('${current.path}/sync/peers.json').readAsString(),
      '{"peers":[]}',
    );
    expect(
      await File('${current.path}/flutter_secure_storage.dat').readAsBytes(),
      [1, 2, 3],
    );
  });

  test('merges missing files without overwriting the new directory', () async {
    final legacy = Directory('${root.path}/LM Chat/lm_chat');
    final current = Directory('${root.path}/Lumen Bridge/Lumen Bridge');
    await Directory('${legacy.path}/sync').create(recursive: true);
    await File('${legacy.path}/sync/relay.json').writeAsString('old');
    await File('${legacy.path}/old-only.txt').writeAsString('legacy');
    await current.create(recursive: true);
    await File('${current.path}/keep.txt').writeAsString('new');
    await File('${current.path}/old-only.txt').writeAsString('newer');

    await migrateLegacySupportDirectory(legacy: legacy, current: current);

    expect(await File('${current.path}/keep.txt').readAsString(), 'new');
    expect(await File('${current.path}/old-only.txt').readAsString(), 'newer');
    expect(await File('${current.path}/sync/relay.json').readAsString(), 'old');
  });

  test('does nothing when the legacy directory is absent', () async {
    final current = Directory('${root.path}/Lumen Bridge/Lumen Bridge');
    await migrateLegacySupportDirectory(
      legacy: Directory('${root.path}/LM Chat/lm_chat'),
      current: current,
    );
    expect(await current.exists(), isFalse);
  });
}
