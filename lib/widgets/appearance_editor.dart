import 'package:flutter/material.dart' hide Text;

import '../l10n_text.dart';
import '../models.dart';
import '../theme.dart';
import 'bridge_mark.dart';

class AppearanceEditor extends StatefulWidget {
  const AppearanceEditor({super.key, required this.initial});
  final ChatAppearance initial;

  @override
  State<AppearanceEditor> createState() => _AppearanceEditorState();
}

class _AppearanceEditorState extends State<AppearanceEditor> {
  late ChatAppearance draft = widget.initial;
  void update(ChatAppearance value) => setState(() => draft = value);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 840;
    final preview = _Sample(wide: wide);
    final fields = ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      children: [
        if (!wide && size.height < 600) preview,
        _heading('Акцент приложения'),
        Wrap(
          alignment: size.width < 380
              ? WrapAlignment.center
              : WrapAlignment.spaceBetween,
          runSpacing: 4,
          children: [
            for (final color in ChatAccent.values)
              Semantics(
                selected: color == draft.accent,
                child: IconButton(
                  tooltip: L10n.t(color.label),
                  onPressed: () => update(draft.copyWith(accent: color)),
                  icon: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(color.seed),
                    ),
                    child: SizedBox.square(
                      dimension: 32,
                      child: color == draft.accent
                          ? Icon(
                              Icons.check_rounded,
                              color:
                                  ThemeData.estimateBrightnessForColor(
                                        Color(color.seed),
                                      ) ==
                                      Brightness.light
                                  ? Colors.black
                                  : Colors.white,
                            )
                          : null,
                    ),
                  ),
                ),
              ),
          ],
        ),
        _heading('Мои сообщения'),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final style in BubbleStyle.values)
              ChoiceChip(
                label: Text(switch (style) {
                  BubbleStyle.neutral => 'Нейтральные',
                  BubbleStyle.tinted => 'Цветные',
                  BubbleStyle.outline => 'С обводкой',
                }),
                showCheckmark: false,
                selected: style == draft.bubble,
                onSelected: (_) => update(draft.copyWith(bubble: style)),
              ),
          ],
        ),
        _slider(
          'Скругление',
          draft.radius,
          0,
          28,
          14,
          (v) => draft.copyWith(radius: v),
        ),
        const Divider(),
        _slider(
          'Размер текста в чате',
          draft.textOffset,
          -2,
          6,
          8,
          (v) => draft.copyWith(textOffset: v),
          display:
              ((AppDensity.isCompact(context) ? 15 : 16) + draft.textOffset)
                  .round()
                  .toString(),
        ),
        _slider(
          'Межстрочный интервал',
          draft.lineHeight,
          1.2,
          2,
          8,
          (v) => draft.copyWith(lineHeight: v),
          display: draft.lineHeight.toStringAsFixed(1),
        ),
        const Divider(),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Логотип рядом с именем'),
          value: draft.logo,
          onChanged: (v) => update(draft.copyWith(logo: v)),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: const Text('Время у ответов'),
          value: draft.time,
          onChanged: (v) => update(draft.copyWith(time: v)),
        ),
        const Divider(),
        _slider(
          'Максимальная ширина чата',
          draft.width,
          600,
          1200,
          12,
          (v) => draft.copyWith(width: v),
        ),
        Text(
          'На узком экране чат занимает доступную ширину.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
    return Theme(
      data: buildTheme(
        theme.brightness,
        appearance: draft,
        fontFamily: theme.textTheme.bodyLarge?.fontFamily,
        density: AppDensity.isCompact(context)
            ? UiDensity.compact
            : UiDensity.normal,
      ),
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Стиль чата'),
          leading: const CloseButton(),
          actions: [
            IconButton(
              onPressed: () => update(const ChatAppearance()),
              tooltip: L10n.t('Сбросить'),
              icon: const Icon(Icons.restart_alt_rounded),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1620),
              child: Column(
                children: [
                  Expanded(
                    child: wide
                        ? Row(
                            children: [
                              SizedBox(width: 380, child: fields),
                              const VerticalDivider(width: 1),
                              Expanded(
                                child: SingleChildScrollView(child: preview),
                              ),
                            ],
                          )
                        : Column(
                            children: [
                              if (size.height >= 600)
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxHeight: size.height * .34,
                                  ),
                                  child: SingleChildScrollView(child: preview),
                                ),
                              const Divider(height: 1),
                              Expanded(child: fields),
                            ],
                          ),
                  ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: SizedBox(
                        width: wide ? 200 : double.infinity,
                        height: 48,
                        child: FilledButton.icon(
                          onPressed: () => Navigator.pop(context, draft),
                          icon: const Icon(Icons.check_rounded),
                          label: const Text('Применить'),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _heading(String label) => Padding(
    padding: const EdgeInsets.only(top: 10, bottom: 8),
    child: Text(label, style: Theme.of(context).textTheme.titleSmall),
  );

  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    int divisions,
    ChatAppearance Function(double) change, {
    String? display,
  }) {
    final text = display ?? value.round().toString();
    return Column(
      children: [
        Row(
          children: [
            Expanded(child: _heading(label)),
            const SizedBox(width: 10),
            Text(text),
          ],
        ),
        Semantics(
          label: L10n.t(label),
          child: Slider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            label: text,
            semanticFormatterCallback: (_) => text,
            onChanged: (v) => update(change(v)),
          ),
        ),
      ],
    );
  }
}

class _Sample extends StatelessWidget {
  const _Sample({required this.wide});
  final bool wide;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = LumenStyle.appearance(context);
    final text = LumenStyle.message(context);
    List<Widget> turn(String question, String reply, String time) => [
      Align(
        alignment: Alignment.centerRight,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          decoration: LumenStyle.bubble(context),
          child: Text(question, style: text),
        ),
      ),
      const SizedBox(height: 14),
      Row(
        children: [
          if (settings.logo) ...[
            const BridgeMark(width: 30),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              'Lumen Bridge',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall,
            ),
          ),
          if (settings.time) Text(time, style: theme.textTheme.bodySmall),
        ],
      ),
      const SizedBox(height: 6),
      Text(reply, style: text),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: settings.width),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              border: Border.all(color: theme.colorScheme.outlineVariant),
              borderRadius: LumenStyle.panel,
            ),
            child: Padding(
              padding: EdgeInsets.all(wide ? 28 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (wide) ...[
                    Text(
                      'Предпросмотр чата',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    const Divider(height: 1),
                    const SizedBox(height: 24),
                  ],
                  ...turn(
                    'Куда пойдём?',
                    'К маяку. С берега хорошо видно закат.',
                    '10:42',
                  ),
                  if (wide) ...[
                    const SizedBox(height: 28),
                    ...turn(
                      'А как туда добраться?',
                      'От пристани иди вдоль берега до деревянного моста. За ним сверни налево, и через десять минут увидишь маяк.',
                      '10:43',
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
