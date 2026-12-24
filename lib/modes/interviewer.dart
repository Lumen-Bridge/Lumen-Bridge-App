import 'chat_mode.dart';

/// Small, built-in example requiring no additional provider capabilities.
final class Interviewer extends ChatMode {
  const Interviewer();
  @override
  String get id => 'builtin.interviewer';
  @override
  String get title => 'Интервьюер';
  @override
  String get fieldKey => 'topic';
  @override
  String get fieldLabel => 'Тема интервью';
  @override
  int get apiVersion => 1;
  @override
  String get version => '1.0.0';
  @override
  int get schemaVersion => 1;
  @override
  String instructions(Map<String, Object?> settings) {
    final topic = settings[fieldKey];
    if (settings.length != 1 ||
        topic is! String ||
        topic.trim().isEmpty ||
        topic.length > fieldLimit) {
      throw const FormatException('Invalid topic');
    }
    return 'Проведи интервью по теме «${topic.trim()}». Задавай по одному вопросу, жди ответа и учитывай предыдущие ответы. Отвечай на языке пользователя.';
  }
}
