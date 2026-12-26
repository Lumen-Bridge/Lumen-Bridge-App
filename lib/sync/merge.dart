import 'dart:convert';

import '../l10n.dart';
import '../models.dart';
import 'bundle.dart';

class SyncMergeResult {
  const SyncMergeResult({
    this.chatsAdded = 0,
    this.chatsUpdated = 0,
    this.chatsDeleted = 0,
    this.deletedChatIds = const [],
    this.messagesAdded = 0,
    this.messagesMerged = 0,
    this.serversAdded = 0,
    this.serverIdsRemapped = 0,
  });

  final int chatsAdded;
  final int chatsUpdated;
  final int chatsDeleted;
  final List<String> deletedChatIds;
  final int messagesAdded;
  final int messagesMerged;
  final int serversAdded;
  final int serverIdsRemapped;

  bool get changed =>
      chatsAdded > 0 ||
      chatsUpdated > 0 ||
      chatsDeleted > 0 ||
      messagesAdded > 0 ||
      messagesMerged > 0 ||
      serversAdded > 0;

  SyncMergeResult operator +(SyncMergeResult other) => SyncMergeResult(
    chatsAdded: chatsAdded + other.chatsAdded,
    chatsUpdated: chatsUpdated + other.chatsUpdated,
    chatsDeleted: chatsDeleted + other.chatsDeleted,
    deletedChatIds: [...deletedChatIds, ...other.deletedChatIds],
    messagesAdded: messagesAdded + other.messagesAdded,
    messagesMerged: messagesMerged + other.messagesMerged,
    serversAdded: serversAdded + other.serversAdded,
    serverIdsRemapped: serverIdsRemapped + other.serverIdsRemapped,
  );
}

