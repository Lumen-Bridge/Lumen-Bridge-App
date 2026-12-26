import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../chat_scroll_memory.dart';
import '../l10n_text.dart';
import '../models.dart';
import '../modes/json_mode.dart';
import '../modes/rp/roleplay.dart';
import '../modes/rp/scene_panel.dart';
import '../theme.dart';
import '../voice_input.dart';
import '../widgets/bridge_mark.dart';
import '../widgets/chat_drawer.dart';
import '../widgets/chat_viewport.dart';
import '../widgets/colibri_panel.dart';
import '../widgets/connection_status.dart';
import '../widgets/context_indicator.dart';
import '../widgets/generation_stats_sheet.dart';
import '../widgets/import_preview_sheet.dart';
import '../widgets/import_sheet.dart';
import '../widgets/local_models.dart';
import '../widgets/message_bubble.dart';
import '../widgets/mode_panel.dart';
import '../widgets/model_picker.dart';
import '../widgets/model_settings_sheet.dart';
import '../widgets/params_sheet.dart';
import '../widgets/text_input_dialog.dart';
import '../widgets/update_banner.dart';
import '../widgets/version_sheet.dart';
import 'settings_screen.dart';
import 'welcome_screen.dart';

part 'home_widgets.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.focusOnOpen = false});
  final bool focusOnOpen;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _scrollMemory = ChatScrollMemory();
  final _viewport = ChatViewportController();
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _chatListKey = GlobalKey<ChatListState>();
  bool _colibriStartPrompted = false;
  late final bool _shortcutsEnabled =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS);
  late final VoiceInputController _voice = VoiceInputController();
  TextRange? _dictationRange;
  int _dictationSession = 0;
  String? _lastStatus;
  final List<ChatAttachment> _pendingAttachments = [];
  bool _pickingImages = false;

  /// Unsent composer content per chat; switching chats swaps it instead of
  /// carrying one shared draft everywhere.
  final Map<String, TextEditingValue> _drafts = {};
  final Map<String, List<ChatAttachment>> _draftAttachments = {};
  String? _draftChatId;
  AppState? _appState;

  /// Message multi-select mode used to export only part of a chat.
  bool _selectionMode = false;
  String? _selectionChatId;
  final Set<String> _selectedMessageIds = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_shortcutsEnabled) {
      HardwareKeyboard.instance.addHandler(_handleShortcut);
    }
    _voice.addListener(_onVoiceChanged);
    _appState = context.read<AppState>();
    _appState!.addListener(_onAppStateChanged);
    _draftChatId = _appState!.activeChat?.id;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      _onAppStateChanged();
      await context.read<AppState>().start();
      if (!mounted) return;
      if (widget.focusOnOpen) _inputFocus.requestFocus();
      unawaited(_maybePromptColibriStart());
      unawaited(_maybeCheckUpdates());
    });
  }

  Future<void> _chooseModel() async {
    final chat = context.read<AppState>().activeChat;
    if (chat != null && chat.isLiteRt) {
      if (await chooseLocalModel(context, chat: chat) && mounted) {
        _inputFocus.requestFocus();
      }
      return;
    }
    if (context.read<AppState>().servers.isEmpty) {
      await _connectSource();
      return;
    }
    if (await showModelPicker(context) && mounted) {
      _inputFocus.requestFocus();
    }
  }

  Future<void> _connectSource() async {
    final state = context.read<AppState>();
    if (state.servers.isNotEmpty) {
      await Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
      return;
    }
    final connected = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => const WelcomeScreen(returnToChat: true),
      ),
    );
    if (mounted && connected == true) _inputFocus.requestFocus();
  }

  Future<void> _maybeCheckUpdates() async {
    if (!mounted) return;
    final state = context.read<AppState>();
    if (!state.data.autoCheckUpdates) return;
    final last = state.data.lastUpdateCheck;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(hours: 6)) {
      return;
    }
    final service = readUpdateService(context);
    if (service == null) return;
    await service.check();
    if (mounted) state.markUpdateChecked();
  }

  /// Offers to start a local colibri service once per app launch. The server
  /// profile remembers whether the user disabled the question.
  Future<void> _maybePromptColibriStart() async {
    if (_colibriStartPrompted) return;
    _colibriStartPrompted = true;
    final state = context.read<AppState>();
    if (!mounted || !state.colibriSupportsLocalLaunch || state.isDisconnected) {
      return;
    }
    final server = state.startupColibriServer;
    if (server == null || state.isColibriRunning(server)) return;
    if (await state.isColibriReachable(server)) return;
    if (!mounted) return;
    await state.scanColibriModels(server);
    if (!mounted) return;
    final models = state.colibriLocalModelsFor(server);
    var selected = server.colibriModel;
    if (models.isNotEmpty && !models.any((m) => m.path == selected)) {
      selected = models.first.path;
    }
    var askAgain = server.colibriAskOnStart;
    final start = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(L10n.t('Запуск colibri')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                models.isEmpty
                    ? L10n.tf(
                        'Модели не найдены в {dir}. Укажите каталог в '
                        'настройках сервера.',
                        {'dir': server.effectiveColibriModelsDir},
                      )
                    : L10n.t(
                        'Сервис colibri не запущен. Запустить его сейчас?',
                      ),
              ),
              if (models.isNotEmpty) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: ValueKey(selected),
                  initialValue: selected,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: L10n.t('Модель')),
                  items: [
                    for (final model in models)
                      DropdownMenuItem(
                        value: model.path,
                        child: Text(
                          model.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) =>
                      setDialogState(() => selected = value ?? selected),
                ),
              ],
              const SizedBox(height: 4),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: askAgain,
                onChanged: (value) => setDialogState(() => askAgain = value),
                title: Text(L10n.t('Спрашивать при следующем запуске')),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(L10n.t('Не сейчас')),
            ),
            if (models.isNotEmpty)
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: Text(L10n.t('Запустить')),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    state.setColibriAskOnStart(server, askAgain);
    if (start != true || models.isEmpty) return;
    final model = models.firstWhere(
      (item) => item.path == selected,
      orElse: () => models.first,
    );
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      SnackBar(content: Text(L10n.t('Запускаю colibri…'))),
    );
    final result = await state.launchColibriModel(server, model);
    if (!mounted) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          result.ok
              ? result.ready
                    ? L10n.t('colibri запущен')
                    : L10n.t('colibri запускается; модель ещё загружается.')
              : L10n.tf('Не удалось запустить colibri: {error}', {
                  'error': result.error ?? L10n.t('ошибка'),
                }),
        ),
      ),
    );
  }

  /// Windows/Linux/macOS shortcuts: new chat, search, settings and stop.
  bool _handleShortcut(KeyEvent event) {
    if (!_shortcutsEnabled || event is! KeyDownEvent) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;

    final keyboard = HardwareKeyboard.instance;
    final control =
        keyboard.isControlPressed &&
        !keyboard.isAltPressed &&
        !keyboard.isShiftPressed;
    // Physical keys, not logical ones: Ctrl+N and Ctrl+F must also work on a
    // Russian keyboard layout.
    final key = event.physicalKey;

    if (control && key == PhysicalKeyboardKey.keyN) {
      final scaffold = _scaffoldKey.currentState;
      if (scaffold?.isDrawerOpen ?? false) scaffold!.closeDrawer();
      unawaited(_newChat());
      return true;
    }
    if (control && key == PhysicalKeyboardKey.keyF) {
      _focusSearch();
      return true;
    }
    if (control && key == PhysicalKeyboardKey.keyB) {
      if (MediaQuery.sizeOf(context).width >= LumenStyle.desktop) {
        context.read<AppState>().toggleSidebar();
      }
      return true;
    }
    if (control && key == PhysicalKeyboardKey.comma) {
      final scaffold = _scaffoldKey.currentState;
      if (scaffold?.isDrawerOpen ?? false) scaffold!.closeDrawer();
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
      return true;
    }
    if (key == PhysicalKeyboardKey.escape) {
      if (_selectionMode) {
        _exitSelectionMode();
        return true;
      }
      final scaffold = _scaffoldKey.currentState;
      if (scaffold?.isDrawerOpen ?? false) return false;
      final state = context.read<AppState>();
      if (!state.sending) return false;
      state.stop();
      return true;
    }
    return false;
  }

  void _focusSearch() {
    final wide = MediaQuery.sizeOf(context).width >= LumenStyle.desktop;
    if (wide) {
      final state = context.read<AppState>();
      if (state.data.sidebarCollapsed) {
        state.setSidebarCollapsed(false);
        _requestSearchFocus(0);
        return;
      }
      _chatListKey.currentState?.focusSearch();
      return;
    }
    final scaffold = _scaffoldKey.currentState;
    if (scaffold != null && !scaffold.isDrawerOpen) scaffold.openDrawer();
    _requestSearchFocus(0);
  }

  /// The drawer builds its chat list during the opening animation, so the
  /// search field may not exist on the first frame.
  void _requestSearchFocus(int attempt) {
    final list = _chatListKey.currentState;
    if (list != null) {
      list.focusSearch();
      return;
    }
    if (attempt >= 4) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _requestSearchFocus(attempt + 1);
    });
  }

  void _onVoiceChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      // Do not keep the microphone open while the app is in the background.
      // `inactive` is ignored: Android reports it while the microphone
      // permission dialog is on screen.
      _dictationSession++;
      _dictationRange = null;
      if (_voice.listening) unawaited(_voice.cancel());
    }
  }

  @override
  void dispose() {
    _appState?.removeListener(_onAppStateChanged);
    if (_shortcutsEnabled) {
      HardwareKeyboard.instance.removeHandler(_handleShortcut);
    }
    WidgetsBinding.instance.removeObserver(this);
    _voice.removeListener(_onVoiceChanged);
    _voice.dispose();
    _inputFocus.dispose();
    _input.dispose();
    super.dispose();
  }

  /// Saves the composer into the chat that owned it.
  void _rememberDraft() {
    final chatId = _draftChatId;
    if (chatId == null) return;
    if (_input.text.isEmpty && _pendingAttachments.isEmpty) {
      _drafts.remove(chatId);
      _draftAttachments.remove(chatId);
      return;
    }
    _drafts[chatId] = _input.value;
    if (_pendingAttachments.isEmpty) {
      _draftAttachments.remove(chatId);
    } else {
      _draftAttachments[chatId] = List.of(_pendingAttachments);
    }
  }

  /// Restores the composer of the newly selected chat.
  void _restoreDraft(String? chatId) {
    _input.value =
        (chatId == null ? null : _drafts[chatId]) ?? TextEditingValue.empty;
    final attachments = chatId == null
        ? const <ChatAttachment>[]
        : _draftAttachments[chatId] ?? const <ChatAttachment>[];
    setState(() {
      _pendingAttachments
        ..clear()
        ..addAll(attachments);
    });
  }

  void _onAppStateChanged() {
    final status = _appState?.statusMessage;
    if (status != null && status != _lastStatus) {
      _lastStatus = status;
      _appState!.statusMessage = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(status)));
      });
    }

    final chatId = _appState?.activeChat?.id;
    if (chatId == _draftChatId) return;
    _rememberDraft();
    _draftChatId = chatId;
    _restoreDraft(chatId);
  }

  Future<void> _toggleVoice() async {
    if (_voice.listening) {
      // Keep the range: the recognizer may still deliver a final result that
      // replaces the last partial text instead of appending to it.
      await _voice.stop();
      return;
    }
    if (_voice.starting) return;
    unawaited(HapticFeedback.selectionClick());
    final session = ++_dictationSession;
    final value = _input.value;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : value.text.length;
    final end = selection.isValid ? selection.end : value.text.length;
    _dictationRange = TextRange(start: start, end: end);
    final started = await _voice.start(
      localeId: voiceLocaleFor(english: L10n.isEnglish),
      onWords: (words, isFinal) => _onVoiceWords(session, words, isFinal),
      onError: _showVoiceError,
    );
    if (!started && mounted && session == _dictationSession) {
      setState(() => _dictationRange = null);
    }
  }

  void _onVoiceWords(int session, String words, bool isFinal) {
    if (!mounted || session != _dictationSession) return;
    final edit = applyDictation(
      value: _input.value,
      range: _dictationRange ?? TextRange.collapsed(_input.value.text.length),
      words: words,
    );
    _dictationRange = isFinal ? null : edit.range;
    _input.value = edit.value;
    if (isFinal) unawaited(HapticFeedback.lightImpact());
  }

  void _showVoiceError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _onInputChanged(String _) {
    if (!_voice.listening && _dictationRange == null) return;
    // The user is editing by hand: stop dictation instead of overwriting it.
    _dictationSession++;
    _dictationRange = null;
    unawaited(_voice.cancel());
  }

  Future<void> _send() async {
    _dictationSession++;
    _dictationRange = null;
    if (_voice.listening) unawaited(_voice.cancel());
    final text = _input.text;
    final attachments = List<ChatAttachment>.from(_pendingAttachments);
    if (text.trim().isEmpty && attachments.isEmpty) return;
    final state = context.read<AppState>();
    final chat = state.activeChat;
    if (chat != null && !state.modeApproved(chat)) {
      await showModePanel(context, chat);
      return;
    }
    if (chat != null && state.rejectUnavailableGeneration(chat)) return;
    final estimatedTokens = estimateTokens(text) + attachments.length * 256;
    if (chat != null &&
        chat.mode == null &&
        state.exceedsContext(chat, text, imageCount: attachments.length)) {
      final usage = state.contextUsage(chat);
      final proceed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Запрос не помещается в контекст'),
          content: Text(
            'Сообщение занимает примерно $estimatedTokens токенов, '
            'а свободно ${usage?.remaining ?? 0} из ${usage?.limit ?? 0}.\n\n'
            'Модель может обрезать ответ или запрос. Отправить всё равно?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Отправить'),
            ),
          ],
        ),
      );
      if (proceed != true || !mounted) return;
    }
    if (state.activeChat != chat) return;
    void clearDraft() {
      _input.clear();
      final draftId = _draftChatId;
      if (draftId != null) {
        _drafts.remove(draftId);
        _draftAttachments.remove(draftId);
      }
      setState(_pendingAttachments.clear);
    }

    if (chat?.mode == null) clearDraft();
    unawaited(
      state.send(
        text,
        attachments: attachments,
        onAccepted: chat?.mode == null ? null : clearDraft,
      ),
    );
    _viewport.scrollToBottom(animate: false);
  }

  Future<void> _pickImages() async {
    if (_pickingImages) return;
    final state = context.read<AppState>();
    final chat = state.activeChat;
    if (chat == null) return;
    final info = state.modelInfo(chat.serverId, chat.model);
    if (info != null && !info.vision) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Выбранная модель не поддерживает изображения'),
          ),
        );
      return;
    }
    setState(() => _pickingImages = true);
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.image,
        compressionQuality: 85,
        dialogTitle: L10n.t('Выберите изображения'),
      );
      if (!mounted || files.isEmpty) return;
      // The chat may have changed while the picker was open.
      if (state.activeChat?.id != chat.id) return;
      final remaining = 4 - _pendingAttachments.length;
      if (remaining <= 0) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('Можно прикрепить не более 4 изображений'),
            ),
          );
        return;
      }
      final picked = <ChatAttachment>[];
      for (final file in files.take(remaining)) {
        final bytes = await file.readAsBytes();
        if (bytes.length > 4 * 1024 * 1024) {
          if (mounted) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(
                    L10n.tf('Изображение слишком большое: {name}', {
                      'name': file.name,
                    }),
                  ),
                ),
              );
          }
          continue;
        }
        picked.add(
          ChatAttachment(
            id: newId(),
            mimeType: _mimeTypeFor(file.name),
            data: base64Encode(bytes),
            name: file.name,
          ),
        );
      }
      if (!mounted || picked.isEmpty) return;
      setState(() => _pendingAttachments.addAll(picked));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              L10n.tf('Не удалось открыть изображение: {error}', {
                'error': error,
              }),
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _pickingImages = false);
    }
  }

  String _mimeTypeFor(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.heic') || lower.endsWith('.heif')) {
      return 'image/heic';
    }
    return 'image/jpeg';
  }

  Future<void> _newChat({bool closeDrawer = false}) async {
    final state = context.read<AppState>();
    final chat = state.openNewChat();
    if (closeDrawer && mounted) Navigator.of(context).pop();
    if (chat == null) return;
    if (chat.model.isEmpty) {
      final server = state.serverById(chat.serverId);
      if (server != null) {
        final result = await state.refreshModels(server);
        final llm = result.models.where((m) => m.isLlm).toList();
        if (llm.isNotEmpty && chat.model.isEmpty) {
          state.setChatModel(chat, llm.first.key);
        }
      }
    }
  }

  Future<void> _importChats() async {
    final scaffold = _scaffoldKey.currentState;
    if (scaffold?.isDrawerOpen ?? false) scaffold!.closeDrawer();
    final options = await showImportSheet(context);
    if (options == null || !mounted) return;
    final state = context.read<AppState>();
    final preview = await state.pickImportPreview();
    if (!mounted || preview.cancelled) return;
    if (!preview.ok) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(preview.error ?? 'Не удалось прочитать файл')),
        );
      return;
    }
    final effectivePreview = options.includeArchived
        ? preview
        : ImportPreview(
            servers: preview.servers,
            chats: [
              for (final chat in preview.chats)
                if (!chat.archived) chat,
            ],
            templates: preview.templates,
          );
    if (effectivePreview.chats.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('В файле нет подходящих чатов')),
        );
      return;
    }
    final selected = await showImportPreview(
      context,
      effectivePreview,
      options: options,
    );
    if (!mounted || selected == null || selected.isEmpty) return;
    final result = state.importPreview(
      effectivePreview,
      selectedChats: selected,
      options: options,
    );
    final parts = [
      if (result.chats > 0)
        L10n.tf('Импортировано чатов: {count}', {'count': result.chats}),
      if (result.servers > 0)
        L10n.tf('серверов: {count}', {'count': result.servers}),
      if (result.templates > 0)
        L10n.tf('промптов: {count}', {'count': result.templates}),
      if (result.skipped > 0)
        L10n.tf('пропущено: {count}', {'count': result.skipped}),
    ];
    final message = result.error ?? parts.join(', ');
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            message.isEmpty ? L10n.t('Импортировано чатов: 0') : message,
          ),
        ),
      );
  }

  Future<void> _rename(ChatSession chat) async {
    final title = await showTextInputDialog(
      context,
      title: 'Название чата',
      initialValue: chat.title,
      submitOnEnter: true,
      decoration: InputDecoration(labelText: L10n.t('Название')),
    );
    if (title != null && mounted) {
      context.read<AppState>().renameChat(chat, title);
    }
  }

  Future<void> _confirmDeleteMessage(
    AppState state,
    ChatSession chat,
    ChatMessage message,
  ) async {
    if (!message.hasVersions) {
      state.deleteMessage(chat, message);
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Удалить сообщение?'),
        content: Text(
          L10n.tf(
            'Вместе с ним будут удалены сохранённые варианты ответа (всего {count}).',
            {'count': message.versionCount},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) state.deleteMessage(chat, message);
  }

  Future<void> _editMessage(
    AppState state,
    ChatSession chat,
    ChatMessage message,
  ) async {
    if (message.isUser) {
      final result = await showDialog<_EditUserResult>(
        context: context,
        builder: (_) => _EditUserDialog(initialText: message.content),
      );
      if (!mounted || result == null) return;
      if (result.text.trim().isEmpty) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('Сообщение не может быть пустым')),
          );
        return;
      }
      if (result.regenerate &&
          (state.activeChat != chat ||
              !state.canRegenerateEdit(chat, message, result.text))) {
        return;
      }
      state.editUserMessage(
        chat,
        message,
        result.text,
        dropFollowing: result.regenerate,
      );
      if (result.regenerate) await state.regenerate();
      return;
    }

    final text = await showDialog<String>(
      context: context,
      builder: (_) => _EditAnswerDialog(
        initialText: message.displayContent,
        hasVersions: message.hasVersions,
      ),
    );
    if (!mounted || text == null) return;
    if (text.trim().isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Ответ не может быть пустым')),
        );
      return;
    }
    state.editMessage(chat, message, text);
  }

  Future<void> _confirmDelete(ChatSession chat) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Удалить чат?'),
        content: Text(
          L10n.tf('«{title}» будет удалён без возможности отмены.', {
            'title': chat.title,
          }),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      context.read<AppState>().deleteChat(chat);
    }
  }

  /// Enters message multi-select mode. A long press selects the message it
  /// started from; the chat menu starts with an empty selection.
  void _createBranch(AppState state, ChatSession chat, ChatMessage message) {
    state.createBranch(chat, message);
    setState(() {
      _selectionMode = false;
      _selectionChatId = null;
      _selectedMessageIds.clear();
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(L10n.t('Ветка создана'))));
  }

  void _startSelection([ChatMessage? message]) {
    final chat = context.read<AppState>().activeChat;
    if (chat == null || chat.messages.isEmpty) return;
    setState(() {
      _selectionMode = true;
      _selectionChatId = chat.id;
      _selectedMessageIds.clear();
      if (message != null) _selectedMessageIds.add(message.id);
    });
  }

  void _exitSelectionMode() {
    if (!_selectionMode && _selectedMessageIds.isEmpty) return;
    setState(() {
      _selectionMode = false;
      _selectionChatId = null;
      _selectedMessageIds.clear();
    });
  }

  void _toggleMessageSelection(ChatMessage message) {
    setState(() {
      if (!_selectedMessageIds.remove(message.id)) {
        _selectedMessageIds.add(message.id);
      }
    });
  }

  void _toggleSelectAll(ChatSession chat) {
    setState(() {
      final allSelected =
          chat.messages.isNotEmpty &&
          chat.messages.every(
            (message) => _selectedMessageIds.contains(message.id),
          );
      if (allSelected) {
        _selectedMessageIds.clear();
      } else {
        _selectedMessageIds.addAll(chat.messages.map((message) => message.id));
      }
    });
  }

  List<ChatMessage> _selectedMessages(ChatSession chat) => chat.messages
      .where((message) => _selectedMessageIds.contains(message.id))
      .toList();

  Future<void> _copySelectedMessages(AppState state, ChatSession chat) async {
    final selected = _selectedMessages(chat);
    if (selected.isEmpty) return;
    await Clipboard.setData(
      ClipboardData(text: state.messagesToMarkdown(chat, selected)),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            L10n.tf('Скопировано сообщений: {count}', {
              'count': selected.length,
            }),
          ),
        ),
      );
  }

  AppBar _selectionAppBar(
    AppState state,
    ChatSession chat,
    List<ChatMessage> selected,
  ) {
    final allSelected =
        chat.messages.isNotEmpty && selected.length == chat.messages.length;
    final enabled = selected.isNotEmpty;
    return AppBar(
      leading: IconButton(
        onPressed: _exitSelectionMode,
        icon: const Icon(Icons.close_rounded),
        tooltip: L10n.t('Отмена'),
      ),
      titleSpacing: 4,
      title: Text(
        L10n.tf('Выбрано: {count}', {'count': selected.length}),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      actions: [
        IconButton(
          onPressed: () => _toggleSelectAll(chat),
          icon: Icon(
            allSelected ? Icons.deselect_rounded : Icons.select_all_rounded,
          ),
          tooltip: allSelected ? L10n.t('Снять выбор') : L10n.t('Выбрать всё'),
        ),
        IconButton(
          onPressed: enabled ? () => _copySelectedMessages(state, chat) : null,
          icon: const Icon(Icons.copy_rounded),
          tooltip: L10n.t('Копировать выбранное'),
        ),
        PopupMenuButton<String>(
          enabled: enabled,
          tooltip: L10n.t('Экспорт выбранного'),
          onSelected: (value) {
            final messages = _selectedMessages(chat);
            if (messages.isEmpty) return;
            switch (value) {
              case 'md':
                state.exportMessagesMarkdown(chat, messages);
              case 'json':
                state.exportMessagesJson(chat, messages);
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(
              value: 'md',
              child: _SelectionMenuRow(
                icon: Icons.description_outlined,
                label: 'Экспорт Markdown',
              ),
            ),
            PopupMenuItem(
              value: 'json',
              child: _SelectionMenuRow(
                icon: Icons.data_object_rounded,
                label: 'Экспорт JSON',
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final view = context
        .select<
          AppState,
          ({
            ChatSession? chat,
            String title,
            String model,
            int messageCount,
            bool sending,
            bool offline,
            bool checking,
            bool sidebarCollapsed,
            double sidebarWidth,
            String? binding,
            bool responseFormatText,
            bool canAttach,
          })
        >((state) {
          final chat = state.activeChat;
          return (
            chat: chat,
            title: chat?.title ?? '',
            model: chat?.model ?? '',
            messageCount: chat?.messages.length ?? 0,
            sending: state.sending,
            offline: chat?.isLiteRt != true && state.isOffline,
            checking: chat?.isLiteRt != true && state.checkingConnection,
            sidebarCollapsed: state.data.sidebarCollapsed,
            sidebarWidth: state.data.sidebarWidth,
            binding: chat?.mode?.fingerprint,
            responseFormatText: chat?.responseFormat.isText ?? true,
            canAttach: chat == null ? true : state.capabilitiesFor(chat).images,
          );
        });
    final chat = view.chat;
    final game = Roleplay.read(chat?.mode);
    final contextInfo = chat == null ? null : state.contextUsage(chat);
    final scheme = Theme.of(context).colorScheme;

    // Switching chats leaves the previous selection behind.
    if (_selectionMode && chat?.id != _selectionChatId) {
      _selectionMode = false;
      _selectionChatId = null;
      _selectedMessageIds.clear();
    }

    final wide = MediaQuery.sizeOf(context).width >= LumenStyle.desktop;
    final compact = AppDensity.isCompact(context);
    final chatServer = state.remoteForChat(chat);

    final small = MediaQuery.sizeOf(context).width < LumenStyle.phone;
    final source = context.select<AppState, String>(
      (state) => state.activeChat?.isLiteRt == true
          ? state.liteRtLabel
          : sourceLabel(
              state.serverById(state.activeChat?.serverId) ??
                  state.activeServer,
            ),
    );

    final (showModes, modeTitle, approved) = context
        .select<AppState, (bool, String, bool)>((s) {
          final current = s.activeChat;
          return (
            s.data.chatModesEnabled || current?.mode != null,
            current?.mode == null ? '' : s.modeTitle(current!),
            current == null || s.modeApproved(current),
          );
        });

    final package = approved ? state.modes.resolve(chat?.mode) : null;
    final appBar = _selectionMode && chat != null
        ? _selectionAppBar(state, chat, _selectedMessages(chat))
        : AppBar(
            leading: wide && view.sidebarCollapsed
                ? IconButton(
                    onPressed: () => state.setSidebarCollapsed(false),
                    icon: const Icon(Icons.chevron_right_rounded),
                    tooltip: L10n.t('Показать чаты'),
                  )
                : null,
            titleSpacing: small ? 0 : 16,
            toolbarHeight:
                (compact ? 60.0 : 68.0) +
                (small && chat != null
                    ? MediaQuery.textScalerOf(context).scale(18)
                    : 0) +
                (MediaQuery.textScalerOf(context).scale(30) - 30).clamp(0, 60),
            shape: Border(bottom: BorderSide(color: scheme.outlineVariant)),
            title: chat == null
                ? const Text('Lumen Bridge')
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: _chooseModel,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                chat.model.isEmpty
                                    ? 'Выберите модель'
                                    : chat.model,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: compact ? 16 : 18,
                                  fontWeight: FontWeight.w700,
                                  height: 1.25,
                                  color: scheme.onSurface,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Icon(Icons.expand_more_rounded, size: 20),
                          ],
                        ),
                      ),
                      Tooltip(
                        message: [
                          if (modeTitle.isNotEmpty) modeTitle,
                          source,
                          chat.title,
                          game != null
                              ? L10n.t('Настроить сцену')
                              : L10n.t('Переименовать'),
                        ].join(' · '),
                        child: InkWell(
                          onTap: game != null
                              ? () => showModePanel(context, chat)
                              : () => _rename(chat),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: ConnectionStatus(
                              source: game == null
                                  ? source
                                  : '$modeTitle · $source',
                              available: chat.isLiteRt
                                  ? supportsLiteRt
                                  : chatServer != null,
                              offline: view.offline,
                              checking: view.checking,
                              title: game != null || modeTitle.isEmpty
                                  ? chat.title
                                  : '$modeTitle · ${chat.title}',
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
            actions: [
              if (chat != null && showModes)
                IconButton(
                  key: const ValueKey('chat-mode'),
                  tooltip: modeTitle.isEmpty ? L10n.t('Режим чата') : modeTitle,
                  isSelected: chat.mode != null,
                  selectedIcon: Icon(
                    approved
                        ? Icons.forum_rounded
                        : Icons.warning_amber_rounded,
                    color: approved ? scheme.primary : scheme.error,
                  ),
                  icon: const Icon(Icons.forum_outlined, size: 21),
                  onPressed: () => showModePanel(context, chat),
                ),
              if (small && chat != null)
                PopupMenuButton<VoidCallback>(
                  icon: const Icon(Icons.more_horiz_rounded),
                  onSelected: (action) => action(),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: () => _rename(chat),
                      child: const _SelectionMenuRow(
                        icon: Icons.edit_outlined,
                        label: 'Переименовать',
                      ),
                    ),
                    PopupMenuItem(
                      value: () => showChatParams(context),
                      child: const _SelectionMenuRow(
                        icon: Icons.tune_rounded,
                        label: 'Параметры чата',
                      ),
                    ),
                    if (chatServer?.isColibri == true)
                      PopupMenuItem(
                        value: () =>
                            showColibriPanel(context, server: chatServer),
                        child: const _SelectionMenuRow(
                          icon: Icons.hub_rounded,
                          label: 'colibri',
                        ),
                      ),
                    if (chatServer?.supportsModelManagement == true)
                      PopupMenuItem(
                        value: () => showModelSettings(context),
                        child: const _SelectionMenuRow(
                          icon: Icons.memory_rounded,
                          label: 'Запуск модели',
                        ),
                      ),
                    PopupMenuItem(
                      enabled: chat.messages.isNotEmpty,
                      value: () => _startSelection(),
                      child: const _SelectionMenuRow(
                        icon: Icons.checklist_rounded,
                        label: 'Выбрать сообщения',
                      ),
                    ),
                  ],
                )
              else ...[
                if (showModes && chat != null)
                  const VerticalDivider(indent: 20, endIndent: 20, width: 16),
                if (chatServer?.isColibri == true)
                  IconButton(
                    onPressed: () =>
                        showColibriPanel(context, server: chatServer),
                    icon: const Icon(Icons.hub_rounded, size: 21),
                    tooltip: 'colibri',
                  ),
                IconButton(
                  onPressed: () => showChatParams(context),
                  icon: const Icon(Icons.tune_rounded, size: 21),
                  tooltip: L10n.t('Параметры чата'),
                ),
                if (!small &&
                    (state
                            .serverById(chat?.serverId)
                            ?.supportsModelManagement ??
                        false))
                  IconButton(
                    onPressed: () => showModelSettings(context),
                    icon: const Icon(Icons.memory_rounded, size: 21),
                    tooltip: L10n.t('Запуск модели'),
                  ),
                IconButton(
                  onPressed: (state.activeChat?.messages.isNotEmpty ?? false)
                      ? () => _startSelection()
                      : null,
                  icon: const Icon(Icons.checklist_rounded, size: 21),
                  tooltip: L10n.t('Выбрать сообщения'),
                ),
              ],
            ],
          );

    final lastMessageIndex = (chat?.messages.length ?? 0) - 1;
    final lastUserIndex = chat == null
        ? -1
        : chat.messages.lastIndexWhere((item) => item.role == 'user');

    final bodyContent = chat == null
        ? const SizedBox.shrink()
        : Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: LumenStyle.appearance(context).width,
              ),
              child: Column(
                children: [
                  const UpdateBanner(),
                  if (view.offline)
                    _OfflineBanner(
                      checking: view.checking,
                      onRetry: state.reconnect,
                    ),
                  Expanded(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: chat.messages.isEmpty && game != null
                              ? ListView(
                                  padding: const EdgeInsets.all(14),
                                  children: [
                                    RpOpening(
                                      card: game.card,
                                      edit: () => showModePanel(context, chat),
                                    ),
                                  ],
                                )
                              : chat.messages.isEmpty
                              ? _EmptyChat(
                                  onConnect: _connectSource,
                                  onChooseModel: _chooseModel,
                                  onPrompt: (prompt) {
                                    final localized = L10n.t(prompt);
                                    _input.text = localized;
                                    _input.selection = TextSelection.collapsed(
                                      offset: localized.length,
                                    );
                                  },
                                )
                              : Selector<AppState, Object>(
                                  selector: (_, state) {
                                    final active = state.activeChat;
                                    final last =
                                        active == null ||
                                            active.messages.isEmpty
                                        ? null
                                        : active.messages.last;
                                    return (
                                      count: active?.messages.length ?? 0,
                                      lastId: last?.id ?? '',
                                      content: last?.displayContent.length ?? 0,
                                      reasoning:
                                          last?.displayReasoning.length ?? 0,
                                      activeVersion: last?.activeVersion,
                                      versions: last?.versionCount,
                                      editedAt: last
                                          ?.editedAt
                                          ?.millisecondsSinceEpoch,
                                      error: last?.displayError,
                                      notice: last?.displayNotice,
                                      streaming: last?.streaming,
                                      status: last?.status,
                                    );
                                  },
                                  builder: (context, revision, _) =>
                                      ChatViewport(
                                        key: ValueKey('chat-${chat.id}'),
                                        chatId: chat.id,
                                        memory: _scrollMemory,
                                        revision: revision,
                                        itemCount:
                                            chat.messages.length +
                                            (game != null ? 1 : 0),
                                        controller: _viewport,
                                        padding: compact
                                            ? const EdgeInsets.fromLTRB(
                                                16,
                                                4,
                                                14,
                                                8,
                                              )
                                            : const EdgeInsets.fromLTRB(
                                                16,
                                                8,
                                                14,
                                                14,
                                              ),
                                        itemBuilder: (context, row) {
                                          if (game != null && row == 0) {
                                            return RpOpening(
                                              card: game.card,
                                              edit: () =>
                                                  showModePanel(context, chat),
                                            );
                                          }
                                          final index = game == null
                                              ? row
                                              : row - 1;
                                          final message = chat.messages[index];
                                          final isLast =
                                              index == lastMessageIndex;
                                          final nextIsAnswer =
                                              index + 1 <
                                                  chat.messages.length &&
                                              chat.messages[index + 1].role ==
                                                  'assistant';
                                          final canGenerateAnswer =
                                              message.isUser &&
                                              index == lastUserIndex &&
                                              !view.sending &&
                                              (index == lastMessageIndex ||
                                                  (nextIsAnswer &&
                                                      index + 1 ==
                                                          lastMessageIndex));
                                          // Older rows can change without altering the last message.
                                          return Selector<AppState, Object>(
                                            key: ValueKey(message.id),
                                            selector: (_, _) => (
                                              message.activeVersion,
                                              message.versionCount,
                                              message.displayContent,
                                              message.displayEditedAt,
                                            ),
                                            builder: (_, _, _) => MessageBubble(
                                              blockImages:
                                                  chat.mode != null &&
                                                  !chat.mode!.id.startsWith(
                                                    'builtin.',
                                                  ),
                                              character: game?.card.name,
                                              message: message,
                                              selectionMode: _selectionMode,
                                              selected: _selectedMessageIds
                                                  .contains(message.id),
                                              onToggleSelection: () =>
                                                  _toggleMessageSelection(
                                                    message,
                                                  ),
                                              onStartSelection: () =>
                                                  _startSelection(message),
                                              showRetry:
                                                  isLast &&
                                                  message.role == 'assistant' &&
                                                  message.viewingLatest &&
                                                  !message.streaming &&
                                                  !view.sending,
                                              onRetry: state.regenerate,
                                              showContinue:
                                                  isLast &&
                                                  message.role == 'assistant' &&
                                                  message.viewingLatest &&
                                                  !message.streaming &&
                                                  !message.hasPendingJob &&
                                                  !view.sending,
                                              onContinue:
                                                  state.continueGeneration,
                                              onDelete: message.streaming
                                                  ? null
                                                  : () => _confirmDeleteMessage(
                                                      state,
                                                      chat,
                                                      message,
                                                    ),
                                              onSelectVersion: (number) =>
                                                  state.selectMessageVersion(
                                                    message,
                                                    number,
                                                  ),
                                              onShowVersions: () =>
                                                  showVersionsSheet(
                                                    context,
                                                    message: message,
                                                    onSelect: (number) => state
                                                        .selectMessageVersion(
                                                          message,
                                                          number,
                                                        ),
                                                    onDelete: (number) => state
                                                        .deleteMessageVersion(
                                                          message,
                                                          number,
                                                        ),
                                                  ),
                                              onShowStats: message.hasStats
                                                  ? () => showGenerationStats(
                                                      context,
                                                      message: message,
                                                      contextUsage: contextInfo,
                                                    )
                                                  : null,
                                              onEdit: message.streaming
                                                  ? null
                                                  : () => _editMessage(
                                                      state,
                                                      chat,
                                                      message,
                                                    ),
                                              onCreateBranch: () =>
                                                  _createBranch(
                                                    state,
                                                    chat,
                                                    message,
                                                  ),
                                              onGenerateAnswer:
                                                  canGenerateAnswer
                                                  ? () => state
                                                        .generateAnswerFrom(
                                                          chat,
                                                          message,
                                                        )
                                                  : null,
                                              needsAnswer:
                                                  index == lastMessageIndex,
                                              onResume:
                                                  message.hasPendingJob &&
                                                      !message.streaming &&
                                                      !view.sending
                                                  ? () => state.resumeMessage(
                                                      chat,
                                                      message,
                                                    )
                                                  : null,
                                            ),
                                          );
                                        },
                                      ),
                                ),
                        ),
                      ],
                    ),
                  ),
                  if (package is JsonMode &&
                      package.replies.isNotEmpty &&
                      !_selectionMode &&
                      !_voice.listening)
                    SizedBox(
                      height: 50,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        children: [
                          for (final reply in package.replies)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ActionChip(
                                label: RichText(
                                  text: TextSpan(
                                    text: reply,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelLarge,
                                  ),
                                ),
                                onPressed: () {
                                  final text = [
                                    if (_input.text.isNotEmpty) _input.text,
                                    reply,
                                  ].join('\n');
                                  _input.value = TextEditingValue(
                                    text: text,
                                    selection: TextSelection.collapsed(
                                      offset: text.length,
                                    ),
                                  );
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (_pendingAttachments.isNotEmpty)
                    _PendingImages(
                      attachments: _pendingAttachments,
                      onRemove: (attachment) => setState(
                        () => _pendingAttachments.remove(attachment),
                      ),
                    ),
                  if (!view.responseFormatText)
                    _ResponseFormatBadge(
                      format: chat.responseFormat,
                      onTap: () => showChatParams(context),
                    ),
                  if (_voice.listening)
                    _VoiceListeningBar(onStop: _toggleVoice),
                  if (contextInfo != null)
                    ContextIndicator(
                      usage: contextInfo,
                      onTap: () => showContextDetails(context, contextInfo),
                    ),
                  _Composer(
                    focusNode: _inputFocus,
                    controller: _input,
                    sending: view.sending,
                    onSend: _send,
                    onStop: state.stop,
                    onAttach: _pickImages,
                    picking: _pickingImages,
                    canAttach: view.canAttach,
                    showVoice:
                        !kIsWeb &&
                        (defaultTargetPlatform == TargetPlatform.android ||
                            defaultTargetPlatform == TargetPlatform.iOS),
                    listening: _voice.listening,
                    voiceBusy: _voice.starting,
                    onVoice: _toggleVoice,
                    onChanged: _onInputChanged,
                  ),
                ],
              ),
            ),
          );

    if (wide) {
      final width = view.sidebarWidth.clamp(240.0, 480.0);
      return Scaffold(
        key: _scaffoldKey,
        body: Row(
          children: [
            if (!view.sidebarCollapsed) ...[
              SizedBox(
                width: width,
                child: AppDrawer(
                  chatListKey: _chatListKey,
                  onNewChat: () => _newChat(closeDrawer: false),
                  onImport: _importChats,
                  onDeleteChat: _confirmDelete,
                  onRenameChat: _rename,
                  onCollapse: () => state.setSidebarCollapsed(true),
                  embedded: true,
                  closeOnSelect: false,
                ),
              ),
              SidebarResizer(
                key: const ValueKey('sidebar-resizer'),
                onDrag: (delta) => state.setSidebarWidth(width + delta),
                onReset: () => state.setSidebarWidth(320),
              ),
            ],
            Expanded(
              child: Scaffold(appBar: appBar, body: bodyContent),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      key: _scaffoldKey,
      drawer: AppDrawer(
        chatListKey: _chatListKey,
        onNewChat: () => _newChat(closeDrawer: true),
        onImport: _importChats,
        onDeleteChat: _confirmDelete,
        onRenameChat: _rename,
      ),
      appBar: appBar,
      body: bodyContent,
    );
  }
}
