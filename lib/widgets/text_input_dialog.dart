import 'package:flutter/material.dart' hide Text;

import '../l10n_text.dart';

/// The field owns its controller until the route finishes animating out.
Future<String?> showTextInputDialog(
  BuildContext context, {
  required String title,
  required InputDecoration decoration,
  String initialValue = '',
  String confirmLabel = 'Сохранить',
  bool multiline = false,
  bool submitOnEnter = false,
}) {
  var value = initialValue;
  return showDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      content: TextFormField(
        initialValue: initialValue,
        autofocus: true,
        minLines: multiline ? 2 : 1,
        maxLines: multiline ? 4 : 1,
        decoration: decoration,
        onChanged: (text) => value = text,
        onFieldSubmitted: !submitOnEnter
            ? null
            : (text) => Navigator.pop(dialog, text),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, value),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
}
