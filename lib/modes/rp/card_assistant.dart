import 'dart:convert';

import 'roleplay.dart';

/// System prompt for the card editor assistant. The reply must be a single
/// JSON object matching [RpCard.limits] so [parseRpCardResponse] can validate
/// it before touching the form.
String rpCardAssistantSystem({required bool persona}) {
  final limits = RpCard.limits.entries
      .map((entry) => '${entry.key} — ${entry.value}')
      .join(', ');
  return [
    'Ты помощник по карточкам персонажей для ролевых игр.',
    'Верни только один JSON-объект без пояснений и без Markdown.',
    'Поля карточки: name (обязательное), description, voice, example, greeting.',
    'Лимиты символов: $limits.',
    if (persona)
      'Это карточка персоны игрока: заполняй name, description и voice; поля greeting и example оставь пустыми.'
    else
      'Это карточка роли для ИИ: заполни все поля по описанию пользователя.',
    'Пиши по-русски, если пользователь не просит другой язык.',
  ].join('\n');
}

String rpCardAssistantPrompt({
  required String description,
  RpCard? current,
  required bool persona,
}) {
  return [
    if (current == null)
      'Создай карточку по описанию:'
    else ...[
      'Измени карточку по инструкции.',
      'Текущая карточка:\n${jsonEncode(current.toJson())}',
    ],
    description.trim(),
    persona
        ? 'Верни полный JSON карточки персоны: greeting и example пустые.'
        : 'Верни полный JSON карточки.',
  ].join('\n\n');
}

/// One-shot request preparation used by the card editor. Kept separate from
/// the chat path: no chat history, no modes and no tools.
class RpAssistantRequest {
  const RpAssistantRequest({
    required this.systemPrompt,
    required this.userPrompt,
  });
  final String systemPrompt, userPrompt;

  factory RpAssistantRequest.build({
    required String description,
    RpCard? current,
    required bool persona,
  }) => RpAssistantRequest(
    systemPrompt: rpCardAssistantSystem(persona: persona),
    userPrompt: rpCardAssistantPrompt(
      description: description,
      current: current,
      persona: persona,
    ),
  );
}
