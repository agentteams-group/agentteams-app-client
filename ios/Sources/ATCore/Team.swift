import Foundation

public struct TeamList: Decodable, Sendable {
    public let teams: [Team]?
}

public struct Team: Decodable, Identifiable, Sendable {
    public struct Admin: Decodable, Sendable {
        public let name: String?
        public let matrixUserId: String?
    }
    public let name: String
    public let teamName: String?
    public let admin: Admin?
    public let leaderName: String?
    public let teamRoomID: String?
    public let leaderDMRoomID: String?
    public let workerNames: [String]?
    public let humanMembers: [JSONValue]?

    public func includes(human: String) -> Bool {
        guard !human.isEmpty else { return false }
        return admin?.name == human || humanMembers?.contains {
            $0.string == human || $0.object?["name"]?.string == human
        } == true
    }

    public var id: String { name }
    public var title: String { teamName?.isEmpty == false ? teamName! : name }

    public func isAdmin(name: String, userID: String) -> Bool {
        if let id = admin?.matrixUserId, !id.isEmpty { return id == userID }
        return !name.isEmpty && admin?.name == name
    }

    public func leaderRoom(name: String, userID: String, joined: Set<String>) -> String? {
        guard isAdmin(name: name, userID: userID), let id = leaderDMRoomID, joined.contains(id) else { return nil }
        return id
    }
}
