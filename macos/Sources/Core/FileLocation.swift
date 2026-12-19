import Foundation
import ATCore

extension WorkFile {
    var task: WorkItemRecord? {
        if case .task(let task,_) = source { return task }
        return nil
    }
    var category: String {
        switch type {
        case "png","jpg","jpeg","gif","webp","heic","tiff","svg","bmp": return "图片"
        case "md","markdown","txt","doc","docx","pdf","html","htm","ppt","pptx","rtf": return "文档"
        case "csv","tsv","json","jsonl","xlsx","xls","xml","yaml","yml","parquet": return "数据"
        case "js","ts","tsx","jsx","go","py","rs","swift","kt","kts","java","sh","c","h","cpp","css","sql","rb": return "代码"
        default: return "其他"
        }
    }
    var icon: String {
        if directory { return "folder" }
        switch category {
        case "图片": return "photo"
        case "数据": return "tablecells"
        case "代码": return "chevron.left.forwardslash.chevron.right"
        default: return type == "pdf" ? "doc.richtext" : "doc.text"
        }
    }
}

struct FileRowItem: Identifiable {
    let file: WorkFile
    let depth: Int
    var id: String { file.id }
}

struct OutputBucket: Identifiable {
    let id: String
    let title: String
    let team: String
    let count: Int
    let date: String
}

struct FileLocation {
    var team = ""
    var directories: [String:String] = [:]
    var expanded: Set<String> = []
    var search = ""
    var previewQuery: String?
    var layout = "列表"
    var category = ""
    var byName = true
    var project = ""
    var task = ""
    var selected: String?
    var refresh = UUID()
    var prefix: String { directories[team] ?? "" }
    var searching: Bool { !search.isEmpty || !category.isEmpty }

    mutating func switchTeam(_ value: String) {
        previewQuery = nil
        team = value
        expanded = []
        search = ""; category = ""
        project = ""; task = ""; selected = nil
    }
    mutating func enter(_ path: String) {
        directories[team] = path
        expanded = []
        search = ""; category = ""; selected = nil
    }
    mutating func toggle(_ path: String) {
        if expanded.contains(path) { expanded = expanded.filter { !$0.hasPrefix(path) } }
        else { expanded.insert(path) }
    }

    private func matches(_ item: WorkFile) -> Bool {
        (category.isEmpty || item.category == category) &&
            (search.isEmpty || item.path.localizedCaseInsensitiveContains(search))
    }
    private func ordered(_ a: WorkFile,_ b: WorkFile) -> Bool {
        if a.directory != b.directory { return a.directory }
        if !byName && a.date != b.date { return a.date > b.date }
        if a.name == b.name { return a.id < b.id }
        return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }

    func rows(_ files: [WorkFile]) -> [FileRowItem] {
        var children: [String:[WorkFile]] = [:]
        var seen = Set<String>()
        for file in files where file.path.hasPrefix(prefix) && file.path != prefix {
            switch file.source {
            case .personal where team.isEmpty: break
            case .team(let scope) where team == scope: break
            default: continue
            }
            if searching {
                if !file.directory && matches(file) && seen.insert(file.path).inserted {
                    children[prefix,default:[]].append(file)
                }
                continue
            }
            var folder = prefix
            let pieces = file.path.dropFirst(prefix.count).split(separator:"/")
            for (i,part) in pieces.enumerated() {
                let directory = i < pieces.count - 1 || file.directory
                let key = folder + part + (directory ? "/" : "")
                if seen.insert(key).inserted {
                    let entry = directory ? WorkFile(source:file.source,path:key,size:0,directory:true) : file
                    children[folder,default:[]].append(entry)
                }
                if !directory || layout != "树形" || !expanded.contains(key) { break }
                folder = key
            }
        }
        var visible: [FileRowItem] = []
        func append(_ folder:String,depth:Int) {
            for file in (children[folder] ?? []).sorted(by:ordered) {
                visible.append(FileRowItem(file:file,depth:depth))
                if file.directory && expanded.contains(file.path) { append(file.path,depth:depth+1) }
            }
        }
        append(prefix,depth:0)
        return visible
    }

    func results(_ files: [WorkFile]) -> [WorkFile] {
        files.filter { file in
            guard let owner = file.task else { return false }
            return (team.isEmpty || team == owner.team) && (project.isEmpty || project == owner.group)
                && (task.isEmpty || task == owner.id) && matches(file)
        }.sorted(by:ordered)
    }

    func buckets(_ files: [WorkFile]) -> [OutputBucket] {
        let groups = Dictionary(grouping:results(files)) { file in
            project.isEmpty ? file.task?.group ?? "" : file.task?.id ?? ""
        }
        return groups.compactMap { id,entries -> OutputBucket? in
            guard let first = entries.first?.task else { return nil }
            return OutputBucket(id:id,title:project.isEmpty ? first.projectName : first.title,team:first.team,
                                count:entries.count,date:entries.map(\.date).max() ?? "")
        }.sorted { a,b in
            if !byName && a.date != b.date { return a.date > b.date }
            if a.title == b.title { return a.id < b.id }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }
}
