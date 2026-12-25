part of 'app_state.dart';

extension AppStateSettings on AppState {
  void updateChatParams(
    ChatSession chat, {
    double? temperature,
    double? topP,
    int? topK,
    double? repeatPenalty,
    int? maxTokens,
    String? systemPrompt,
    ResponseFormat? responseFormat,
  }) {
    if (temperature != null) {
      chat.temperature = temperature.clamp(0.0, 2.0).toDouble();
    }
    if (topP != null) chat.topP = topP.clamp(0.0, 1.0).toDouble();
    if (topK != null) chat.topK = topK.clamp(0, 1000);
    if (repeatPenalty != null) {
      chat.repeatPenalty = repeatPenalty.clamp(0.5, 2.0).toDouble();
    }
    if (maxTokens != null) chat.maxTokens = normalizeMaxTokens(maxTokens);
    if (systemPrompt != null) chat.systemPrompt = systemPrompt;
    if (responseFormat != null) chat.responseFormat = responseFormat;
    _scheduleSave();
    notifyListeners();
  }

  void updateDefaults({
    double? temperature,
    double? topP,
    int? topK,
    double? repeatPenalty,
    int? maxTokens,
    String? systemPrompt,
    ResponseFormat? responseFormat,
  }) => _settings.updateDefaults(
    temperature: temperature,
    topP: topP,
    topK: topK,
    repeatPenalty: repeatPenalty,
    maxTokens: maxTokens,
    systemPrompt: systemPrompt,
    responseFormat: responseFormat,
  );

  List<PromptTemplate> get allPromptTemplates => [
    ...builtInPromptTemplates,
    ...data.promptTemplates,
  ];

  void addPromptTemplate(PromptTemplate template) {
    data.promptTemplates.add(template);
    _scheduleSave();
    notifyListeners();
  }

  void updatePromptTemplate(PromptTemplate template) {
    final index = data.promptTemplates.indexWhere((t) => t.id == template.id);
    if (index == -1) {
      data.promptTemplates.add(template);
    } else {
      data.promptTemplates[index] = template;
    }
    _scheduleSave();
    notifyListeners();
  }

  void deletePromptTemplate(String id) {
    data.promptTemplates.removeWhere((t) => t.id == id);
    _scheduleSave();
    notifyListeners();
  }

  void updateChatLaunch(ChatSession chat, LaunchSettings launch) {
    chat.launch = launch;
    _scheduleSave();
    notifyListeners();
  }

  void updateDefaultLaunch(LaunchSettings launch, {String? presetId}) =>
      _settings.updateDefaultLaunch(launch, presetId: presetId);

  /// Saves [settings] under [name] and returns the new preset.
  LaunchPreset addLaunchPreset(String name, LaunchSettings settings) {
    final trimmed = name.trim();
    final preset = LaunchPreset(
      id: newId(),
      name: trimmed.isEmpty ? 'Пресет' : trimmed,
      settings: settings,
    );
    data.launchPresets.add(preset);
    _scheduleSave();
    notifyListeners();
    return preset;
  }

