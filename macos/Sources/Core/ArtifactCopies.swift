import ATCore
import CryptoKit
import Foundation

extension APIClient {
    // Read each candidate once for the open task. Never treat the task's source as a saved copy.
    func matchCopies(_ login:LoginSession,owner:String,teams:[Object],targets:[WorkFile]) async -> [String:[WorkFile]] {
        guard !targets.isEmpty else { return [:] }
        var byDigest = [SHA256.Digest:[WorkFile]]()
        var sizes = Set<Int>()
        for file in targets {
            guard !Task.isCancelled else { return [:] }
            guard !file.sensitive, !file.tooLargeToPreview,
                  let bytes = try? await file.read(login,limit:WorkFile.previewLimit) else { continue }
            sizes.insert(bytes.count)
            byDigest[SHA256.hash(data:bytes),default:[]].append(file)
        }
        guard !sizes.isEmpty else { return [:] }
        var found = [String:[WorkFile]]()
        func inspect(_ candidates:[WorkFile]) async {
            for file in candidates where !file.directory && !file.sensitive && sizes.contains(file.size) {
                guard !Task.isCancelled else { return }
                guard let bytes = try? await file.read(login,limit:WorkFile.previewLimit) else { continue }
                for target in byDigest[SHA256.hash(data:bytes)] ?? [] {
                    if case .team(let id) = file.source, let task = target.task, id == task.team,
                       [target.path,"tasks/\(task.key)/\(target.path)","tasks/\(task.key)/workspace/\(target.path)"].contains(file.path) { continue }
                    found[target.id,default:[]].append(file)
                }
            }
        }
        if let personal = try? await personalFiles(login.account,owner:owner) { await inspect(personal) }
        for team in teams {
            var pending = [""]
            var seen = Set<String>()
            while let prefix = pending.popLast() {
                guard !Task.isCancelled else { return [:] }
                guard seen.insert(prefix).inserted,
                      let children = try? await CoreTransport.folder(login,team:team.text("name"),prefix:prefix,title:team.text("teamName")) else { continue }
                await inspect(children)
                for child in children where child.directory {
                    let parts = child.path.split(separator:"/")
                    if parts.count == 3 && parts.first == "tasks" && parts.last == "artifacts" { continue }
                    pending.append(child.path)
                }
            }
        }
        return found
    }
}
