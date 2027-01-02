import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'api.dart';
import 'app_log.dart';
import 'colibri.dart';
import 'colibri_launcher.dart';
import 'custom_font.dart';
import 'export_options.dart';
import 'format_utils.dart';
import 'generation_controller.dart';
import 'history_store.dart';
import 'import_options.dart';
import 'inference/context_builder.dart';
import 'inference/contracts.dart';
import 'keep_alive.dart';
import 'l10n.dart';
import 'litert_lm.dart';
import 'model_catalog.dart';
import 'models.dart';
import 'modes/chat_mode.dart';
import 'modes/interviewer.dart';
import 'modes/json_mode.dart';
import 'modes/mode_composer.dart';
import 'modes/mode_registry.dart';
import 'modes/rp/card_assistant.dart';
import 'modes/rp/roleplay.dart';
import 'plugin_client.dart';
import 'profile.dart';
import 'relay_auth.dart';
import 'secret_store.dart';
import 'server_share.dart';
import 'settings_store.dart';
import 'sync/bundle.dart';
import 'sync/crypto.dart';
import 'sync/merge.dart';
import 'sync/models.dart';
import 'sync/relay_sync.dart';
import 'sync/service.dart';
import 'sync/store.dart';

part 'app_state_approvals.dart';
part 'app_state_chats.dart';
part 'app_state_generation.dart';
part 'app_state_models.dart';
part 'app_state_modes.dart';
part 'app_state_relay.dart';
part 'app_state_rp_assistant.dart';
part 'app_state_settings.dart';
part 'app_state_transfer.dart';

class ModelFetchResult {
  ModelFetchResult({
    this.models = const [],
    this.error,
    this.warning,
    this.statusCode,
  });

  final int? statusCode;

  final List<LmModelInfo> models;
  final String? error;

  /// Non-fatal information, for example that the provider has no model list
  /// and the configured default model is used.
  final String? warning;

  bool get ok => error == null;
}

/// Visible servers that belong to one relay account. A group without an
/// account holds manual relay profiles and external API providers.
class ServerListGroup {
  const ServerListGroup({this.account, required this.servers});

  final RelayAccount? account;
  final List<ServerConfig> servers;

  String get title {
    final source = account;
    if (source == null) return L10n.t('Без аккаунта relay');
    final display = source.displayName.trim();
    if (display.isNotEmpty) return display;
    if (source.username.trim().isNotEmpty) return source.username;
    return source.normalizedUrl;
  }

  String get subtitle => account?.normalizedUrl ?? '';
}

class ImportPreview {
  const ImportPreview({
    this.servers = const [],
    this.chats = const [],
    this.legacyChats = const {},
    this.templates = const [],
    this.cancelled = false,
    this.error,
  });

  final List<ServerConfig> servers;
  final List<ChatSession> chats;
  final Set<ChatSession> legacyChats;
  final List<PromptTemplate> templates;
  final bool cancelled;
  final String? error;

  bool get ok => error == null && !cancelled && chats.isNotEmpty;

  int get messageCount =>
      chats.fold(0, (sum, chat) => sum + chat.messages.length);
}

class ImportResult {
  const ImportResult({
    this.chats = 0,
    this.servers = 0,
    this.templates = 0,
    this.skipped = 0,
    this.cancelled = false,
    this.error,
  });

  final int chats;
  final int servers;
  final int templates;
  final int skipped;
  final bool cancelled;
  final String? error;

  bool get ok => error == null && !cancelled;
}

class FontImportResult {
  const FontImportResult({this.cancelled = false, this.error});

  final bool cancelled;
  final String? error;

  bool get ok => error == null && !cancelled;
}

class LaunchApplyResult {
  const LaunchApplyResult({
    this.error,
    this.warning,
    this.command,
    this.viaBridge = false,
  });

  final String? error;
  final String? warning;
  final String? command;
  final bool viaBridge;

  bool get ok => error == null;
}

/// How much of the model context window the current chat occupies.
class ContextUsage {
  const ContextUsage({
    required this.limit,
    required this.used,
    required this.estimated,
    required this.source,
  });

  final int limit;
  final int used;

  /// true — занято посчитано приблизительно, без точного `usage`.
  final bool estimated;

  /// Откуда взят лимит: настройки запуска, загруженный инстанс или модель.
  final String source;

  int get remaining => limit <= used ? 0 : limit - used;

  double get fraction => limit <= 0 ? 0 : (used / limit).clamp(0.0, 1.0);
}

/// Upper bound for a history/profile file before it is read into memory.
const int _maxImportBytes = 32 * 1024 * 1024;

class RelayAccountResult {
  const RelayAccountResult({
    this.account,
    this.devices = 0,
    this.error,
    this.accessToken,
  });

  final RelayAccount? account;
  final int devices;
  final String? error;
  final String? accessToken;

  bool get ok => error == null;
}

class AppState extends ChangeNotifier with WidgetsBindingObserver {
  AppState({
    ModeRegistry? modes,
    LmClient? client,
    SecretStore? secretStore,
    LmClient Function()? generationClientFactory,
  }) : _baseModes =
           modes ?? ModeRegistry([const Interviewer(), const Roleplay()]),
       _client = client ?? LmClient(),
       _store = HistoryStore(secretStore: secretStore),
       _generation = GenerationController(
         clientFactory: generationClientFactory,
       ) {
    _store.onStatus = (message) {
      statusMessage = message;
      notifyListeners();
    };
    _settings = SettingsStore(
      dataProvider: () => _store.data,
      onChanged: notifyListeners,
      onSave: _store.scheduleSave,
    );
  }