/// Merges a remote snapshot into [data] in place.
///
/// Local server settings win on conflicts; missing servers are added without
/// tokens. Chats and messages are unioned by id; when two versions of the same
/// message differ, the newer one wins and the other is preserved as a version.
SyncMergeResult mergeSyncBundle({
  required AppData data,
  required SyncBundle remote,
  required String localDeviceId,
  Set<String> busyChatIds = const {},
}) {
  var result = const SyncMergeResult();

  final serverMap = <String, String>{};
  for (final raw in remote.servers) {
    final incoming = ServerConfig.fromJson(raw);
    incoming.apiKey = '';
    incoming.bridgeToken = '';
    incoming.pluginToken = '';
    incoming.relayToken = '';

    ServerConfig? match;
    for (final current in data.servers) {
      if (current.id == incoming.id) {
        match = current;
        break;
      }
    }
    if (match == null && incoming.normalizedBase.isNotEmpty) {
      for (final current in data.servers) {
        if (current.normalizedBase.toLowerCase() ==
            incoming.normalizedBase.toLowerCase()) {
          match = current;
          break;
        }
      }
    }

    if (match == null) {
      final rawMap = incoming.toJson(includeSecrets: false);
      if ((rawMap['id'] as String? ?? '').trim().isEmpty) {
        rawMap['id'] = newId();
      }
      final target = ServerConfig.fromJson(rawMap)
        ..apiKey = ''
        ..bridgeToken = ''
        ..pluginToken = ''
        ..relayToken = '';
      data.servers.add(target);
      serverMap[incoming.id] = target.id;
      result = result + const SyncMergeResult(serversAdded: 1);
    } else {
      serverMap[incoming.id] = match.id;
    }
  }
  data.activeServerId ??= data.servers.isNotEmpty
      ? data.servers.first.id
      : null;

  final localChats = {for (final chat in data.chats) chat.id: chat};
  for (final raw in remote.chats) {
    final remoteChat = ChatSession.fromJson(raw);
    if (remoteChat.id.trim().isEmpty || !remoteChat.syncEnabled) continue;
    if (remoteChat.mode != null && !remote.supportsModes) continue;

    final localChat = localChats[remoteChat.id];
    if (localChat != null && localChat.isLiteRt != remoteChat.isLiteRt) {
      continue;
    }
    final mappedServer = serverMap[remoteChat.serverId];
    if (!remoteChat.isLiteRt && mappedServer != null) {
      if (mappedServer != remoteChat.serverId) {
        result = result + const SyncMergeResult(serverIdsRemapped: 1);
      }
      remoteChat.serverId = mappedServer;
    } else if (!raw.containsKey('source') &&
        !remoteChat.isLiteRt &&
        (remoteChat.serverId.isEmpty ||
            !data.servers.any((server) => server.id == remoteChat.serverId))) {
      // An old peer may omit the server profile. Keep the existing route.
      final fallback =
          localChat?.serverId ??
          data.activeServerId ??
          (data.servers.isNotEmpty ? data.servers.first.id : '');
      if (fallback.isNotEmpty) remoteChat.serverId = fallback;
    }

    if (localChat == null) {
      // Empty drafts are local UI state. Older peers may still send them, but
      // they must not turn into phantom chats on this device.
      if (remoteChat.messages.isEmpty) continue;
      data.chats.add(remoteChat);
      localChats[remoteChat.id] = remoteChat;
      result = result + const SyncMergeResult(chatsAdded: 1);
      continue;
    }

    if ((localChat.mode == null) != (remoteChat.mode == null)) continue;
    // Never combine private history with a remote chat sharing its ID.
    if (!localChat.syncEnabled) {
      continue;
    }
    if (localChat.source != remoteChat.source && raw.containsKey('source')) {
      continue;
    }
    // Never overwrite a chat that is still generating on this device.
    if (busyChatIds.contains(localChat.id)) continue;
    if (localChat.messages.any((message) => message.hasPendingJob)) continue;

    final here = localChat.mode?.fingerprint;
    final there = remoteChat.mode?.fingerprint;
    if (here != null && there != null && here != there) {
      final descendant = remoteChat.modeAncestors.contains(here);
      final ancestor = localChat.modeAncestors.contains(there);
      final conflict = descendant == ancestor;
      final remoteWins = conflict
          ? remoteChat.updatedAt.isAfter(localChat.updatedAt) ||
                (remoteChat.updatedAt.isAtSameMomentAs(localChat.updatedAt) &&
                    there.compareTo(here) > 0)
          : descendant;
      if (conflict) {
        // Preserve the losing scene before merging any messages. Stable ids
        // prevent another copy when the same offline edit is replayed.
        final losing = remoteWins ? localChat : remoteChat;
        final id = '${losing.id}-conflict-${losing.mode!.fingerprint}';
        if (!localChats.containsKey(id)) {
          final copy = ChatSession.fromJson(losing.toJson()..['id'] = id)
            ..title = L10n.tf('Конфликт режима · {title}', {
              'title': losing.title,
            })
            ..archived = false
            ..syncEnabled = false;
          data.chats.add(copy);
          localChats[id] = copy;
          result = result + const SyncMergeResult(chatsAdded: 1);
        }
      }
      if (remoteWins) {
        localChat.mode = remoteChat.mode;
        localChat.modeAncestors = remoteChat.modeAncestors;
      }
    }
    final chatResult = _mergeChat(localChat, remoteChat);
    if (!chatResult.changed && localChat.mode?.fingerprint != here) {
      result = result + const SyncMergeResult(chatsUpdated: 1);
    }
    if (chatResult.changed) {
      result =
          result +
          SyncMergeResult(
            chatsUpdated: 1,
            messagesAdded: chatResult.messagesAdded,
            messagesMerged: chatResult.messagesMerged,
          );
    }
  }

  // Apply deletions after the chat merge so a tombstone also covers a chat
  // that arrived in the same bundle. A local edit newer than the tombstone
  // wins, which lets an edit made after a deletion on another device survive.
  for (final tombstone in remote.tombstones) {
    final localChat = localChats[tombstone.chatId];
    if (localChat == null || !localChat.syncEnabled) continue;
    if (localChat.isLiteRt != tombstone.local ||
        (tombstone.local && !remote.supportsSources) ||
        (localChat.mode != null) != tombstone.mode ||
        (tombstone.mode && !remote.supportsModes)) {
      continue;
    }
    if (busyChatIds.contains(localChat.id)) continue;
    if (localChat.messages.any((message) => message.hasPendingJob)) continue;
    if (localChat.updatedAt.isAfter(tombstone.deletedAt)) continue;
    data.chats.remove(localChat);
    localChats.remove(tombstone.chatId);
    result =
        result +
        SyncMergeResult(chatsDeleted: 1, deletedChatIds: [tombstone.chatId]);
  }

  return result;
}

