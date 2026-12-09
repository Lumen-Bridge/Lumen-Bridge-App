import 'package:flutter/material.dart' hide Text;

import '../l10n_text.dart';

/// Shows a snackbar and replaces the previous one, so rapid actions do not
/// queue a long stack of messages.
void showAppSnack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}
