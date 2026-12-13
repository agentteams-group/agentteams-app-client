import Foundation
import Testing
@testable import ATCore
@testable import ATUI

struct RoomSearchTests {
    private func message(_ id: String, _ body: String, time: Double, edit: String? = nil, sender: String = "@bot:s") -> MatrixEvent {
        var content: [String:JSONValue] = ["body":.string(body)]
        if let edit { content.merge(ChatMessage.editContent(event:edit,text:body)) { _,new in new } }
        return MatrixEvent(event_id:id,sender:sender,type:"m.room.message",origin_server_ts:time,state_key:nil,
                           redacts:nil,content:content,room_id:"!r:s")
    }

    @Test func resultsPreferLatestVersionAndNeverReplaceTheLiveTimeline() throws {
        var chat = ChatRoom(id:"!r:s")
        let root = message("$root","1853",time:1)
        let old = message("$edit","1853 older",time:2,edit:"$root")
        let hit = message("$hit","1853 current",time:3,edit:"$root")
        let current = message("$loaded","1853 local",time:4)
        let other = message("$other","wrong",time:1)
        let spoof = message("$spoof","1853 spoof",time:4,edit:"$other",sender:"@bot:elsewhere")
        chat.ingest([current])
        let remote = [hit,root,old,hit,other,spoof]
        let result = chat.searchMatches("1853",remote:remote)
        #expect(result.map(\.id) == ["$loaded","$root"])
        #expect(result.last?.body == "1853 current")
        #expect(chat.events.count == 1)
        chat.ingest([root,message("$new","edited away",time:5,edit:"$root")])
        #expect(chat.searchMatches("1853",remote:remote).map(\.id) == ["$loaded"])
        chat.ingest([MatrixEvent(event_id:"$remove",sender:"@bot:s",type:"m.room.redaction",origin_server_ts:6,
                                 state_key:nil,redacts:"$loaded",content:[:])])
        #expect(chat.searchMatches("1853",remote:remote + [current]).isEmpty)
    }

    @Test func ignoresMissingRootsAndWrongRoomAndRejectsBlankSearch() {
        let chat = ChatRoom(id:"!r:s")
        var other = message("$wrong","1853",time:4)
        other.room_id = "!elsewhere:s"
        let orphan = message("$edit","1853",time:5,edit:"$root")
        #expect(chat.searchMatches("1853",remote:[other,orphan]).isEmpty)
        #expect(chat.searchMatches("  ",remote:[message("$valid","1853",time:1)]).isEmpty)
    }

    @Test func snippetCentersMatchAndPreservesComposedCharacters() {
        let long = String(repeating:"👨‍👩‍👧‍👦",count:80)
        let snippet = RoomSearchSnippet(body:long + "中文AbC\n结果" + long,term:"abc")
        #expect(snippet.before.hasPrefix("…") && snippet.before.hasSuffix("中文"))
        #expect(snippet.match == "AbC")
        #expect(snippet.after.hasPrefix(" 结果") && snippet.after.hasSuffix("…"))
    }
}

