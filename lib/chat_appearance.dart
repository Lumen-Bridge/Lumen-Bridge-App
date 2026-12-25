enum ChatAccent {
  mint('Мята', 0xff27b5a4),
  sky('Лазурь', 0xff147fed),
  violet('Фиалка', 0xff8653e7),
  rose('Роза', 0xffce447e),
  amber('Янтарь', 0xffd57b18),
  leaf('Листва', 0xff499346),
  slate('Графит', 0xff657387);

  const ChatAccent(this.label, this.seed);
  final String label;
  final int seed;
}

enum BubbleStyle { neutral, tinted, outline }

class ChatAppearance {
  const ChatAppearance({
    this.accent = ChatAccent.mint,
    this.bubble = BubbleStyle.neutral,
    this.radius = 18,
    this.textOffset = 0,
    this.lineHeight = 1.5,
    this.width = 800,
    this.logo = true,
    this.time = true,
  });

  final ChatAccent accent;
  final BubbleStyle bubble;
  final double radius, textOffset, lineHeight, width;
  final bool logo, time;

  ChatAppearance copyWith({
    ChatAccent? accent,
    BubbleStyle? bubble,
    double? radius,
    double? textOffset,
    double? lineHeight,
    double? width,
    bool? logo,
    bool? time,
  }) => ChatAppearance(
    accent: accent ?? this.accent,
    bubble: bubble ?? this.bubble,
    radius: radius ?? this.radius,
    textOffset: textOffset ?? this.textOffset,
    lineHeight: lineHeight ?? this.lineHeight,
    width: width ?? this.width,
    logo: logo ?? this.logo,
    time: time ?? this.time,
  );

  Map<String, dynamic> toJson() => {
    'accent': accent.name,
    'bubble': bubble.name,
    'radius': radius,
    'textOffset': textOffset,
    'lineHeight': lineHeight,
    'width': width,
    'logo': logo,
    'time': time,
  };

  static ChatAppearance fromJson(Object? raw) {
    const defaults = ChatAppearance();
    if (raw is! Map) return defaults;
    double number(String key, double fallback, double min, double max) {
      final v = raw[key];
      return v is num && v.isFinite ? v.clamp(min, max).toDouble() : fallback;
    }

    return ChatAppearance(
      accent:
          ChatAccent.values.where((v) => v.name == raw['accent']).firstOrNull ??
          defaults.accent,
      bubble:
          BubbleStyle.values
              .where((v) => v.name == raw['bubble'])
              .firstOrNull ??
          defaults.bubble,
      radius: number('radius', defaults.radius, 0, 28),
      textOffset: number('textOffset', defaults.textOffset, -2, 6),
      lineHeight: number('lineHeight', defaults.lineHeight, 1.2, 2),
      width: number('width', defaults.width, 600, 1200),
      logo: raw['logo'] != false,
      time: raw['time'] != false,
    );
  }
}
