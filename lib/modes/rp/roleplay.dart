import 'dart:convert';

import '../chat_mode.dart';

/// The library key is device-local and never part of a chat snapshot.
final class RpCard {
  const RpCard({
    required this.name,
    this.description = '',
    this.voice = '',
    this.example = '',
    this.greeting = '',
  });
  final String name, description, voice, example, greeting;
  static const limits = {
    'name': 80,
    'description': 4000,
    'voice': 1000,
    'example': 2000,
    'greeting': 2000,
  };
  Map<String, String> toJson() => {
    'name': name,
    'description': description,
    'voice': voice,
    'example': example,
    'greeting': greeting,
  };

  RpCard copyWith({
    String? name,
    String? description,
    String? voice,
    String? example,
    String? greeting,
  }) => RpCard(
    name: name ?? this.name,
    description: description ?? this.description,
    voice: voice ?? this.voice,
    example: example ?? this.example,
    greeting: greeting ?? this.greeting,
  );

  static RpCard? parse(Object? raw) {
    if (raw is! Map || raw.keys.any((key) => !limits.containsKey(key))) {
      return null;
    }
    for (final entry in raw.entries) {
      final value = entry.value;
      if (value is! String || value.length > limits[entry.key]!) return null;
    }
    final name = raw['name'] as String?;
    if (name == null ||
        name.trim().isEmpty ||
        name.contains(RegExp(r'[\r\n]'))) {
      return null;
    }
    return RpCard(
      name: name,
      description: raw['description'] ?? '',
      voice: raw['voice'] ?? '',
      example: raw['example'] ?? '',
      greeting: raw['greeting'] ?? '',
    );
  }

  static Map<String, RpCard> library(Object? raw) {
    final cards = <String, RpCard>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        final id = entry.key;
        final card = parse(entry.value);
        if (id is String && id.isNotEmpty && card != null) cards[id] = card;
      }
    }
    return cards;
  }
}

/// A roleplay scene snapshot. [roleCard] is played by the model and the
/// optional [personaCard] is played by the user. The card library stays
/// device-local; only the selected cards are copied into the snapshot.
final class RpScene {
  const RpScene({
    required this.roleCard,
    this.personaCard,
    this.scene = '',
    this.facts = const [],
  });
  final RpCard roleCard;
  final RpCard? personaCard;
  final String scene;
  final List<String> facts;
  static const sceneLimit = 4000, factsLimit = 4000;

  Map<String, Object?> toJson() => {
    'roleCard': roleCard.toJson(),
    'personaCard': personaCard?.toJson(),
    'scene': scene,
    'facts': facts,
  };

  static RpScene? parse(Map<String, Object?> raw) {
    const keys = {'roleCard', 'personaCard', 'scene', 'facts'};
    if (raw.length != keys.length ||
        raw.keys.any((key) => !keys.contains(key))) {
      return null;
    }
    final roleCard = RpCard.parse(raw['roleCard']);
    final personaRaw = raw['personaCard'];
    final personaCard = personaRaw == null ? null : RpCard.parse(personaRaw);
    final scene = raw['scene'];
    final facts = raw['facts'];
    if (roleCard == null ||
        (personaRaw != null && personaCard == null) ||
        scene is! String ||
        scene.length > sceneLimit ||
        facts is! List ||
        facts.any(
          (value) =>
              value is! String || value.trim().isEmpty || value.contains('\n'),
        ) ||
        facts.join('\n').length > factsLimit) {
      return null;
    }
    return RpScene(
      roleCard: roleCard,
      personaCard: personaCard,
      scene: scene,
      facts: List<String>.unmodifiable(facts),
    );
  }

  /// Reads a schema v1 snapshot: `{card, role, scene, facts}`. The old free
  /// text "role" becomes the user's persona card so old chats keep their
  /// context after an explicit migration.
  static RpScene? parseLegacy(Object? raw) {
    if (raw is! Map) return null;
    const keys = {'card', 'role', 'scene', 'facts'};
    if (raw.length != keys.length ||
        raw.keys.any((key) => !keys.contains(key))) {
      return null;
    }
    final roleCard = RpCard.parse(raw['card']);
    final role = raw['role'];
    final scene = raw['scene'];
    final facts = raw['facts'];
    if (roleCard == null ||
        role is! String ||
        role.length > 1000 ||
        scene is! String ||
        scene.length > sceneLimit ||
        facts is! List ||
        facts.any(
          (value) =>
              value is! String || value.trim().isEmpty || value.contains('\n'),
        ) ||
        facts.join('\n').length > factsLimit) {
      return null;
    }
    final personaText = role.trim();
    return RpScene(
      roleCard: roleCard,
      personaCard: personaText.isEmpty
          ? null
          : RpCard(name: 'Персона', description: personaText),
      scene: scene,
      facts: List<String>.unmodifiable(facts),
    );
  }
}

