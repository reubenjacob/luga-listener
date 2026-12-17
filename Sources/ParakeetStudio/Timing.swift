import Foundation
import FluidAudio

extension Caption {
    static func segments(_ result: ASRResult, words: [WordTiming]) -> [Caption] {
        guard !words.isEmpty else {
            return result.text.isEmpty ? [] : [
                Caption(index: 1, start: 0, end: max(result.duration, 0.1), text: result.text)
            ]
        }
        var cues: [Caption] = []
        var group: [WordTiming] = []
        func flush(before next: Double) {
            guard let first = group.first, let last = group.last else { return }
            let end = min(next, max(last.endTime, last.startTime + 0.15))
            cues.append(Caption(index: cues.count + 1, start: first.startTime,
                                end: max(first.startTime + 0.001, end),
                                text: group.map(\.word).joined(separator: " "), words: group))
            group = []
        }
        for word in words {
            if let first = group.first, let last = group.last,
               word.startTime > last.startTime,
               group.count >= 10 || word.startTime - first.startTime >= 4 ||
               word.startTime - last.endTime > 0.65 || ".!?".contains(last.word.suffix(1)) {
                flush(before: word.startTime)
            }
            group.append(word)
        }
        flush(before: result.duration)
        return cues
    }
}

struct Latency {
    private var delays: [Double] = []
    private var latestEnd = 0.0
    var latest: Double? { delays.last }
    var average: Double? { delays.isEmpty ? nil : delays.reduce(0, +) / Double(delays.count) }
    var inference: Double?

    // A preview includes earlier words again. Ignore revisions behind the previous audio frontier.
    mutating func update(words: [WordTiming], elapsed: Double, inference: Double) {
        self.inference = inference
        for word in words where word.endTime > latestEnd && word.endTime <= elapsed {
            delays.append(elapsed - word.endTime)
            latestEnd = word.endTime
        }
        delays = Array(delays.suffix(20))
    }
}