  final ModeRegistry _baseModes;
  List<JsonMode>? _cachedPackages;
  late ModeRegistry _registry;
  ModeRegistry get modes {
    final packages = data.packages;
    if (!identical(packages, _cachedPackages)) {
      _registry = _baseModes.withPackages(packages);
      _cachedPackages = packages;
    }
    return _registry;
  }

  final _approvedModes = <String, (String, String, String, String)>{};
  final LmClient _client;
  final HistoryStore _store;
  late final SettingsStore _settings;
  final ModelCatalog _catalog = ModelCatalog();
  final ColibriLauncher _colibriLauncher = ColibriLauncher();
  final Map<String, List<ColibriLocalModel>> _colibriLocalModels = {};
  final Map<String, String?> _colibriModelsErrors = {};
  final Set<String> _colibriScanningServers = {};

  /// Signature of the launch settings last applied through the GPU bridge,
  /// keyed by server and model. Avoids reloading on every message.
  final Map<String, String> _bridgeApplied = {};

  /// Last known reachability per server. Missing means "not checked yet".
  final Map<String, bool> _serverOnline = {};

  /// When the mixed-mode transport was last probed for a server.
  final Map<String, DateTime> _transportCheckedAt = {};
  static const Duration _transportTtl = Duration(seconds: 45);

  /// Tool calls that `lm-computer` is waiting to confirm. The queue is polled
  /// only while this app is generating an answer that can use MCP tools.
  final StreamController<ToolApprovalRequest> _approvalController =
      StreamController<ToolApprovalRequest>.broadcast();
  Stream<ToolApprovalRequest> get approvalRequests =>
      _approvalController.stream;
  final Map<String, PluginClient> _approvalClients = {};
  final Map<String, Timer> _approvalTimers = {};
  final Map<String, int> _approvalActive = {};
  final Set<String> _approvalPolling = {};
  final Map<String, Set<String>> _approvalSeen = {};

  /// Access-token expiry per relay account, kept only in memory.
  final Map<String, DateTime> _relayAccessExpiry = {};

  /// Access tokens obtained by the relay chat sync, kept only in memory.
  final Map<String, String> _relaySyncTokens = {};
  final Map<String, Future<RelayAccountResult>> _relayRefreshes = {};
  bool _applyingRelaySync = false;

  final GenerationController _generation;

  late final SyncService sync = SyncService(
    buildBundle: _buildSyncBundle,
    applyBundle: _applySyncBundle,
    // Reuse the same secure-store wrapper as the history. On Linux without a
    // Secret Service this falls back to a private file instead of silently
    // failing to save the relay sync key.
    store: SyncStore(secretStore: _store.secretStore),
  );

  late final RelayChatSync relaySync = RelayChatSync(
    store: sync.store,
    data: () => data,
    busyChatIds: () => data.chats
        .where((chat) => isGenerating(chat))
        .map((chat) => chat.id)
        .toSet(),
    account: _relaySyncAccount,
    accessToken: _relaySyncToken,
    onMerged: _onRelayMerged,
    onChatRemoved: _onRelayChatRemoved,
  );

  AppData get data => _store.data;

  ChatSession? activeChat;
  bool initialized = false;
  bool checkingConnection = false;
  String? statusMessage;
  String? _lastModel;
  String? _rpAssistantChatId;
  bool _disposed = false;

  /// Monotonic counter for widgets that need to repaint while the active chat
  /// streams. The home screen selects only stable fields, so the message list
  /// watches this instead of rebuild the whole scaffold on every chunk.
  int revision = 0;

  /// Changes only when the chat list itself changes (title, order, pin,
  /// archive, generation start/stop), not on every streamed token. The sidebar
  /// uses it instead of subscribing to the whole state.
  int chatListRevision = 0;
  String _chatListSignature = '';

  @override
  void notifyListeners() {
    if (_disposed) return;
    revision++;
    final signature = _buildChatListSignature();
    if (signature != _chatListSignature) {
      _chatListSignature = signature;
      chatListRevision++;
    }
    super.notifyListeners();
  }

  String _buildChatListSignature() {
    final buffer = StringBuffer(data.manualChatOrder ? '1' : '0');
    buffer
      ..write('|')
      ..write(activeChat?.id ?? '');
    for (final chat in data.chats) {
      buffer
        ..write('|')
        ..write(chat.id)
        ..write(':')
        ..write(chat.title)
        ..write(':')
        ..write(chat.updatedAt.microsecondsSinceEpoch)
        ..write(':')
        ..write(chat.messages.length)
        ..write(':')
        ..write(chat.pinned ? 1 : 0)
        ..write(chat.archived ? 1 : 0)
        ..write(':')
        ..write(chat.sortOrder ?? '')
        ..write(':')
        ..write(chat.model)
        ..write(':')
        ..write(chat.mode?.fingerprint)
        ..write(isGenerating(chat) ? 1 : 0);
    }
    return buffer.toString();
  }