class _ChatMerge {
  const _ChatMerge({
    this.metadataChanged = false,
    this.messagesAdded = 0,
    this.messagesMerged = 0,
  });

  final bool metadataChanged;
  final int messagesAdded;
  final int messagesMerged;

  bool get changed =>
      metadataChanged || messagesAdded > 0 || messagesMerged > 0;
}

_ChatMerge _mergeChat(ChatSession local, ChatSession remote) {
  final remoteNewer = remote.updatedAt.isAfter(local.updatedAt);
  if (remoteNewer) {
    local.title = remote.title;
    local.model = remote.model;
    local.temperature = remote.temperature;
    local.topP = remote.topP;
    local.topK = remote.topK;
    local.repeatPenalty = remote.repeatPenalty;
    local.maxTokens = remote.maxTokens;
    local.systemPrompt = remote.systemPrompt;
    local.responseFormat = remote.responseFormat;
    local.launch = remote.launch;
    local.pinned = remote.pinned;
    local.archived = remote.archived;
    if (remote.serverId.isNotEmpty) {
      local.serverId = remote.serverId;
    }
  }

  final localById = {for (final message in local.messages) message.id: message};
  var added = 0;
  var merged = 0;

  for (final remoteMessage in remote.messages) {
    final existing = localById[remoteMessage.id];
    if (existing == null) {
      final copied = _copyMessage(
        remoteMessage,
        attachments: remoteMessage.attachments,
      );
      local.messages.add(copied);
      localById[copied.id] = copied;
      added++;
      continue;
    }

    if (_sameMessage(existing, remoteMessage)) {
      final adopted = _adoptAttachmentData(existing, remoteMessage);
      final changed = _mergeVersions(existing, remoteMessage);
      if (changed || adopted) merged++;
      continue;
    }

    _adoptAttachmentData(existing, remoteMessage);
    final remoteTime = _messageTime(remoteMessage);
    final localTime = _messageTime(existing);
    final remoteWins = remoteTime.isAfter(localTime);

    if (remoteWins) {
      // Prefer the remote attachments only when they actually carry data.
      // A record whose blob download failed has empty data; replacing a local
      // copy with it would lose the image again.
      final remoteHasData = remoteMessage.attachments.any(
        (attachment) => attachment.data.isNotEmpty,
      );
      final winner = _copyMessage(
        remoteMessage,
        attachments: remoteHasData
            ? remoteMessage.attachments
            : existing.attachments.isNotEmpty
            ? existing.attachments
            : remoteMessage.attachments,
      );
      _addLoserVersion(winner, existing);
      _mergeVersions(winner, existing);
      final index = local.messages.indexOf(existing);
      if (index >= 0) {
        local.messages[index] = winner;
      } else {
        local.messages.add(winner);
      }
      localById[winner.id] = winner;
    } else {
      _addLoserVersion(existing, remoteMessage);
      _mergeVersions(existing, remoteMessage);
    }
    merged++;
  }

  if (added > 0 || merged > 0 || remoteNewer) {
    final order = {
      for (var i = 0; i < local.messages.length; i++) local.messages[i].id: i,
    };
    local.messages.sort((a, b) {
      final byTime = a.createdAt.compareTo(b.createdAt);
      if (byTime != 0) return byTime;
      return (order[a.id] ?? 0).compareTo(order[b.id] ?? 0);
    });
    var newest = local.updatedAt;
    if (remote.updatedAt.isAfter(newest)) newest = remote.updatedAt;
    for (final message in local.messages) {
      final time = message.editedAt ?? message.createdAt;
      if (time.isAfter(newest)) newest = time;
    }
    local.updatedAt = newest;
  }

  return _ChatMerge(
    metadataChanged: remoteNewer,
    messagesAdded: added,
    messagesMerged: merged,
  );
}

DateTime _messageTime(ChatMessage message) {
  var time = message.editedAt ?? message.createdAt;
  if (message.versions.isNotEmpty) {
    final last = message.versions.last.createdAt;
    if (last.isAfter(time)) time = last;
  }
  return time;
}

