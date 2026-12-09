/// Remembers the reading position of each chat for the current session.
///
/// The position is a pixel offset in the non-reversed message list. Appending
/// new messages at the bottom does not move content above, so the offset stays
/// valid while a reply is streaming in.
class ChatScrollPosition {
  const ChatScrollPosition({required this.atBottom, required this.offset});

  final bool atBottom;
  final double offset;
}

class ChatScrollMemory {
  ChatScrollMemory({this.maxEntries = 200});

  /// Positions are small, but chats come and go; cap the map so deleted chats
  /// cannot leave unbounded state behind.
  final int maxEntries;
  final Map<String, ChatScrollPosition> _positions = {};

  ChatScrollPosition? read(String chatId) => _positions[chatId];

  void save(String chatId, {required bool atBottom, required double offset}) {
    // Re-insert so the oldest entry is the one evicted first.
    _positions.remove(chatId);
    _positions[chatId] = ChatScrollPosition(
      atBottom: atBottom,
      offset: offset < 0 ? 0 : offset,
    );
    while (_positions.length > maxEntries) {
      _positions.remove(_positions.keys.first);
    }
  }

  void clear(String chatId) {
    _positions.remove(chatId);
  }
}
