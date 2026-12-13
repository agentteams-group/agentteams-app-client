import Foundation
import Testing
import ATCore
@testable import ATUI

// Separate local session. Never post a receipt or change a user's read position.
@Test(.enabled(if: ProcessInfo.processInfo.environment["AT_IOS_READ_POSITION"] == "1"))
@MainActor func localReadPosition() async throws {
    let env = ProcessInfo.processInfo.environment
    let server = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let session = try await api.login(matrix:server,controller:server,username:#require(env["AT_IOS_USER"]),
                                      password:#require(env["AT_IOS_PASSWORD"]))
    do {
        let store = AppStore(session:session,api:api)
        store.profile = try await api.me(session)
        store.managers = try await api.managers(session).managers ?? []
        store.teams = try await api.teams(session).teams ?? []
        store.workers = try await api.workers(session).workers ?? []
        store.matrix.apply(try await api.sync(session,since:nil))
        store.tasks = TaskRecord.merge(try await api.tasks(session).tasks ?? [],workflow:[])
        let bytes = try await api.bytes(session,path:["client","v3","sync"],query:[
            "timeout":"0","filter":#"{"room":{"timeline":{"limit":1},"state":{"lazy_load_members":true}},"presence":{"types":[]}}"#
        ],matrix:true)
        var small = MatrixState()
        small.apply(try JSONDecoder().decode(SyncResponse.self,from:bytes))
        let agents = Set(store.allAssistants.compactMap(\.matrixUserID))
        var compared = 0, paged = 0, dividers = 0, unmarked = 0
        for room in store.rooms where !room.encrypted && !store.tasks.contains(where:{ $0.roomID == room.id }) {
            guard let short = small.rooms[room.id], short.fullyRead == room.fullyRead else { continue }
            let destination = RoomDestination(id:room.id,name:room.name,target:nil)
            store.matrix.rooms[room.id] = short
            let position = try await store.readPosition(for:destination)
            let loaded = try #require(store.matrix.rooms[room.id])
            #expect(loaded.fullyRead == room.fullyRead)
            #expect(loaded.unread == short.unread)
            if loaded.previousBatch != short.previousBatch { paged += 1 }
            if let first = room.firstUnreadRow(agents:agents) {
                #expect(position == .divider(first))
                dividers += 1
            } else if room.fullyRead == nil, room.unread > 0, !room.conversation(agents:agents).isEmpty {
                guard case let .unmarked(event) = position else { Issue.record("Count without a marker"); continue }
                #expect(loaded.conversation(agents:agents).first?.id == event)
                unmarked += 1
            } else if room.fullyRead != nil && room.fullyRead == room.latestEventID {
                #expect(position == .latest)
            } else { continue }
            compared += 1
        }
        print("Read positions checked \(compared), paged \(paged), dividers \(dividers), counts without marker \(unmarked)")
        try #require(compared > 0 && paged > 0)
    } catch {
        try? await api.logout(session)
        throw error
    }
    try await api.logout(session)
}