bool _sameMessage(ChatMessage a, ChatMessage b) =>
    a.content == b.content &&
    a.reasoning == b.reasoning &&
    a.model == b.model &&
    a.error == b.error &&
    _attachmentSignature(a.attachments) ==
        _attachmentSignature(b.attachments) &&
    jsonEncode(a.toolCalls.map((call) => call.toJson()).toList()) ==
        jsonEncode(b.toolCalls.map((call) => call.toJson()).toList());

/// Fills empty local attachments from an incoming record that carries data.
///
/// A failed blob download leaves `data` empty but keeps the remote `syncBlob`,
/// so a later pull can deliver the same attachment again. Without this step the
/// message content is equal and the merge would skip the attachment forever.
bool _adoptAttachmentData(ChatMessage local, ChatMessage remote) {
  var changed = false;
  for (var i = 0; i < local.attachments.length; i++) {
    final localAttachment = local.attachments[i];
    if (localAttachment.data.isNotEmpty) continue;
    for (final remoteAttachment in remote.attachments) {
      if (remoteAttachment.id != localAttachment.id ||
          remoteAttachment.data.isEmpty) {
        continue;
      }
      local.attachments[i] = ChatAttachment(
        id: localAttachment.id,
        mimeType: remoteAttachment.mimeType.isNotEmpty
            ? remoteAttachment.mimeType
            : localAttachment.mimeType,
        data: remoteAttachment.data,
        name: remoteAttachment.name.isNotEmpty
            ? remoteAttachment.name
            : localAttachment.name,
      );
      changed = true;
      break;
    }
  }
  return changed;
}

String _attachmentSignature(List<ChatAttachment> attachments) => attachments
    .map(
      (attachment) =>
          '${attachment.id}|${attachment.mimeType}|${attachment.name}|'
          '${attachment.data.length}',
    )
    .join('\u0000');

ChatMessage _copyMessage(
  ChatMessage source, {
  required List<ChatAttachment> attachments,
}) => ChatMessage(
  id: source.id,
  role: source.role,
  content: source.content,
  reasoning: source.reasoning,
  model: source.model,
  attachments: attachments,
  createdAt: source.createdAt,
  error: source.error,
  versions: [...source.versions],
  activeVersion: source.activeVersion,
  promptTokens: source.promptTokens,
  completionTokens: source.completionTokens,
  totalTokens: source.totalTokens,
  generationMs: source.generationMs,
  firstTokenMs: source.firstTokenMs,
  tokensEstimated: source.tokensEstimated,
  generationStartedAt: source.generationStartedAt,
  editedAt: source.editedAt,
  notice: source.notice,
  toolCalls: [...source.toolCalls],
);

void _addLoserVersion(ChatMessage winner, ChatMessage loser) {
  if (_sameMessage(winner, loser)) return;
  final time = loser.editedAt ?? loser.createdAt;
  final duplicate = winner.versions.any(
    (version) =>
        version.content == loser.content &&
        version.reasoning == loser.reasoning &&
        version.model == loser.model &&
        version.createdAt == time,
  );
  if (duplicate) return;
  winner.versions.add(
    ChatMessageVersion(
      id: newId(),
      content: loser.content,
      reasoning: loser.reasoning,
      model: loser.model,
      error: loser.error,
      promptTokens: loser.promptTokens,
      completionTokens: loser.completionTokens,
      totalTokens: loser.totalTokens,
      generationMs: loser.generationMs,
      firstTokenMs: loser.firstTokenMs,
      tokensEstimated: loser.tokensEstimated,
      editedAt: loser.editedAt,
      toolCalls: [...loser.toolCalls],
      createdAt: time,
    ),
  );
  winner.versions.sort((a, b) => a.createdAt.compareTo(b.createdAt));
  if (winner.activeVersion > winner.versions.length) {
    winner.activeVersion = 0;
  }
}

bool _mergeVersions(ChatMessage target, ChatMessage source) {
  var changed = false;
  for (final incoming in source.versions) {
    final duplicate = target.versions.any(
      (version) => version.id == incoming.id,
    );
    if (!duplicate) {
      target.versions.add(incoming);
      changed = true;
    }
  }
  if (changed) {
    target.versions.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    if (target.activeVersion > target.versions.length) {
      target.activeVersion = 0;
    }
  }
  return changed;
}