  void renameLaunchPreset(LaunchPreset preset, String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed == preset.name) return;
    final index = data.launchPresets.indexWhere((item) => item.id == preset.id);
    if (index == -1) return;
    data.launchPresets[index] = preset.copyWith(name: trimmed);
    _scheduleSave();
    notifyListeners();
  }

  /// Removes a preset. The current defaults stay as they are, so new chats do
  /// not silently change their launch options.
  void deleteLaunchPreset(LaunchPreset preset) {
    final before = data.launchPresets.length;
    data.launchPresets.removeWhere((item) => item.id == preset.id);
    if (data.launchPresets.length == before) return;
    if (data.defaultLaunchPresetId == preset.id) {
      data.defaultLaunchPresetId = '';
    }
    _scheduleSave();
    notifyListeners();
  }

  /// Makes [preset] the launch configuration for new chats.
  void setDefaultLaunchPreset(LaunchPreset preset) =>
      _settings.updateDefaultLaunch(preset.settings, presetId: preset.id);

  /// Removes the default marker without changing the launch settings.
  void clearDefaultLaunchPreset() => _settings.clearDefaultLaunchPreset();

  void completeSetup() => _settings.completeSetup();

  void setBackgroundGeneration(bool value) =>
      _settings.setBackgroundGeneration(value);

  void setAutoCheckUpdates(bool value) {
    if (data.autoCheckUpdates == value) return;
    data.autoCheckUpdates = value;
    _scheduleSave();
    notifyListeners();
  }

  void markUpdateChecked() {
    data.lastUpdateCheck = DateTime.now();
    _scheduleSave();
  }

  void skipUpdate(String tag) {
    data.skippedUpdateTag = tag;
    _scheduleSave();
    notifyListeners();
  }

  void setThemeMode(AppThemeMode mode) => _settings.setThemeMode(mode);

  void setFontFamily(AppFontFamily family) => _settings.setFontFamily(family);

  /// Restores the imported TTF before the first frame. Falls back to the system
  /// font when the stored file is gone or cannot be parsed.
  Future<void> _loadCustomFont() async {
    if (data.fontFamily != AppFontFamily.custom) return;
    var loaded = false;
    try {
      loaded = await CustomFontService.loadSaved(
        family: data.customFontFamily,
        fileName: data.customFontFile,
      );
    } catch (_) {
      loaded = false;
    }
    if (loaded) return;
    data.fontFamily = AppFontFamily.system;
    data.customFontName = '';
    data.customFontFamily = '';
    data.customFontFile = '';
    _store.scheduleSave();
  }

  /// Lets the user pick a local `.ttf` file, validates it by registering it
  /// with the engine, and makes it the active interface font.
  Future<FontImportResult> importCustomFont() async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['ttf'],
        dialogTitle: L10n.t('Выберите TTF-шрифт'),
      );
      if (file == null) return const FontImportResult(cancelled: true);
      final fontLength = await file.length();
      if (fontLength != null && fontLength > CustomFontService.maxBytes) {
        return FontImportResult(
          error: L10n.t('Файл шрифта слишком большой (максимум 32 МБ)'),
        );
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        return FontImportResult(error: L10n.t('Файл шрифта пуст'));
      }
      if (bytes.length > CustomFontService.maxBytes) {
        return FontImportResult(
          error: L10n.t('Файл шрифта слишком большой (максимум 32 МБ)'),
        );
      }
      final saved = await CustomFontService.save(
        bytes,
        oldFileName: data.customFontFile,
      );
      final name = file.name
          .replaceFirst(RegExp(r'\.ttf$', caseSensitive: false), '')
          .trim();
      data.customFontName = name.isEmpty ? L10n.t('Свой шрифт') : name;
      data.customFontFamily = saved.family;
      data.customFontFile = saved.fileName;
      _settings.setFontFamily(AppFontFamily.custom);
      AppLog.instance.info(
        'Шрифт импортирован',
        detail: '${data.customFontName} (${bytes.length} байт)',
      );
      return const FontImportResult();
    } catch (error) {
      AppLog.instance.error('Не удалось импортировать шрифт', detail: '$error');
      return FontImportResult(
        error: L10n.tf('Не удалось импортировать шрифт: {error}', {
          'error': error,
        }),
      );
    }
  }

  Future<void> removeCustomFont() async {
    final fileName = data.customFontFile;
    data.customFontName = '';
    data.customFontFamily = '';
    data.customFontFile = '';
    if (data.fontFamily == AppFontFamily.custom) {
      data.fontFamily = AppFontFamily.system;
    }
    _scheduleSave();
    notifyListeners();
    await CustomFontService.delete(fileName);
  }

  void setFontScale(double scale) => _settings.setFontScale(scale);

  void setChatAppearance(ChatAppearance value) =>
      _settings.setChatAppearance(value);

  void setUiDensity(UiDensity density) => _settings.setUiDensity(density);

  void setSidebarWidth(double width) => _settings.setSidebarWidth(width);

  void setSidebarCollapsed(bool collapsed) =>
      _settings.setSidebarCollapsed(collapsed);

  void toggleSidebar() => _settings.setSidebarCollapsed(!data.sidebarCollapsed);

  void setAppLanguage(AppLanguage language) {
    data.appLanguage = language;
    _applyLanguage();
    _scheduleSave();
    notifyListeners();
  }

  void _applyLanguage() {
    switch (data.appLanguage) {
      case AppLanguage.ru:
        L10n.setLanguage('ru');
      case AppLanguage.en:
        L10n.setLanguage('en');
      case AppLanguage.system:
        final code =
            WidgetsBinding.instance.platformDispatcher.locale.languageCode;
        L10n.setLanguage(code == 'ru' ? 'ru' : 'en');
    }
  }
}
