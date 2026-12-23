import Foundation

extension ChatMessage {
    // Count the rendered answer, never the first event of its process card.
    public static let historyPageTarget = 5
    public var readableHistoryItem: Bool {
        if attachment != nil || content["org.agentteams.approval"]?.object != nil { return true }
        if !blocks.isEmpty {
            return segments.contains { segment in
                guard segment.process == nil else { return false }
                switch segment.block["type"]?.string {
                case "text": return !(segment.block["text"]?.string ?? body).trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
                case "confirmation", "review.report", "card", "image", "file": return true
                default: return false
                }
            }
        }
        return execution == nil && content["org.agentteams.progress_only"] != .bool(true)
            && !body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
    }
}

package struct CachedHistory: Codable, Sendable {
    package let roomID, latest: String
    package let events: [String:MatrixEvent]
    package let cursors: [String:String]
    package let previous: String?
    package let exhausted: Bool
    package var requiresDirectory: Bool?
}

extension ChatRoom {
    package static let cacheLimit = 2000

    package func cachedHistory() -> CachedHistory? {
        guard !encrypted else { return nil }
        let window = messages.suffix(Self.cacheLimit)
        guard let latest = window.max(by: { ($0.updatedAt,$0.latestID) < ($1.updatedAt,$1.latestID) })?.latestID else { return nil }
        let ids = Set(window.map(\.id))
        let cursors = historyCursors.filter { ids.contains($0.key) }
        let cut = messages.count > window.count
        let previous = cut ? window.lazy.compactMap { cursors[$0.id] }.first : previousBatch
        guard !cut || previous != nil else { return nil }
        // Preserve the original envelope (relations and tool timing) and the
        // effective revision, including the complete run payload. Stop receipts
        // can refer to a superseded edit by ID.
        var revisions = Set(window.map(\.latestID))
        for message in window {
            if let execution = message.content["com.agentteams.execution"]?.object,
               let target = (execution["message_id"] ?? execution["message_run_id"])?.string,
               let root = events[target]?.replacementID, ids.contains(root) { revisions.insert(target) }
        }
        let kept = events.filter { id,event in
            ids.contains(id) || revisions.contains(id) || event.type == "m.room.redaction"
        }
        return CachedHistory(roomID:id,latest:latest,events:kept,cursors:cursors,previous:previous,
                             exhausted:!cut && historyExhausted)
    }

    package mutating func restoreHistory(_ history: CachedHistory, timeline: [MatrixEvent]? = nil) {
        // Never bridge a sync gap or overwrite a live edit or redaction.
        guard !encrypted, history.roomID == id else { return }
        guard events[history.latest] != nil,
              timeline?.contains(where: { $0.event_id == history.latest }) != false else {
            pendingHistory = previousBatch != nil && messages.count < Self.cacheLimit ? history : nil
            return
        }
        pendingHistory = nil
        events.merge(history.events) { live,_ in live }
        historyCursors.merge(history.cursors) { live,_ in live }
        previousBatch = history.previous
        historyExhausted = history.exhausted
        ingest([])
    }

    package mutating func trimHistory() {
        guard messages.count > Self.cacheLimit, let history = cachedHistory() else { return }
        events = history.events
        historyCursors = history.cursors
        previousBatch = history.previous
        historyExhausted = false
        ingest([])
    }
}
