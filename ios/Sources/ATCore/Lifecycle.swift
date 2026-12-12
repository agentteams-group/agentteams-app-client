import Foundation

public enum RoomAction: String, Identifiable, Sendable {
    case archive, unarchive, delete
    public var id: String { rawValue }
}

extension BoardTask {
    var cancellable: Bool {
        switch stage {
        case .pending, .review: return true
        case .active: return status != "revision"
        default: return false
        }
    }

    public func unsettledExecutions(in index: [TaskRecord]) -> [TaskRecord] {
        index.filter {
            $0.team_id == teamID && $0.main_task_id == taskID && $0.task_kind == "execution" &&
            !["completed","revision","blocked","cancelled"].contains($0.status ?? "")
        }
    }

    public func mayCancel(profile: Profile, userID: String, teams: [Team], main: Bool) -> Bool {
        guard cancellable, main || !projectID.isEmpty else { return false }
        if profile.permissionLevel == 1 { return true }
        guard profile.permissionLevel == 2, let teamID, !teamID.isEmpty else { return false }
        let accessible = profile.accessibleTeams ?? []
        if accessible.contains(teamID) { return true }
        return teams.contains { team in
            (team.name == teamID || team.title == teamID) &&
                (accessible.contains(team.name) || team.isAdmin(name:profile.name,userID:userID))
        }
    }
}

public struct RoomArchiveStatus: Decodable, Sendable {
    public let is_task_room, archived, can_archive, can_delete: Bool
    public func permits(_ action: RoomAction) -> Bool {
        guard is_task_room else { return false }
        switch action {
        case .archive: return can_archive && !archived
        case .unarchive: return can_archive && archived
        case .delete: return can_delete && archived
        }
    }
}

public struct ArchivedRoomList: Decodable, Sendable {
    public struct Room: Decodable, Sendable, Identifiable {
        public let room_id: String
        public let name: String?
        public let room_meta: [String: JSONValue]?
        public var id: String { room_id }
    }
    public let rooms: [Room]
}

extension APIClient {
    public func archiveStatus(_ s: AccountSession, room: String) async throws -> RoomArchiveStatus {
        try await request(RoomArchiveStatus.self, server: s.controller, path: ["api","v1","task-rooms",room,"archive"],
                          token: s.accessToken)
    }

    public func archived(_ s: AccountSession) async throws -> [ArchivedRoomList.Room] {
        try await request(ArchivedRoomList.self, server: s.controller, path: ["api","v1","task-rooms","archived"],
                          token: s.accessToken).rooms
    }

    public func changeArchive(_ s: AccountSession, room: String, action: RoomAction) async throws {
        let status = try await archiveStatus(s, room: room)
        guard status.permits(action) else { throw APIError.http(403, "权限或归档状态已改变，请刷新。") }
        _ = try await request(JSONValue.self, server: s.controller, path: ["api","v1","task-rooms",room,action.rawValue],
                              token: s.accessToken, method: "POST", body: [:])
    }

    public func cancel(_ s: AccountSession, task: BoardTask, main: Bool, reason: String) async throws -> [String: JSONValue] {
        let value = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, task.cancellable, main || !task.projectID.isEmpty else { throw APIError.invalidResponse }
        let prefix = main ? ["api","v1"] : ["api","v1","projects",task.projectID]
        let team = task.teamID ?? ""
        return try await request([String: JSONValue].self, server: s.controller,
                                 path: prefix + ["tasks",task.taskID,"cancel"], token: s.accessToken, method: "POST",
                                 query: team.isEmpty ? [:] : ["team":team], body: ["reason":.string(value)])
    }

    public func archivedHistory(_ s: AccountSession, room: String) async throws -> MessagePage {
        try await request(MessagePage.self, server: s.matrix, path: ["_matrix","client","v3","rooms",room,"messages"],
                          token: s.accessToken, query: ["dir":"b","limit":"50"])
    }
}
