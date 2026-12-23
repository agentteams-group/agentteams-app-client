import Foundation

public enum AssistantMotion: Equatable, Sendable {
    case still, working, idle

    // Only availability is global. Runs and pending decisions belong to the visible room.
    public static func resolve(online: Bool, status: String?, active: Bool, waiting: Bool) -> Self {
        if !online || waiting || status == "disabled" { return .still }
        return active ? .working : .idle
    }

    // Dashboard poses-v2: row-major 4 × 5 atlas with 96 px cells.
    public func step(_ tick: Int) -> (frame:Int, milliseconds:Int) {
        switch self {
        case .still: return (0,0)
        case .working: return ([6,7,8,7,6,7,8,11,6,7,8,9,10,11][tick % 14],135)
        case .idle:
            // Three 15s sequences before the first yawn.
            let frames = [0,12,13,14,15,14,13,12,0,1,2,1,0,16,17,18,19,18,17,16,0,1,2,1,0,1,2,1]
            let times = [1500,55,45,55,940,80,60,85,700,60,85,65,2670,60,45,60,1260,75,60,85,2300,60,85,65,4235,60,85,65]
            let steps = frames.count * 3
            let i = tick % (steps + 9)
            if i < steps { return (frames[i % frames.count],times[i % frames.count]) }
            return ([1,2,3,4,5,4,3,2,1][i-steps],[90,110,160,180,770,180,160,110,90][i-steps])
        }
    }
}

extension APIClient {
    public func assistantPoses(_ session: AccountSession, name: String, cookie: String? = nil) async throws -> Data {
        guard TeamFile.valid(name) else { throw APIError.invalidAddress }
        let path = session.unifiedGateway ? ["api","v1","avatars","agent",name] : ["dashboard","api","agentteams","avatars","agent",name,""]
        let url = session.controller.url(path, query:["motion":"poses-v2"])
        var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData)
        request.httpShouldHandleCookies = false
        if !session.unifiedGateway, let cookie = cookie ?? session.dashboard?.cookie {
            request.setValue(cookie,forHTTPHeaderField:"Cookie")
        } else if session.controller == session.matrix {
            request.setValue("Bearer " + session.accessToken,forHTTPHeaderField:"Authorization")
        } else { throw APIError.invalidResponse }
        let (data,response) = try await transport.data(for:request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.value(forHTTPHeaderField:"x-agentteams-avatar-motion") == "poses-v2",
              data.count <= 512*1024 else { throw APIError.invalidResponse }
        return data
    }
}
