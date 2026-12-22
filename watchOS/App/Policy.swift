import Foundation

extension Approval {
    var watchAllowed: Bool {
        guard !expired, parameters.count <= 240 else { return false }
        if taskID != nil { return severity == nil || severity?.lowercased() == "low" }
        guard (riskDetails ?? "").isEmpty, !parameters.isEmpty else { return false }
        guard severity?.lowercased() == "low" else { return false }
        return ["read", "read_file", "list_files"].contains(tool.lowercased())
    }
}