  /// Incremented when the app comes back from the background, so the chat can
  /// scroll to the newest text.
  int resumedTick = 0;

  List<ServerConfig> get servers => data.servers
      .where((server) => !server.relayAccessLost)
      .toList(growable: false);

  /// Servers grouped by the relay account that created them. Accounts keep the
  /// order from settings; manual and external profiles go into the last group.
  List<ServerListGroup> get serverGroups {
    final visible = servers;
    final groups = <ServerListGroup>[];
    final known = <String>{};
    for (final account in data.relayAccounts) {
      known.add(account.id);
      final linked = visible
          .where((server) => server.relayAccountId == account.id)
          .toList(growable: false);
      if (linked.isNotEmpty) {
        groups.add(ServerListGroup(account: account, servers: linked));
      }
    }
    final rest = visible
        .where((server) => !known.contains(server.relayAccountId))
        .toList(growable: false);
    if (rest.isNotEmpty) {
      groups.add(ServerListGroup(servers: rest));
    }
    return List.unmodifiable(groups);
  }

  List<ChatSession> get chats {
    final list = [...data.chats];
    list.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      if (data.manualChatOrder) {
        final aOrder = a.sortOrder;
        final bOrder = b.sortOrder;
        if (aOrder != null || bOrder != null) {
          if (aOrder == null) return 1;
          if (bOrder == null) return -1;
          final byOrder = aOrder.compareTo(bOrder);
          if (byOrder != 0) return byOrder;
        }
      }
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return list;
  }

  bool isGenerating(ChatSession chat) => _generation.isGenerating(chat.id);

  /// Only the open chat controls the composer; other chats may generate in
  /// parallel.
  bool get sending => activeChat != null && isGenerating(activeChat!);

  List<ChatSession> get activeChats =>
      chats.where((chat) => !chat.archived).toList(growable: false);

  List<ChatSession> get archivedChats =>
      chats.where((chat) => chat.archived).toList(growable: false);

  /// Next position that puts a chat on top of its group. Null while the list
  /// still uses the automatic recency order.
  int? _topSortOrder({required bool archived, required bool pinned}) {
    if (!data.manualChatOrder) return null;
    int? min;
    for (final chat in data.chats) {
      if (chat.archived != archived || chat.pinned != pinned) continue;
      final order = chat.sortOrder;
      if (order == null) continue;
      if (min == null || order < min) min = order;
    }
    return min == null ? 0 : min - 1;
  }

  void _placeAtGroupTop(ChatSession chat) {
    final order = _topSortOrder(archived: chat.archived, pinned: chat.pinned);
    if (order != null) chat.sortOrder = order;
  }

  /// Applies the new order of one visible group. The first call switches the
  /// sidebar to manual order, so later messages no longer move chats up.
  void reorderChatGroup(
    List<ChatSession> ordered, {
    required bool archived,
    required bool pinned,
  }) {
    if (ordered.isEmpty) return;
    final current = chats;
    bool inGroup(ChatSession chat) =>
        chat.archived == archived && chat.pinned == pinned;
    final group = current.where(inGroup).toList(growable: false);
    if (group.length != ordered.length) return;
    final expected = {for (final chat in group) chat.id};
    if (expected.length != ordered.length) return;
    if (!ordered.every((chat) => inGroup(chat) && expected.contains(chat.id))) {
      return;
    }
    var unchanged = true;
    for (var i = 0; i < group.length; i++) {
      if (group[i].id != ordered[i].id) {
        unchanged = false;
        break;
      }
    }
    if (unchanged) return;

    final result = <ChatSession>[];
    var inserted = false;
    for (final chat in current) {
      if (inGroup(chat)) {
        if (!inserted) {
          result.addAll(ordered);
          inserted = true;
        }
        continue;
      }
      result.add(chat);
    }
    if (!inserted) return;
    for (var i = 0; i < result.length; i++) {
      result[i].sortOrder = i;
    }
    data.manualChatOrder = true;
    _scheduleSave();
    notifyListeners();
  }

  bool isServerOnline(String? serverId) {
    if (serverId == null) return true;
    return _serverOnline[serverId] ?? true;
  }

  bool get isOffline {
    final server = activeServer;
    return server != null && !isServerOnline(server.id);
  }

  /// Test hook for the connectivity banner.
  @visibleForTesting
  void setServerOnlineForTest(String serverId, bool online) {
    _serverOnline[serverId] = online;
    notifyListeners();
  }

  List<LmModelInfo> modelsFor(String serverId) => _catalog.modelsFor(serverId);

  LmModelInfo? modelInfo(String? serverId, String? modelKey) {
    if (serverId == null || modelKey == null) return null;
    for (final model in _catalog.modelsFor(serverId)) {
      if (model.key == modelKey) return model;
    }
    return null;
  }

