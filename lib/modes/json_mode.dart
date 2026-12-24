import 'dart:convert';

import 'chat_mode.dart';

typedef ModeField = ({
  String id,
  String label,
  int limit,
  bool mandatory,
  String fallback,
});

void _check(bool ok) {
  if (!ok) throw const FormatException('Invalid mode package');
}

String _text(Object? value, int limit, {bool empty = false}) {
  if (value is! String ||
      value.runes.length > limit ||
      (!empty && value.trim().isEmpty) ||
      RegExp(
        r'[\x00-\x08\x0b\x0c\x0e-\x1f\u202a-\u202e\u2066-\u2069<>]|[\ud800-\udfff]',
        unicode: true,
      ).hasMatch(value)) {
    throw const FormatException('Invalid package text');
  }
  return value;
}

// jsonDecode silently keeps the last duplicate. Inspect quoted keys before
// decoding, including escaped spellings, and bound nesting even on bad input.
void _scan(String source) {
  final stack = <Set<String>>[];
  for (var i = 0; i < source.length; i++) {
    final c = source[i];
    if (c == '{' || c == '[') {
      _check(stack.length < 8);
      stack.add({});
    } else if (c == '}' || c == ']') {
      _check(stack.isNotEmpty);
      stack.removeLast();
    } else if (c == '"') {
      final start = i;
      while (++i < source.length && source[i] != '"') {
        if (source[i] == '\\') i++;
      }
      var j = i + 1;
      while (j < source.length && source.codeUnitAt(j) <= 32) {
        j++;
      }
      if (j < source.length && source[j] == ':') {
        _check(
          stack.isNotEmpty &&
              stack.last.add(
                jsonDecode(source.substring(start, i + 1)) as String,
              ),
        );
      }
    }
  }
}

final class JsonMode extends ChatMode {
  JsonMode._(
    this.id,
    this.version,
    this.title,
    this.fields,
    this.template,
    this.replies,
    this.source,
  );
  static const maxBytes = 256 * 1024;
  @override
  final String id;
  @override
  final String version;
  @override
  final String title;
  @override
  int get apiVersion => 1;
  @override
  int get schemaVersion => 1;
  final List<ModeField> fields;
  final String template;
  final List<String> replies;
  final String source;
  static final _slot = RegExp(r'\{\{([a-z][a-z0-9_]*)\}\}');

  static JsonMode parse(List<int> bytes) {
    _check(bytes.length <= maxBytes);
    final raw = utf8.decode(bytes);
    _scan(raw);
    final obj = jsonDecode(raw);
    if (obj is! Map<String, dynamic>) throw const FormatException();
    _check(
      obj.keys.every(
            const {
              'apiVersion',
              'id',
              'version',
              'name',
              'fields',
              'instructions',
              'quickReplies',
            }.contains,
          ) &&
          obj['apiVersion'] is int &&
          obj['apiVersion'] == 1,
    );
    final id = _text(obj['id'], 96);
    final version = _text(obj['version'], 32);
    final title = _text(obj['name'], 80);
    final template = _text(obj['instructions'], 65536);
    _check(
      RegExp(r'^[a-z][a-z0-9_-]*(\.[a-z][a-z0-9_-]*)+$').hasMatch(id) &&
          !id.startsWith('builtin.'),
    );
    _check(
      RegExp(r'^(0|[1-9]\d{0,8})(\.(0|[1-9]\d{0,8})){2}$').hasMatch(version),
    );
    final items = obj.containsKey('fields') ? obj['fields'] : [];
    final replies = obj.containsKey('quickReplies') ? obj['quickReplies'] : [];
    _check(
      items is List &&
          items.length <= 32 &&
          replies is List &&
          replies.length <= 16,
    );
    final keys = <String>{};
    final fields = <ModeField>[];
    for (final f in items as List) {
      if (f is! Map<String, dynamic>) throw const FormatException();
      _check(
        f.keys.every(
              const {
                'id',
                'label',
                'type',
                'required',
                'maxLength',
                'default',
              }.contains,
            ) &&
            f['type'] == 'text',
      );
      final key = _text(f['id'], 40);
      _check(RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(key) && keys.add(key));
      final limit = f['maxLength'];
      final mandatory = f['required'];
      if (limit is! int || limit < 1 || limit > 4096 || mandatory is! bool) {
        throw const FormatException();
      }
      fields.add((
        id: key,
        label: _text(f['label'], 100),
        limit: limit,
        mandatory: mandatory,
        fallback: f.containsKey('default')
            ? _text(f['default'], limit, empty: true)
            : '',
      ));
    }
    final rest = template.replaceAllMapped(_slot, (m) {
      _check(keys.contains(m[1]));
      return '';
    });
    _check(!rest.contains('{{') && !rest.contains('}}'));
    final texts = [for (final reply in replies as List) _text(reply, 256)];
    // Stable ordering for equality across export and re-import.
    final source = jsonEncode({
      'apiVersion': 1,
      'id': id,
      'version': version,
      'name': title,
      if (fields.isNotEmpty)
        'fields': [
          for (final f in fields)
            {
              'id': f.id,
              'type': 'text',
              'label': f.label,
              'required': f.mandatory,
              'maxLength': f.limit,
              if (f.fallback.isNotEmpty) 'default': f.fallback,
            },
        ],
      'instructions': template,
      if (texts.isNotEmpty) 'quickReplies': texts,
    });
    _check(utf8.encode(source).length <= maxBytes);
    return JsonMode._(
      id,
      version,
      title,
      List.unmodifiable(fields),
      template,
      List.unmodifiable(texts),
      source,
    );
  }

  static List<JsonMode> restore(Object? raw) {
    final list = <JsonMode>[];
    if (raw is List) {
      for (final entry in raw.whereType<String>()) {
        try {
          list.add(parse(utf8.encode(entry)));
        } on FormatException {
          continue;
        }
      }
    }
    return List.unmodifiable(list);
  }

  bool newerThan(JsonMode other) {
    final a = version.split('.'), b = other.version.split('.');
    for (var i = 0; i < 3; i++) {
      final diff = int.parse(a[i]) - int.parse(b[i]);
      if (diff != 0) return diff > 0;
    }
    return false;
  }

  ModeBinding snapshot(Map<String, String> values) => ModeBinding(
    id: id,
    version: version,
    schemaVersion: schemaVersion,
    settings: {'package': source, 'values': values},
  );

  @override
  String instructions(Map<String, Object?> settings) {
    final values = settings['values'];
    if (settings.length != 2 ||
        settings['package'] != source ||
        values is! Map ||
        values.length != fields.length) {
      throw const FormatException();
    }
    for (final f in fields) {
      final v = values[f.id];
      _check(
        v is String &&
            v.runes.length <= f.limit &&
            (!f.mandatory || v.trim().isNotEmpty),
      );
    }
    var remaining = 65536 - template.runes.length;
    return template.replaceAllMapped(_slot, (m) {
      final v = values[m[1]] as String;
      remaining += m[0]!.length - v.runes.length;
      _check(remaining >= 0);
      return v;
    });
  }
}
