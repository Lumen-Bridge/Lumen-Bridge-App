import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/modes/chat_mode.dart';
import 'package:lm_chat/modes/mode_registry.dart';

class _Scene extends ChatMode {
  const _Scene({
    this.id = 'example.scene',
    this.apiVersion = 1,
    this.schemaVersion = 1,
    this.version = '1.0.0',
  });

  @override
  final String id;
  @override
  final int apiVersion;
  @override
  final int schemaVersion;
  @override
  final String version;

  @override
  String instructions(Map<String, Object?> settings) =>
      ((settings['scenes'] as List).first as Map)['place'] as String;
}

void main() {
  const scene = _Scene();
  final registry = ModeRegistry([scene]);

  test('only ordinary chat has no binding and contributes no instructions', () {
    final plain = ModeRegistry();
    expect(plain.modes, [ModeRegistry.plain]);
    expect(plain.bind(ModeRegistry.plain.id), isNull);
    expect(plain.resolve(null)!.instructions(const {}), isEmpty);
    expect(
      () => plain.bind(ModeRegistry.plain.id, settings: {'x': 1}),
      throwsArgumentError,
    );
    expect(() => plain.bind(scene.id), throwsArgumentError);
  });

  test('bad metadata and collisions cannot replace registered modes', () {
    for (final invalid in [
      scene,
      const _Scene(id: 'builtin.plain'),
      const _Scene(id: 'bad..id'),
      const _Scene(id: ''),
      const _Scene(version: ' '),
      const _Scene(schemaVersion: 0),
      const _Scene(apiVersion: 2),
    ]) {
      expect(() => ModeRegistry([scene, invalid]), throwsArgumentError);
    }
  });

  test('missing or incompatible plugins never silently become plain chat', () {
    final binding = registry.bind(scene.id)!;
    expect(registry.resolve(binding), same(scene));
    expect(ModeRegistry().resolve(binding), isNull);
    expect(
      ModeRegistry([const _Scene(schemaVersion: 2)]).resolve(binding),
      isNull,
    );
    expect(
      ModeRegistry([const _Scene(version: '2.0.0')]).resolve(binding),
      isNull,
    );
    expect(
      registry.resolve(
        ModeBinding(
          id: ModeRegistry.plain.id,
          version: '1.0.0',
          schemaVersion: 1,
          settings: {},
        ),
      ),
      isNull,
    );
  });

  test('parallel chats snapshot even shared nested editor values', () async {
    final place = {'place': 'forest'};
    final settings = {
      'scenes': [place],
    };
    final first = registry.bind(scene.id, settings: settings)!;
    place['place'] = 'river';
    final second = registry.bind(scene.id, settings: settings)!;
    settings['scenes']!.clear();
    Future<String> render(ModeBinding binding) => Future.microtask(
      () => registry.resolve(binding)!.instructions(binding.settings),
    );
    expect(await Future.wait([render(first), render(second)]), [
      'forest',
      'river',
    ]);
    final scenes = first.settings['scenes'] as List;
    expect(() => first.settings.clear(), throwsUnsupportedError);
    expect(() => scenes.clear(), throwsUnsupportedError);
    expect(() => (scenes.first as Map).clear(), throwsUnsupportedError);
  });

  test('rejects non-JSON and recursive settings', () {
    final cycle = <Object?>[];
    cycle.add(cycle);
    for (final value in [
      Object(),
      double.nan,
      {1: 'bad'},
      cycle,
    ]) {
      expect(
        () => registry.bind(scene.id, settings: {'value': value}),
        throwsFormatException,
      );
    }
  });
}
