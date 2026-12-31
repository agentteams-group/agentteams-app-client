import Foundation

/// Playback time is the only clock, including after a seek or an interruption.
struct LyricTimeline: Equatable, Sendable {
    struct Line: Equatable, Sendable {
        let time: Double
        let text: String
    }
    let lines: [Line]
    let estimated: Bool

    init(_ raw: String, duration: Double) {
        var plain = [String]()
        var timed = [Line]()
        var offset = 0.0
        for row in raw.prefix(128 * 1024).split(whereSeparator: \.isNewline).prefix(4096) {
            var text = row.trimmingCharacters(in: .whitespacesAndNewlines)
            var times = [Double]()
            while text.hasPrefix("["), let end = text.prefix(40).firstIndex(of: "]") {
                let tag = text[text.index(after:text.startIndex)..<end]
                let fields = tag.split(separator:":",maxSplits:1)
                if fields.count == 2, let m = Int(fields[0]), m >= 0, m < 10000,
                   let s = Double(fields[1]), (0..<60).contains(s) {
                    times.append(60 * Double(m) + s)
                } else if fields.count == 2, fields[0].lowercased() == "offset",
                          let ms = Int(fields[1]) {
                    offset = Double(ms) / 1000
                } else if tag.first?.isLetter != true {
                    break
                }
                text = String(text[text.index(after:end)...]).trimmingCharacters(in:.whitespaces)
                if times.count >= 32 { break }
            }
            guard !text.isEmpty else { continue }
            if times.isEmpty { plain.append(text) }
            for time in times { timed.append(Line(time:time,text:text)) }
        }
        if timed.isEmpty {
            estimated = !plain.isEmpty
            lines = plain.enumerated().map { Line(time:duration * Double($0.offset) / Double(plain.count),text:$0.element) }
        } else {
            estimated = false
            lines = timed.sorted { $0.time < $1.time }.map { Line(time:max(0,$0.time - offset),text:$0.text) }
        }
    }

    func current(at time: Double) -> Int? {
        var start = 0, end = lines.count
        while start < end {
            let mid = (start + end) / 2
            if lines[mid].time <= time { start = mid + 1 } else { end = mid }
        }
        return start == 0 ? nil : start - 1
    }
}
