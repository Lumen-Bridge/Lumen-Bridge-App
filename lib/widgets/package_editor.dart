part of 'package_manager.dart';

class _FieldDraft {
  _FieldDraft(
    this.id, {
    this.label = '',
    this.value = '',
    this.required = true,
    this.limit = 240,
  });
  final String id;
  String label;
  String value;
  bool required;
  final int limit;
  String get slot => '{{$id}}';
}

class _PackageEditor extends StatefulWidget {
  const _PackageEditor({
    required this.state,
    required this.source,
    required this.copy,
  });
  final AppState state;
  final JsonMode? source;
  final bool copy;

  @override
  State<_PackageEditor> createState() => _PackageEditorState();
}

class _PackageEditorState extends State<_PackageEditor> {
  final form = GlobalKey<FormState>();
  late final JsonMode? old = widget.copy ? null : widget.source;
  late final String id = old?.id ?? 'custom.p${newId()}';
  late String title = widget.source?.title ?? '';
  late final instructions = TextEditingController(
    text: widget.source?.template,
  );
  final fields = <_FieldDraft>[];
  final replies = <TextEditingController>[];
  int counter = 0;

  @override
  void initState() {
    super.initState();
    for (final f in widget.source?.fields ?? const <ModeField>[]) {
      fields.add(
        _FieldDraft(
          f.id,
          label: f.label,
          value: f.fallback,
          required: f.mandatory,
          limit: f.limit,
        ),
      );
    }
    for (final reply in widget.source?.replies ?? const <String>[]) {
      replies.add(TextEditingController(text: reply));
    }
    if (widget.copy) {
      title = String.fromCharCodes(
        '${L10n.t("Копия")} · $title'.runes.take(80),
      );
    }
  }

  @override
  void dispose() {
    instructions.dispose();
    for (final r in replies) {
      r.dispose();
    }
    super.dispose();
  }

  void _insert(_FieldDraft field) {
    final selection = instructions.selection;
    final text = instructions.text;
    final at = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : at;
    instructions.value = TextEditingValue(
      text: text.replaceRange(at, end, field.slot),
      selection: TextSelection.collapsed(offset: at + field.slot.length),
    );
  }

  void _addField() {
    String key;
    do {
      key = 'field${++counter}';
    } while (fields.any((f) => f.id == key));
    final field = _FieldDraft(key);
    setState(() => fields.add(field));
    instructions.text =
        '${instructions.text}${instructions.text.isEmpty ? "" : " "}${field.slot}';
  }

