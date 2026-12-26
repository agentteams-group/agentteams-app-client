import ATCore
import Foundation

enum FilmLayout: String, CaseIterable {
    case list = "分镜审片", timeline = "时间线", focus = "画面批注"
}

struct FilmShot: Identifiable, Hashable {
    let id, title: String
    let start, end: Double

    static func plan(_ script: String) -> [Self] {
        let pattern = #"^\s*#{1,6}\s+([Ss]\d+)[｜|:：\s-]+(.+?)[（(·｜|\s]+(\d+):(\d{2}(?:\.\d+)?)\s*[-–—~至]\s*(\d+):(\d{2}(?:\.\d+)?)"#
        guard let expression = try? NSRegularExpression(pattern:pattern) else { return [] }
        var result: [Self] = []
        for line in script.components(separatedBy:"\n") {
            let text = line as NSString
            guard let match = expression.firstMatch(in:line,range:NSRange(location:0,length:text.length)) else { continue }
            func value(_ index:Int) -> String { text.substring(with:match.range(at:index)) }
            func time(_ i:Int) -> Double { (Double(value(i)) ?? 0)*60 + (Double(value(i+1)) ?? 0) }
            let start = time(3), end = time(5), id = value(1).uppercased()
            guard end.isFinite, end > start, start == (result.last?.end ?? 0), !result.contains(where:{ $0.id == id }) else { return [] }
            result.append(Self(id:id,title:value(2),start:start,end:end))
        }
        return result
    }

    static func segments(_ duration: Double, plan: [Self]) -> [Self] {
        guard duration > 0, duration.isFinite else { return [] }
        if let last = plan.last, abs(last.end - duration) < 0.25 { return plan }
        let count = Int(min(20,ceil(duration/4)))
        return (0..<count).map { i in
            let id = String(format:"%02d",i+1)
            return Self(id:id,title:"片段 "+id,start:duration*Double(i)/Double(count),end:duration*Double(i+1)/Double(count))
        }
    }
}

extension WorkFile {
    var reviewReference: String {
        guard case .task(let item, let entry) = source else { return "" }
        let clean = path.replacingOccurrences(of:#"[\n\r】]"#,with:"_",options:.regularExpression)
        return [clean,item.key,String(entry.text("artifactId").prefix(12)),String(entry.text("version").prefix(12))]
            .filter { !$0.isEmpty }.joined(separator:" · ")
    }
    var clipID: String? {
        let parts = (name as NSString).deletingPathExtension.components(separatedBy:CharacterSet(charactersIn:" _.-"))
        guard let first = parts.first?.uppercased(),first.range(of:#"^S\d+$"#,options:.regularExpression) != nil,
              !parts.dropFirst().contains(where:{ $0.range(of:#"^[Ss]\d+"#,options:.regularExpression) != nil }) else { return nil }
        return first
    }
}

// Wire format shared with Dashboard video-review-model.ts.
struct FilmPoint: Equatable {
    let seconds: Double
    let position: CGPoint?
    static func clock(_ time: Double, precise: Bool = true) -> String {
        let ms = Int(min(60_000_000_000,max(0,time.isFinite ? time*1000 : 0)).rounded())
        return String(format:"%02d:%02d",ms/60000,(ms/1000)%60) + (precise ? String(format:".%03d",ms%1000) : "")
    }
    func token(for file: WorkFile) -> String {
        let xy = position.map { " · 左起\(Int(($0.x*100).rounded()))% 顶起\(Int(($0.y*100).rounded()))%" } ?? ""
        return "【审片 " + Self.clock(seconds) + xy + " · " + file.reviewReference + "】"
    }
    static func parse(_ body:String) -> (String,Self)? {
        let pattern = #"【审片 (\d{2,6}):([0-5]\d\.\d{3})(?: · 左起(\d{1,3})% 顶起(\d{1,3})%)? · ([^】\n]+)】"#
        let text = body as NSString
        guard body.contains("【审片 "),let expression = try? NSRegularExpression(pattern:pattern),
              let match = expression.firstMatch(in:body,range:NSRange(location:0,length:text.length)) else { return nil }
        func value(_ index:Int) -> String { text.substring(with:match.range(at:index)) }
        guard let minutes = Double(value(1)),let seconds = Double(value(2)) else { return nil }
        var point: CGPoint?
        if match.range(at:3).location != NSNotFound {
            guard let x = Double(value(3)),let y = Double(value(4)),x <= 100,y <= 100 else { return nil }
            point = CGPoint(x:x/100,y:y/100)
        }
        return (value(5),Self(seconds:minutes*60+seconds,position:point))
    }
}
struct FilmJump: Identifiable {
    let id = UUID()
    let reference: String
    let point: FilmPoint
}
