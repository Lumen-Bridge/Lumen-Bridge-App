import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'json_mode.dart';

/// Only known package names can be requested. No URLs come from imported JSON.
class ModeCatalog {
  static const names = [
    'adventure',
    'detective',
    'world',
    'language',
    'review',
    'debate',
  ];
  static const _ref = String.fromEnvironment(
    'MODE_CATALOG_REF',
    defaultValue: 'feature/chat-modes',
  );
  static String _path(String name) => 'docs/modes/pack/$name.lumen-mode.json';

  static JsonMode _parse(String name, List<int> bytes) {
    final package = JsonMode.parse(bytes);
    if (package.id != 'lumen.$name') {
      throw const FormatException('Unexpected package ID');
    }
    return package;
  }

  static Future<List<JsonMode>> bundled() => Future.wait(
    names.map((name) async {
      final data = await rootBundle.load(_path(name));
      return _parse(name, Uint8List.sublistView(data));
    }),
  );

  static Future<JsonMode> _fetch(http.Client client, String name) async {
    final url = Uri.https(
      'raw.githubusercontent.com',
      '/Lumen-Bridge/Lumen-Bridge-App/refs/heads/$_ref/${_path(name)}',
    );
    final response = await client.send(
      http.Request('GET', url)..followRedirects = false,
    );
    if (response.statusCode != 200 ||
        (response.contentLength ?? 0) > JsonMode.maxBytes) {
      throw const FormatException('Package unavailable');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > JsonMode.maxBytes) {
        throw const FormatException('Package too large');
      }
      bytes.add(chunk);
    }
    return _parse(name, bytes.takeBytes());
  }

  static Future<({List<JsonMode> packages, int failed})> refresh(
    List<JsonMode> current, {
    http.Client? client,
  }) async {
    final network = client ?? http.Client();
    var failed = 0;
    try {
      final packages = await Future.wait(
        current.map((old) async {
          final name = names.singleWhere((n) => old.id == 'lumen.$n');
          try {
            final next = await _fetch(
              network,
              name,
            ).timeout(const Duration(seconds: 12));
            return next.newerThan(old) ? next : old;
          } on Exception {
            failed++;
            return old;
          }
        }),
      );
      return (packages: packages, failed: failed);
    } finally {
      if (client == null) network.close();
    }
  }
}
