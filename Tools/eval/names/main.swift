import Foundation

try MainActor.assumeIsolated {
    let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
    guard let meetings = try JSONSerialization.jsonObject(with: data) as? [String: [[Any]]] else { exit(1) }
    var named = 0, people = 0
    for (meeting, rows) in meetings.sorted(by: { $0.key < $1.key }) {
        let segments = rows.compactMap { row -> TranscriptionSegment? in
            guard let start = row[0] as? Double, let end = row[1] as? Double, let text = row[2] as? String, let speaker = row[3] as? Int else { return nil }
            return TranscriptionSegment(startTime: start, endTime: end, text: text, speaker: speaker)
        }
        let names = SpokenNames(language: "en") { CorrectionFinder.isWord($0, language: "en") }.names(in: segments)
        named += names.count
        people += Set(segments.compactMap(\.speaker)).count
        for (speaker, name) in names.sorted(by: { $0.key < $1.key }) { print(meeting, speaker, name.name, "|", name.quote) }
    }
    print("\(named) names for \(people) people in \(meetings.count) meetings")
}
