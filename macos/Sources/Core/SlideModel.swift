import ATCore
import Foundation

struct SlideJump: Identifiable {
    let id = UUID()
    let page: Int
    let reference: String

    var request: String { "【审稿 第\(page)页 · \(reference)】 请安排返工：" }

    static func parse(_ text:String) -> Self? {
        guard text.contains("【审稿 第"),
              let match = text.firstMatch(of:#/【审稿 第([1-9]\d{0,3})页 · ([^】\n]+)】/#),
              let page = Int(match.1) else { return nil }
        return Self(page:page,reference:String(match.2))
    }

    func resolve(_ files:[WorkFile]) -> WorkFile? {
        let matches = files.filter { $0.reviewReference == reference }
        return matches.count == 1 ? matches.first : nil
    }
}

extension WorkFile {
    var reviewLabel: String {
        guard case .task(_,let entry) = source else { return name }
        let draft = entry.text("kind") == "intermediate" ? "草稿 · " : ""
        let version = entry.text("version")
        return draft + path + (version.isEmpty ? "" : " · " + version.prefix(7))
    }

    static func liveDeck(_ files:[WorkFile],matching selected:WorkFile?) -> WorkFile? {
        let drafts = files.filter {
            guard case .task(let task,let entry) = $0.source else { return false }
            return !$0.sensitive && task.stage == "进行中" && entry.text("kind") == "intermediate" && $0.path.hasPrefix("preview/")
        }
        if let selected,case .task(let task,_) = selected.source,
           let same = drafts.first(where:{ file in
               guard case .task(let node,_) = file.source else { return false }
               return node.id == task.id && file.path == selected.path
           }) { return same }
        return drafts.count == 1 ? drafts.first : nil
    }

    func reviewPage(_ data:Data) -> Int? {
        guard data.count <= 4096,case .task(_,let entry) = source,
              let json = try? JSONDecoder().decode(Object.self,from:data),
              json.text("name") == path,!entry.text("version").isEmpty,
              json.text("version") == entry.text("version") else { return nil }
        let location = json["location"] == nil ? json : json["location"]?.object
        guard let location, location["seconds"] == nil,location["endSeconds"] == nil,
              case .number(let number) = location["page"],let page = Int(exactly:number),page > 0 else { return nil }
        return page
    }
}