  /// Estimates how much of the model context window the chat already uses.
  /// Returns null while the context limit is unknown.
  ContextUsage? contextUsage(ChatSession chat) {
    if (chat.isLiteRt) return null;
    final info = modelInfo(chat.serverId, chat.model);
    final server = serverById(chat.serverId);
    final managesModel = server?.supportsModelManagement ?? true;
    // colibri's context is fixed by `coli serve`; a launch-preset value left
    // over from LM Studio must not override it.
    final configured = managesModel ? chat.launch.contextLength : null;
    int? limit;
    var source = 'модель';
    if (configured != null && configured > 0) {
      limit = configured;
      source = 'настройки запуска';
    } else {
      final loaded = info?.instance?.contextLength;
      if (loaded != null && loaded > 0) {
        limit = loaded;
        source = 'загруженная модель';
      } else if (info?.maxContextLength != null &&
          info!.maxContextLength! > 0) {
        limit = info.maxContextLength;
      }
    }
    if (limit == null) return null;
    final max = info?.maxContextLength;
    if (max != null && max > 0 && limit > max) limit = max;

    var estimated = false;
    var used = 0;
    var baseIndex = -1;
    int? baseTokens;
    for (var i = chat.messages.length - 1; i >= 0; i--) {
      final message = chat.messages[i];
      if (message.role == 'assistant' && message.displayTotalTokens != null) {
        baseIndex = i;
        baseTokens = message.displayTotalTokens;
        estimated = message.displayTokensEstimated;
        break;
      }
    }
    if (baseTokens != null) {
      used = baseTokens;
      // Messages sent after that answer are not included in its prompt yet.
      for (var i = baseIndex + 1; i < chat.messages.length; i++) {
        final message = chat.messages[i];
        final tokens =
            estimateTokens(message.displayContent) +
            message.attachments.length * 256;
        if (tokens > 0) {
          used += tokens;
          estimated = true;
        }
      }
    } else {
      // No exact usage yet: estimate the whole visible history.
      used = estimateTokens(chat.systemPrompt);
      for (final message in chat.messages) {
        used +=
            estimateTokens(message.displayContent) +
            message.attachments.length * 256;
      }
      estimated = true;
    }
    if (used < 0) used = 0;
    if (used > limit) used = limit;

    return ContextUsage(
      limit: limit,
      used: used,
      estimated: estimated,
      source: source,
    );
  }

  /// True when the next message alone would not fit into the free context.
  bool exceedsContext(ChatSession chat, String text, {int imageCount = 0}) {
    final usage = contextUsage(chat);
    if (usage == null) return false;
    return estimateTokens(text) + imageCount * 256 > usage.remaining;
  }

  ProviderCapabilities capabilitiesFor(ChatSession chat) {
    if (chat.isLiteRt) return ProviderCapabilities.local;
    final server = remoteForChat(chat);
    if (server == null) {
      return const ProviderCapabilities(
        images: true,
        structuredOutput: true,
        tools: false,
        bridgeJobs: false,
      );
    }
    return ProviderCapabilities.remote(
      server,
      vision: modelInfo(server.id, chat.model)?.vision,
    );
  }

  /// Missing local weights must never cause a remote fallback.
  ServerConfig? remoteForChat(ChatSession? chat) {
    if (chat == null || chat.serverId.isEmpty) return activeServer;
    if (chat.isLiteRt) return null;
    return serverById(chat.serverId);
  }

  ServerConfig? serverById(String? id) {
    if (id != null) {
      for (final server in data.servers) {
        if (server.id == id) return server;
      }
    }
    return null;
  }

  ServerConfig? get activeServer {
    final id = data.activeServerId;
    if (id == disconnectedServerId) return null;
    final visible = servers;
    if (id == null) {
      return visible.isNotEmpty ? visible.first : null;
    }
    final server = serverById(id);
    if (server != null && !server.relayAccessLost) return server;
    return visible.isNotEmpty ? visible.first : null;
  }

  /// An empty [AppData.activeServerId] is the explicit "disconnected" state.
  static const String disconnectedServerId = '';

  bool get isDisconnected => data.activeServerId == disconnectedServerId;

