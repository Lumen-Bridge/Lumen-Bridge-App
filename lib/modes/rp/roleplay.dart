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

final class RpScene {
  const RpScene({
    required this.card,
    this.role = '',
    this.scene = '',
    this.facts = const [],
  });
  final RpCard card;
  final String role, scene;
  final List<String> facts;
  static const roleLimit = 1000, sceneLimit = 4000, factsLimit = 4000;
  Map<String, Object?> toJson() => {
    'card': card.toJson(),
    'role': role,
    'scene': scene,
    'facts': facts,
  };

  static RpScene? parse(Map<String, Object?> raw) {
    final card = RpCard.parse(raw['card']);
    final role = raw['role'];
    final scene = raw['scene'];
    final facts = raw['facts'];
    if (raw.length != 4 ||
        card == null ||
        role is! String ||
        role.length > roleLimit ||
        scene is! String ||
        scene.length > sceneLimit ||
        facts is! List ||
        facts.any(
          (v) => v is! String || v.trim().isEmpty || v.contains('\n'),
        ) ||
        facts.join('\n').length > factsLimit) {
      return null;
    }
    return RpScene(
      card: card,
      role: role,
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
  String get version => '1.0.0';
  @override
  int get apiVersion => 1;
  @override
  int get schemaVersion => 1;

  static RpScene? read(ModeBinding? binding) =>
      binding?.id == key &&
          binding!.version == const Roleplay().version &&
          binding.schemaVersion == const Roleplay().schemaVersion
      ? RpScene.parse(binding.settings)
      : null;

  @override
  String instructions(Map<String, Object?> settings) {
    final game = RpScene.parse(settings);
    if (game == null) throw const FormatException('Invalid RP scene');
    final card = game.card;
    return [
      'Веди ролевую игру от лица персонажа «${card.name}». Отвечай на языке игрока. Описывай действия между звёздочками. Не решай за игрока, что он говорит, делает или чувствует.',
      if (card.description.isNotEmpty)
        'Характер и биография — ${card.description}',
      if (card.voice.isNotEmpty) 'Манера речи — ${card.voice}',
      if (game.role.isNotEmpty) 'Роль игрока — ${game.role}',
      if (card.greeting.isNotEmpty)
        'Уже показанное вступление, не повторяй его — ${card.greeting}',
      if (game.scene.isNotEmpty) 'Текущая сцена — ${game.scene}',
      if (game.facts.isNotEmpty) 'Закреплённые факты',
      for (final fact in game.facts) '• $fact',
    ].join('\n');
  }

  @override
  String examples(Map<String, Object?> settings) {
    final example = RpCard.parse(settings['card'])?.example ?? '';
    return example.isEmpty
        ? ''
        : 'Пример диалога для стиля, вне сюжета\n$example';
  }
}