final class Roleplay extends ChatMode {
  const Roleplay();
  static const key = 'builtin.rp';
  @override
  String get id => key;
  @override
  String get title => 'Ролевая игра';
  @override
  String get version => '2.0.0';
  @override
  int get apiVersion => 1;
  @override
  int get schemaVersion => 2;

  static const _legacyVersion = '1.0.0';
  static const _legacySchema = 1;

  /// Reads both the current scene and the legacy snapshot for read-only
  /// display. Generation still requires resolving the current binding or an
  /// explicit migration.
  static RpScene? read(ModeBinding? binding) {
    if (binding == null || binding.id != key || binding.isOpaque) return null;
    if (binding.version == const Roleplay().version &&
        binding.schemaVersion == const Roleplay().schemaVersion) {
      return RpScene.parse(binding.settings);
    }
    if (binding.version == _legacyVersion &&
        binding.schemaVersion == _legacySchema) {
      return RpScene.parseLegacy(binding.settings);
    }
    return null;
  }

  static RpScene _scene(Map<String, Object?> settings) {
    final game = RpScene.parse(settings) ?? RpScene.parseLegacy(settings);
    if (game == null) throw const FormatException('Invalid RP scene');
    return game;
  }

  @override
  Map<String, Object?>? migrateSettings(ModeBinding previous) {
    if (previous.id != key ||
        previous.version != _legacyVersion ||
        previous.schemaVersion != _legacySchema) {
      return null;
    }
    return RpScene.parseLegacy(previous.settings)?.toJson();
  }

  @override
  String instructions(Map<String, Object?> settings) {
    final game = _scene(settings);
    final card = game.roleCard;
    final persona = game.personaCard;
    return [
      'Веди ролевую игру от лица персонажа «${card.name}». Отвечай на языке игрока. Описывай действия между звёздочками. Не решай за игрока, что он говорит, делает или чувствует.',
      if (card.description.isNotEmpty)
        'Характер и биография роли — ${card.description}',
      if (card.voice.isNotEmpty) 'Манера речи роли — ${card.voice}',
      if (persona != null) ...[
        'Персонаж игрока — «${persona.name}».',
        if (persona.description.isNotEmpty)
          'Характер и биография персоны — ${persona.description}',
        if (persona.voice.isNotEmpty) 'Манера речи персоны — ${persona.voice}',
      ] else
        'Персонаж игрока не описан: не придумывай его имя, детали и не действуй от его лица.',
      if (card.greeting.isNotEmpty)
        'Уже показанное вступление, не повторяй его — ${card.greeting}',
      if (game.scene.isNotEmpty) 'Текущая сцена — ${game.scene}',
      if (game.facts.isNotEmpty) 'Закреплённые факты',
      for (final fact in game.facts) '• $fact',
    ].join('\n');
  }

  @override
  String examples(Map<String, Object?> settings) {
    final String example;
    try {
      example = _scene(settings).roleCard.example;
    } on FormatException {
      return '';
    }
    return example.isEmpty
        ? ''
        : 'Пример диалога для стиля, вне сюжета\n$example';
  }
}

/// Robust parser for a card returned by the in-app assistant. Models sometimes
/// wrap JSON in a Markdown fence or add a short sentence before it.
RpCard parseRpCardResponse(String text, {RpCard? fallback}) {
  var body = text.trim();
  if (body.isEmpty) {
    throw const FormatException('Модель вернула пустой ответ.');
  }
  final fence = RegExp(
    r'```(?:json)?\s*([\s\S]*?)```',
    caseSensitive: false,
  ).firstMatch(body);
  if (fence != null) body = fence.group(1)!.trim();
  final start = body.indexOf('{');
  final end = body.lastIndexOf('}');
  if (start >= 0 && end > start) body = body.substring(start, end + 1);
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } catch (_) {
    throw const FormatException('Модель вернула не JSON карточки.');
  }
  if (decoded is! Map) {
    throw const FormatException('Модель вернула не JSON карточки.');
  }
  final document = <String, Object?>{};
  if (fallback != null) document.addAll(fallback.toJson());
  for (final entry in decoded.entries) {
    final key = entry.key;
    if (key is! String || !RpCard.limits.containsKey(key)) {
      throw FormatException('Неизвестное поле карточки: $key');
    }
    final value = entry.value;
    if (value is! String) {
      throw FormatException('Поле $key должно быть строкой.');
    }
    document[key] = value.trim();
  }
  final card = RpCard.parse(document);
  if (card == null) {
    throw const FormatException(
      'Карточка не прошла проверку: проверьте имя и лимиты полей.',
    );
  }
  return card;
}