  @override
  void dispose() {
    _disposed = true;
    try {
      WidgetsBinding.instance.removeObserver(this);
    } catch (_) {
      // Unit tests may create AppState without a Flutter binding.
    }
    sync.dispose();
    relaySync.dispose();
    _stopAllApprovals();
    _approvalController.close();
    _store.dispose();
    _generation.dispose();
    _client.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      // Persist the partial answer immediately: if the process is killed while
      // frozen, the text received so far is not lost.
      unawaited(sync.stopListener());
      relaySync.onPause();
      _store.cancelScheduledSave();
      _saveNow().catchError((Object error) {
        statusMessage = L10n.tf('Не удалось сохранить: {error}', {
          'error': error,
        });
        notifyListeners();
      });
    } else if (state == AppLifecycleState.resumed) {
      resumedTick++;
      if (sync.enabled) unawaited(sync.startListener());
      relaySync.onResume();
      // A bridge job may still be generating on the server after the network
      // dropped or the app was frozen. Re-attach the open chat; other chats
      // can be resumed explicitly with the button under the answer.
      unawaited(_resumePendingJobs(onlyChat: activeChat));
      if (isOffline) unawaited(reconnect());
      notifyListeners();
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    if (data.appLanguage == AppLanguage.system) {
      _applyLanguage();
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------- lifecycle

  Future<void> init() async {
    await _store.load();
    sanitizeRelayLinks();
    try {
      await sync.init();
    } catch (error) {
      AppLog.instance.warning(
        'Не удалось загрузить настройки синхронизации',
        detail: '$error',
      );
    }
    await _loadCustomFont();
    data.activeServerId ??= data.servers.isNotEmpty
        ? data.servers.first.id
        : null;
    _applyLanguage();
    initialized = true;
    WidgetsBinding.instance.addObserver(this);
    notifyListeners();
    if (data.relayAccounts.isNotEmpty) {
      unawaited(refreshRelayAccounts());
    }
    unawaited(relaySync.init());
    unawaited(_resumePendingJobs());
    if (sync.enabled) unawaited(sync.startAtStartup());
  }

  Future<SyncBundle> _buildSyncBundle(SyncIdentity identity) async {
    final exclude = data.chats
        .where((chat) => isGenerating(chat))
        .map((chat) => chat.id)
        .toSet();
    final tombstones = <SyncTombstone>[];
    for (final entry in sync.store.tombstones.entries) {
      ChatSession? local;
      for (final chat in data.chats) {
        if (chat.id == entry.key) {
          local = chat;
          break;
        }
      }
      if (local != null &&
          (local.isLiteRt != sync.store.localTombstones.contains(entry.key) ||
              (local.mode != null) !=
                  sync.store.modeTombstones.contains(entry.key))) {
        continue;
      }
      if (local != null &&
          (!local.syncEnabled || local.updatedAt.isAfter(entry.value))) {
        // The chat was edited after the deletion; the edit wins.
        continue;
      }
      if (local != null) exclude.add(local.id);
      tombstones.add(sync.store.deletion(entry.key));
    }
    return SyncBundle.fromData(
      data,
      deviceId: identity.deviceId,
      deviceName: identity.name,
      excludeChatIds: exclude,
      tombstones: tombstones,
    );
  }

  Future<SyncMergeResult> _applySyncBundle(SyncBundle bundle) async {
    if (bundle.deviceId == sync.deviceId) return const SyncMergeResult();
    final localChats = {for (final c in data.chats) c.id: c};
    await sync.rememberTombstones(
      bundle.tombstones.where(
        (t) =>
            (!t.mode || bundle.supportsModes) &&
            (!t.local || bundle.supportsSources) &&
            (localChats[t.chatId]?.syncEnabled ?? true) &&
            (localChats[t.chatId]?.isLiteRt ?? t.local) == t.local &&
            (!sync.store.localTombstones.contains(t.chatId) || t.local) &&
            (!localChats.containsKey(t.chatId) ||
                (localChats[t.chatId]!.mode != null) == t.mode) &&
            (!sync.store.modeTombstones.contains(t.chatId) || t.mode),
      ),
    );
    final result = mergeSyncBundle(
      data: data,
      remote: bundle,
      localDeviceId: sync.deviceId,
      busyChatIds: data.chats
          .where((chat) => isGenerating(chat))
          .map((chat) => chat.id)
          .toSet(),
    );
    for (final id in result.deletedChatIds) {
      _approvedModes.remove(id);
    }
    if (result.deletedChatIds.contains(activeChat?.id)) {
      final available = activeChats;
      activeChat = available.isEmpty ? null : available.first;
      if (activeChat == null) newChat();
    }
    if (result.changed) {
      if (result.serversAdded > 0) _bridgeApplied.clear();
      _scheduleSave();
      notifyListeners();
      AppLog.instance.info(
        'Синхронизация применена',
        detail:
            'чатов: +${result.chatsAdded} / ~${result.chatsUpdated} / '
            '-${result.chatsDeleted}, '
            'сообщений: +${result.messagesAdded} / ~${result.messagesMerged}',
      );
    }
    return result;
  }

  RelayAccount? _relaySyncAccount() {
    if (data.relayAccounts.isEmpty) return null;
    final selected = sync.store.relay.accountId;
    for (final account in data.relayAccounts) {
      if (account.id == selected) return account;
    }
    return data.relayAccounts.first;
  }

  Future<String?> _relaySyncToken(RelayAccount account) async {
    final cached = _relaySyncTokens[account.id];
    final expiry = _relayAccessExpiry[account.id];
    if (cached != null &&
        expiry != null &&
        DateTime.now().isBefore(expiry.subtract(const Duration(minutes: 2)))) {
      return cached;
    }
    final result = await syncRelayAccount(account, notify: false);
    if (!result.ok) return null;
    return result.accessToken ?? _relaySyncTokens[account.id];
  }

  Future<void> _onRelayMerged() async {
    _applyingRelaySync = true;
    try {
      _scheduleSave();
      notifyListeners();
    } finally {
      _applyingRelaySync = false;
    }
  }

  void _onRelayChatRemoved(ChatSession removed) {
    final chatId = removed.id;
    _approvedModes.remove(chatId);
    if (activeChat?.id == chatId) {
      activeChat = data.chats.isNotEmpty ? data.chats.first : null;
    }
    unawaited(
      sync.recordDeletedChats(
        [chatId],
        modeIds: {if (removed.mode != null) chatId},
      ),
    );
    notifyListeners();
  }

  /// Test hook: lets a test point the history at a temporary directory.
  @visibleForTesting
  Future<File> Function()? get dataFileOverride => _store.dataFileOverride;

  @visibleForTesting
  set dataFileOverride(Future<File> Function()? value) {
    _store.dataFileOverride = value;
  }

  /// Test hook: runs the same serialised save used by the app.
  @visibleForTesting
  Future<void> saveForTest() => _store.saveForTest();

  /// Test hook: cancels the debounced history save so no timer outlives a
  /// widget test.
  @visibleForTesting
  void cancelPendingSaveForTest() => _store.cancelScheduledSave();

  /// Test hook: fills the model cache without a network request.
  @visibleForTesting
  void setModelsForTest(String serverId, List<LmModelInfo> models) {
    _catalog.set(serverId, models);
  }

  void _scheduleSave() {
    _store.scheduleSave();
    if (!_applyingRelaySync) relaySync.onLocalChange();
  }

  /// Lets the import/export part call [notifyListeners] without exposing it.
  void _notifyTransfer() => notifyListeners();

  Future<void> _saveNow() => _store.saveNow();

  Future<void> _deleteServerSecrets(String serverId) =>
      _store.deleteServerSecrets(serverId);

  // ------------------------------------------------------------------ servers

  void addServer(ServerConfig server) {
    data.servers.add(server);
    data.activeServerId ??= server.id;
    _store.markSecretsDirty();
    _scheduleSave();
    notifyListeners();
  }

  ServerShareImportResult importSharedServers(SharedServerBundle bundle) {
    final result = mergeSharedServers(data, bundle);
    if (result.changed) {
      if (result.tokensImported > 0) _store.markSecretsDirty();
      _scheduleSave();
      notifyListeners();
      AppLog.instance.info(
        'Импортированы серверы',
        detail:
            'добавлено: ${result.added}, обновлено: ${result.updated}, '
            'токенов: ${result.tokensImported}',
      );
    }
    return result;
  }

  void updateServer(ServerConfig server) {
    final index = data.servers.indexWhere((s) => s.id == server.id);
    if (index != -1) {
      final previous = data.servers[index];
      if (previous.baseUrl.trim() != server.baseUrl.trim()) {
        server.resolvedProtocol = null;
      }
    }
    if (index == -1) {
      data.servers.add(server);
    } else {
      data.servers[index] = server;
    }
    _bridgeApplied.removeWhere((key, _) => key.startsWith('${server.id}|'));
    _generation.resetBridgeForServer(server.id);
    _store.markSecretsDirty();
    _scheduleSave();
    notifyListeners();
  }

  void deleteServer(String id) {
    data.servers.removeWhere((s) => s.id == id);
    _catalog.remove(id);
    _bridgeApplied.removeWhere((key, _) => key.startsWith('$id|'));
    _generation.resetBridgeForServer(id);
    if (data.activeServerId == id) {
      data.activeServerId = data.servers.isNotEmpty
          ? data.servers.first.id
          : null;
    }
    unawaited(_deleteServerSecrets(id));
    _scheduleSave();
    notifyListeners();
  }

  // ---------------------------------------------------------- relay accounts

  static String _relayRefreshKey(String accountId) =>
      'relay.account.$accountId.refresh';

  /// Logs in to a relay account and turns its devices into server profiles.
  void setActiveServer(String id) {
    data.activeServerId = id;
    _scheduleSave();
    notifyListeners();
  }

  /// Makes [server] active and checks that it is reachable.
  Future<ModelFetchResult> connectToServer(ServerConfig server) async {
    final chat = activeChat;
    final switched =
        chat != null && !chat.isLiteRt && chat.serverId != server.id;
    data.activeServerId = server.id;
    if (switched) {
      // The open chat must follow the newly connected server; otherwise the
      // header shows one server while messages are sent to another.
      chat.serverId = server.id;
      chat.model = '';
    }
    _scheduleSave();
    notifyListeners();

    final result = await refreshModels(server);
    if (result.error == null &&
        chat != null &&
        !chat.isLiteRt &&
        chat.model.isEmpty) {
      final preferred = server.defaultModel.trim();
      if (preferred.isNotEmpty) {
        setChatModel(chat, preferred);
      } else {
        final llm = result.models.where((model) => model.isLlm).toList();
        if (llm.isNotEmpty) setChatModel(chat, llm.first.key);
      }
    }
    return result;
  }

  /// Stops talking to the active server until the user connects again.
  void disconnectServer() {
    if (isDisconnected) return;
    final chat = activeChat;
    if (chat != null && isGenerating(chat)) _generation.stop(chat.id);
    data.activeServerId = disconnectedServerId;
    _scheduleSave();
    notifyListeners();
  }

  void _rejectDisconnected() {
    statusMessage = L10n.t('Сервер отключён. Подключитесь в настройках.');
    notifyListeners();
  }

  /// Chooses LAN or relay for a mixed server. Returns null when the decision is
  /// already known, so a chat can start without yielding to the event loop.
  Future<void>? prepareTransport(ServerConfig server, {bool force = false}) {
    if (!server.supportsModelManagement) {
      server.relayActive = false;
      return null;
    }
    if (server.connectionMode != ServerConnectionMode.mixed) {
      server.relayActive = false;
      return null;
    }
    if (!server.relayConfigured) {
      server.relayActive = false;
      return null;
    }
    final last = _transportCheckedAt[server.id];
    if (!force &&
        last != null &&
        DateTime.now().difference(last) < _transportTtl) {
      return null;
    }
    return _probeTransport(server);
  }

  Future<void> _probeTransport(ServerConfig server) async {
    var lan = false;
    if (server.lanBase.isNotEmpty && server.lanSecurityError == null) {
      lan = await _client.probeLocal(server);
    }
    final next = !lan;
    final changed = server.relayActive != next;
    server.relayActive = next;
    _transportCheckedAt[server.id] = DateTime.now();
    if (changed) notifyListeners();
  }

  Future<void> resolveTransport(
    ServerConfig server, {
    bool force = false,
  }) async {
    final pending = prepareTransport(server, force: force);
    if (pending != null) await pending;
  }

  /// Manual override for a mixed server.
  void setTransport(ServerConfig server, {required bool relay}) {
    final next = relay && server.relayConfigured;
    if (server.relayActive == next) return;
    server.relayActive = next;
    _transportCheckedAt[server.id] = DateTime.now();
    notifyListeners();
  }

  String transportName(ServerConfig server) =>
      server.usesRelay ? 'relay' : 'LAN';

  /// Resolves [ServerProtocol.auto] once per launch. A failed probe leaves the
  /// previous assumption in place, so an offline profile still opens.
  Future<void> _detectProtocolIfNeeded(ServerConfig server) async {
    if (server.protocol != ServerProtocol.auto ||
        server.resolvedProtocol != null) {
      return;
    }
    final detected = await _client.detectProtocol(server);
    if (detected == null) return;
    server.resolvedProtocol = detected;
    AppLog.instance.info(
      'Определён тип сервера',
      detail: '${server.name}: ${detected.name}',
    );
    notifyListeners();
  }

  Future<ModelFetchResult> refreshModels(ServerConfig server) async {
    if (!server.isExternal && server.relayAccountId.isNotEmpty) {
      await ensureRelayToken(server);
    }
    if (!server.isExternal) {
      await resolveTransport(server);
      await _detectProtocolIfNeeded(server);
    }
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        var models = await _client.fetchModelsInfo(server);
        var usedDefault = false;
        if (server.isExternal &&
            models.isEmpty &&
            server.defaultModel.trim().isNotEmpty) {
          models = [
            LmModelInfo(
              key: server.defaultModel.trim(),
              displayName: server.defaultModel.trim(),
            ),
          ];
          usedDefault = true;
        }
        _catalog.set(server.id, models);
        _serverOnline[server.id] = true;
        notifyListeners();
        final warning = usedDefault
            ? L10n.tf('Список моделей недоступен — используется {model}', {
                'model': server.defaultModel.trim(),
              })
            : null;
        return ModelFetchResult(models: models, warning: warning);
      } catch (error) {
        lastError = error;
        if (server.isExternal &&
            server.defaultModel.trim().isNotEmpty &&
            error is ApiException &&
            (error.statusCode == 404 || error.statusCode == 405)) {
          final fallback = [
            LmModelInfo(
              key: server.defaultModel.trim(),
              displayName: server.defaultModel.trim(),
            ),
          ];
          _catalog.set(server.id, fallback);
          _serverOnline[server.id] = true;
          notifyListeners();
          return ModelFetchResult(
            models: fallback,
            warning: L10n.tf(
              'Список моделей недоступен — используется {model}',
              {'model': server.defaultModel.trim()},
            ),
          );
        }
        if (attempt == 0 &&
            !server.isExternal &&
            error is ApiException &&
            error.message.contains('401') &&
            server.relayAccountId.isNotEmpty) {
          final account = data.relayAccounts
              .where((item) => item.id == server.relayAccountId)
              .toList();
          if (account.isNotEmpty) {
            final synced = await syncRelayAccount(account.first, notify: false);
            if (synced.ok) continue;
          }
        }
        // A network failure in mixed mode may simply mean that the phone left
        // the LAN. Flip the transport and try the other route once.
        if (attempt == 0 &&
            !server.isExternal &&
            error is! ApiException &&
            server.connectionMode == ServerConnectionMode.mixed &&
            server.relayConfigured) {
          server.relayActive = !(server.relayActive ?? true);
          _transportCheckedAt[server.id] = DateTime.now();
          notifyListeners();
          continue;
        }
        // Retry once for transient network failures. HTTP errors (bad token,
        // wrong address, missing endpoint) will not fix themselves.
        if (attempt == 0 && error is! ApiException) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
          continue;
        }
        break;
      }
    }
    var message = lastError is ApiException
        ? lastError.message
        : friendlyNetworkError(lastError ?? 'Неизвестная ошибка');
    if (server.isExternal &&
        lastError is ApiException &&
        (lastError.statusCode == 404 || lastError.statusCode == 405)) {
      message = L10n.t(
        'Список моделей недоступен. Укажите ID модели вручную '
        'в выборе модели.',
      );
    }
    // A readable HTTP error still means the server is reachable; only network
    // failures should raise the "нет связи" banner.
    _serverOnline[server.id] = lastError is ApiException;
    AppLog.instance.warning(
      'Не удалось получить список моделей',
      detail: '${server.normalizedBase}: $message',
    );
    notifyListeners();
    return ModelFetchResult(
      error: message,
      statusCode: lastError is ApiException ? lastError.statusCode : null,
    );
  }

  /// colibri's native telemetry, used by the server card and the chat panel.
  Future<ColibriHealth> colibriHealth(ServerConfig server) async {
    await resolveTransport(server);
    return _client.fetchColibriHealth(server);
  }

  Future<ColibriExperts> colibriExperts(
    ServerConfig server, {
    int? since,
  }) async {
    await resolveTransport(server);
    return _client.fetchColibriExperts(server, since: since);
  }

  Future<ColibriProfile> colibriProfile(ServerConfig server) async {
    await resolveTransport(server);
    return _client.fetchColibriProfile(server);
  }

  Future<ColibriPower> colibriPower(ServerConfig server) async {
    await resolveTransport(server);
    return _client.fetchColibriPower(server);
  }

  // ---------------------------------------------------- colibri local launch

  bool get colibriSupportsLocalLaunch => ColibriLauncher.supportsLocalLaunch;

  /// A local colibri profile that asked to be offered at startup, if any.
  ServerConfig? get startupColibriServer {
    bool candidate(ServerConfig server) =>
        server.hasLoopbackBase &&
        server.colibriAskOnStart &&
        (server.isColibri ||
            (server.protocol == ServerProtocol.auto &&
                server.colibriModel.isNotEmpty));
    final active = activeServer;
    if (active != null && candidate(active)) return active;
    for (final server in data.servers) {
      if (candidate(server)) return server;
    }
    return null;
  }

  Future<bool> isColibriReachable(ServerConfig server) async {
    try {
      return await _client.probeLocal(server);
    } catch (_) {
      return false;
    }
  }

  List<ColibriLocalModel> colibriLocalModelsFor(ServerConfig server) =>
      _colibriLocalModels[server.id] ?? const [];

  String? colibriModelsErrorFor(ServerConfig server) =>
      _colibriModelsErrors[server.id];

  bool colibriScanningFor(ServerConfig server) =>
      _colibriScanningServers.contains(server.id);

  bool isColibriRunning(ServerConfig server) =>
      _colibriLauncher.isRunning(server.id);

  List<String> colibriLogs(ServerConfig server) =>
      _colibriLauncher.logsFor(server.id);

  Future<void> scanColibriModels(ServerConfig server) async {
    if (_colibriScanningServers.contains(server.id)) return;
    _colibriScanningServers.add(server.id);
    _colibriModelsErrors[server.id] = null;
    notifyListeners();
    try {
      final directory = server.effectiveColibriModelsDir;
      if (directory.isEmpty) {
        _colibriModelsErrors[server.id] = 'Не задан каталог моделей colibri.';
        _colibriLocalModels[server.id] = const [];
      } else {
        final models = await _colibriLauncher.listModels(directory);
        _colibriLocalModels[server.id] = models;
        if (models.isEmpty) {
          _colibriModelsErrors[server.id] =
              'В каталоге нет моделей colibri: $directory';
        } else if (server.colibriModel.isEmpty ||
            !models.any((m) => m.path == server.colibriModel)) {
          server.colibriModel = models.first.path;
          _scheduleSave();
        }
      }
    } catch (error) {
      _colibriModelsErrors[server.id] = '$error';
      _colibriLocalModels[server.id] = const [];
    } finally {
      _colibriScanningServers.remove(server.id);
      notifyListeners();
    }
  }

  void selectColibriModel(ServerConfig server, ColibriLocalModel model) {
    server.colibriModel = model.path;
    _scheduleSave();
    notifyListeners();
  }

  void setColibriAskOnStart(ServerConfig server, bool value) {
    if (server.colibriAskOnStart == value) return;
    server.colibriAskOnStart = value;
    _scheduleSave();
    notifyListeners();
  }

  Future<ColibriLaunchResult> launchColibriModel(
    ServerConfig server,
    ColibriLocalModel model,
  ) async {
    server.colibriModel = model.path;
    if (server.colibriPort < 1 || server.colibriPort > 65535) {
      server.colibriPort = 8000;
    }
    if (server.colibriHost.trim().isEmpty) {
      server.colibriHost = '127.0.0.1';
    }
    _scheduleSave();
    notifyListeners();
    final result = await _colibriLauncher.start(
      server: server,
      model: model,
      onChanged: notifyListeners,
    );
    if (result.ok) {
      server.protocol = ServerProtocol.colibri;
      server.resolvedProtocol = ServerProtocol.colibri;
      server.baseUrl = result.baseUrl ?? server.colibriBaseUrl;
      _catalog.remove(server.id);
      _scheduleSave();
      notifyListeners();
      if (result.ready) {
        await refreshModels(server);
      } else {
        statusMessage =
            'colibri запускается; модель ещё загружается. Проверьте логи.';
        notifyListeners();
      }
    }
    return result;
  }

  Future<void> stopColibri(ServerConfig server) async {
    await _colibriLauncher.stop(server, onChanged: notifyListeners);
    notifyListeners();
  }

  /// Re-checks the active server after the user taps "Повторить".
  Future<void> reconnect() async {
    final server = activeServer;
    if (server == null || checkingConnection) return;
    checkingConnection = true;
    notifyListeners();
    final result = await refreshModels(server);
    checkingConnection = false;
    if (result.error == null) {
      statusMessage = L10n.t('Подключение восстановлено');
    } else if (isServerOnline(server.id)) {
      statusMessage = result.error;
    }
    notifyListeners();
  }

  // -------------------------------------------------------------------- chats

  // ------------------------------------------------------------------ import

  /// Opens a JSON export and returns its contents without changing anything.
}