@Test(.enabled(if:ProcessInfo.processInfo.environment["AT_IOS_ROOM_SEARCH"] == "1"))
@MainActor func localRoomSearch() async throws {
    let env = ProcessInfo.processInfo.environment
    let address = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let s = try await api.login(matrix:address,controller:address,username:#require(env["AT_IOS_USER"]),
                                password:#require(env["AT_IOS_PASSWORD"]))
    do {
        let teams = try await api.teams(s).teams ?? []
        let profile = try await api.me(s)
        var state = MatrixState()
        state.apply(try await api.sync(s,since:nil),userID:s.userID)
        let team = try #require(teams.first { $0.title == "agentteams-team" })
        let id = try #require(team.leaderRoom(name:profile.name,userID:s.userID,joined:Set(state.rooms.keys)))
        var room = try #require(state.rooms[id])
        let first = try await api.searchMessages(s,room:id,term:"1853",limit:2)
        print("Room search first page \(first.events.count), cursor \(first.next != nil)")
        let cursor = try #require(first.next)
        let second = try await api.searchMessages(s,room:id,term:"1853",next:cursor,limit:2)
        let events = first.events + second.events
        try #require(first.events.count == 2 && !second.events.isEmpty)
        #expect(events.allSatisfy { $0.room_id == id && $0.content["body"]?.string?.contains("1853") == true })
        #expect(Set(events.compactMap(\.event_id)).count == events.count)
        let all = try await api.searchMessages(s,room:id,term:"1853")
        let store = AppStore(session:s,api:api)
        store.teams = teams
        store.profile = profile
        store.matrix = state
        let page = try await store.searchMessages(id,term:"1853",next:nil,previous:[])
        let next = try #require(page.next)
        let more = try await store.searchMessages(id,term:"1853",next:next,previous:page.events)
        let firstMatches = room.searchMatches("1853",remote:page.events)
        let from = try #require(room.previousBatch)
        let supplements = try await store.searchSupplements(id,from:from)
        let combined = more.events + supplements.events
        let matches = room.searchMatches("1853",remote:combined)
        print("Supplement page \(supplements.events.count), next \(supplements.next != nil)")
        print("Search UI initial \(room.searchMatches("1853",remote:[]).count), first \(firstMatches.count), next \(matches.count), more \(more.next != nil)")
        #expect(matches.count == Set(matches.map(\.id)).count)
        #expect(store.matrix.rooms[id]?.events.count == room.events.count)
        #expect(store.matrix.rooms[id]?.previousBatch == room.previousBatch)
        let hitIDs = Set(all.events.compactMap(\.event_id))
        let outside = hitIDs.subtracting(room.events.keys)
        var pages = 0
        for _ in 0..<50 {
            guard let cursor = room.previousBatch, !outside.isSubset(of:room.events.keys) else { break }
            pages += 1
            room.prepend(try await api.messages(s,room:id,from:cursor),from:cursor)
        }
        print("Room search raw \(hitIDs.count), outside initial sync \(outside.count), verified \(outside.intersection(room.events.keys).count)")
        print("History pages \(pages), ended \(room.previousBatch == nil), matching body \(all.events.filter { $0.content["body"]?.string?.contains("1853") == true }.count), edits \(all.events.filter { $0.replacementID != nil }.count), current \(room.timeline.filter { $0.body.contains("1853") }.count)")
        let collapsed = all.events.filter { room.events[$0.event_id ?? ""] == nil }
        try #require(!outside.isEmpty)
        for hit in all.events {
            let root = try #require(hit.replacementID ?? hit.event_id)
            try #require(room.events[root]?.sender == hit.sender)
            if let event = hit.event_id, room.events[event] == nil {
                try #require(hit.replacementID != nil)
                #expect(room.messages.contains { $0.id == root && $0.latestID != root })
            }
        }
        let current = Dictionary(uniqueKeysWithValues:room.timeline.map { ($0.id,$0) })
        let consistent = matches.filter { current[$0.id]?.body == $0.body && current[$0.id]?.sender == $0.sender }
        print("Search UI matches confirmed against loaded timeline \(consistent.count)/\(matches.count)")
        #expect(consistent.count == matches.count)
        let extra = room.searchMatches("1853",remote:[]).filter { message in !matches.contains { $0.id == message.id } }
        for message in extra {
            print("Other match from history: \(room.events[message.id]?.type ?? ""), edited \(message.latestID != message.id), indexed root \(more.events.contains { $0.event_id == message.id }), indexed version \(more.events.contains { $0.event_id == message.latestID })")
        }
        #expect(extra.isEmpty)
        #expect(matches.contains { room.events[$0.id]?.type == "com.agentteams.group_control" })
        // Compare the search labels with the actual Matrix arguments and results from paged history.
        for term in ["get_file_contents","search_pull_requests","issue_read"] {
            let indexed = try await store.searchMessages(id,term:term,next:nil,previous:[])
            let hits = state.rooms[id]?.searchMatches(term,remote:indexed.events) ?? []
            var verified = 0, previews = 0
            for hit in hits {
                guard let block = current[hit.id]?.blocks.first(where:{ $0["tool_name"]?.string?.hasSuffix("." + term) == true }),
                      block["status"] == .string("succeeded"), let args = block["arguments"]?.object else { continue }
                let step = try #require(hit.matchingStep(term))
                let hint = try #require(step.toolSearchHint)
                let result = block["result"]
                if result?.isToolPreview == true { previews += 1 }
                switch term {
                case "get_file_contents":
                    #expect(hint == args["path"]?.string)
                case "search_pull_requests":
                    let query = try #require(args["query"]?.string)
                    if result?.isToolPreview == true { #expect(hint == query) }
                    else if case .array(let parts) = result?.object?["content"], let text = parts.first?.object?["text"]?.string {
                        let object = try JSONSerialization.jsonObject(with:Data(text.utf8)) as? [String:Any]
                        if let total = object?["total_count"] as? Int, object?["incomplete_results"] as? Bool == false {
                            #expect(hint == "\(total) 条结果 · " + query)
                        }
                    }
                default:
                    let number = try #require(args["issue_number"])
                    #expect(hint.hasPrefix("#" + number.display))
                }
                #expect(step.data["result"] == result)
                verified += 1
            }
            #expect(verified > 0)
            print("External tool \(term) verified \(verified)/\(hits.count), previews \(previews)")
        }

        // Match the indexed call against the edited event and its owner in the full conversation.
        let term = "execute_command"
        let commands = try await store.searchMessages(id,term:term,next:nil,previous:[])
        let results = state.rooms[id]?.searchMatches(term,remote:commands.events) ?? []
        let agents = Set(results.map(\.sender))
        let rows = room.conversation(agents:agents)
        var checked = 0, failed = 0
        for hit in results {
            guard let raw = current[hit.id]?.blocks.first(where:{ $0["tool_name"] == .string(term) }),
                  let call = raw["tool_call_id"]?.string,
                  case .number(let code) = raw["result"]?.object?["exit_code"], let exit = Int(exactly:code) else { continue }
            let key = try #require(hit.matchingStep(term)?.id)
            #expect(key == "call:" + call)
            let row = try #require(rows.first { $0.eventIDs.contains(hit.id) })
            let step = try #require(row.process?.steps.first { $0.id == key })
            #expect(step.exitLabel == "退出码 \(exit)")
            #expect(step.failed == (raw["status"] == .string("failed")))
            if step.failed { failed += 1 }
            checked += 1
        }
        print("Command search: \(commands.events.count) events, \(results.count) hits, \(checked) matched steps, \(failed) failed calls")
        #expect(checked > 0 && failed > 0)

        // Seek the oldest indexed row and compare with independently paged, live history.
        let oldest = try #require(matches.last { outside.contains($0.id) })
        let initial = try #require(state.rooms[id])
        let cache = TimelineCache()
        let before = cache.rows(in:initial,agents:agents,thread:nil)
        try await store.olderMessages(id,until:oldest.id)
        let located = try #require(store.matrix.rooms[id])
        let expected = located.conversation(agents:agents)
        let after = cache.rows(in:located,agents:agents,thread:nil)
        let repeated = cache.rows(in:located,agents:agents,thread:nil)
        #expect(after.count > before.count)
        #expect(after.map(\.eventIDs) == expected.map(\.eventIDs))
        #expect(repeated.map(\.message.latestID) == expected.map(\.message.latestID))
        #expect(repeated.map(\.message.body) == expected.map(\.message.body))
        print("Timeline before seek \(before.count), after \(after.count), repeated \(repeated.count)")
        let row = try #require(located.timeline.first { $0.id == oldest.id })
        #expect(row.body == current[oldest.id]?.body && row.sender == current[oldest.id]?.sender)
        #expect(located.previousBatch != initial.previousBatch)
        #expect(located.fullyRead == initial.fullyRead && located.unread == initial.unread)
        print("History seek loaded \(located.events.count - initial.events.count) more events, retained read markers")
        print("Verified \(all.events.count) search hits by original and sender, including \(collapsed.count) folded revisions")
    } catch {
        try? await api.logout(s)
        throw error
    }
    try await api.logout(s)
}