  String? _required(String? text) =>
      text == null || text.trim().isEmpty ? L10n.t('Обязательное поле') : null;

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (!form.currentState!.validate()) {
      _error(context, 'Заполните обязательные поля');
      return;
    }
    if (!identical(widget.state.installedPackage(id), old)) {
      _error(context, 'Не удалось изменить режим');
      return;
    }
    try {
      final parts = old?.version.split('.').map(int.parse).toList();
      if (parts != null) parts[2]++;
      final mode = JsonMode.parse(
        utf8.encode(
          jsonEncode({
            'apiVersion': 1,
            'id': id,
            'version': parts?.join('.') ?? '1.0.0',
            'name': title.trim(),
            'instructions': instructions.text,
            'fields': [
              for (final f in fields)
                {
                  'id': f.id,
                  'label': f.label.trim(),
                  'type': 'text',
                  'required': f.required,
                  'maxLength': f.limit,
                  'default': f.value,
                },
            ],
            'quickReplies': [for (final r in replies) r.text.trim()],
          }),
        ),
      );
      mode.instructions(
        mode.snapshot({
          for (final f in fields)
            f.id: f.value.trim().isEmpty && f.required ? '?' : f.value,
        }).settings,
      );
      await reviewPackage(context, widget.state, mode);
      if (mounted && identical(widget.state.installedPackage(id), mode)) {
        Navigator.pop(context, true);
      }
    } on FormatException {
      if (mounted) {
        _error(context, 'Проверьте подстановки, длину текста и символы < и >');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(L10n.t(old == null ? 'Создать плагин' : 'Изменить плагин')),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Form(
              key: form,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      initialValue: title,
                      maxLength: 80,
                      decoration: InputDecoration(
                        labelText: L10n.t('Название'),
                      ),
                      onChanged: (v) => title = v,
                      validator: _required,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: instructions,
                      minLines: 4,
                      maxLines: 12,
                      decoration: InputDecoration(
                        labelText: L10n.t('Инструкция для модели'),
                        alignLabelWithHint: true,
                      ),
                      validator: (text) {
                        if (_required(text) != null) return _required(text);
                        if (fields.any((f) => !text!.contains(f.slot))) {
                          return L10n.t('Вставьте все поля в инструкцию');
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 18),
                    Text(
                      L10n.t('Поля плагина'),
                      style: theme.textTheme.titleMedium,
                    ),
                    Text(
                      L10n.t('Значения полей можно менять в каждом чате.'),
                      style: theme.textTheme.bodySmall,
                    ),
                    for (final f in fields)
                      Card(
                        key: ObjectKey(f),
                        margin: const EdgeInsets.only(top: 10),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: TextButton(
                                      onPressed: () => _insert(f),
                                      child: Text(
                                        '${L10n.t("Вставить поле")} ${f.slot}',
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: L10n.t('Удалить поле'),
                                    onPressed: () => setState(() {
                                      fields.remove(f);
                                      instructions.text = instructions.text
                                          .replaceAll(f.slot, '');
                                    }),
                                    icon: const Icon(Icons.delete_outline),
                                  ),
                                ],
                              ),
                              TextFormField(
                                initialValue: f.label,
                                decoration: InputDecoration(
                                  labelText: L10n.t('Название поля'),
                                ),
                                maxLength: 100,
                                validator: _required,
                                onChanged: (v) => f.label = v,
                              ),
                              TextFormField(
                                initialValue: f.value,
                                decoration: InputDecoration(
                                  labelText: L10n.t('Значение по умолчанию'),
                                ),
                                maxLength: f.limit,
                                maxLines: 3,
                                minLines: 1,
                                onChanged: (v) => f.value = v,
                              ),
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(L10n.t('Обязательное поле')),
                                value: f.required,
                                onChanged: (v) =>
                                    setState(() => f.required = v),
                              ),
                            ],
                          ),
                        ),
                      ),
                    OutlinedButton.icon(
                      onPressed: fields.length >= 32 ? null : _addField,
                      icon: const Icon(Icons.add),
                      label: Text(L10n.t('Добавить поле')),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      L10n.t('Быстрые реплики'),
                      style: theme.textTheme.titleMedium,
                    ),
                    for (final r in replies)
                      Padding(
                        key: ObjectKey(r),
                        padding: const EdgeInsets.only(top: 10),
                        child: TextFormField(
                          controller: r,
                          validator: _required,
                          maxLength: 256,
                          minLines: 1,
                          maxLines: 4,
                          decoration: InputDecoration(
                            labelText: L10n.t('Быстрая реплика'),
                            suffixIcon: IconButton(
                              tooltip: L10n.t('Удалить реплику'),
                              onPressed: () {
                                setState(() => replies.remove(r));
                                r.dispose();
                              },
                              icon: const Icon(Icons.close),
                            ),
                          ),
                        ),
                      ),
                    OutlinedButton.icon(
                      onPressed: replies.length >= 16
                          ? null
                          : () => setState(
                              () => replies.add(TextEditingController()),
                            ),
                      icon: const Icon(Icons.add),
                      label: Text(L10n.t('Добавить реплику')),
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: _save,
                      icon: const Icon(Icons.check),
                      label: Text(L10n.t('Проверить и сохранить')),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
