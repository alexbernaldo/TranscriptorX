import Accelerate

/// Splits long audio into blocks so that progress, cancellation and live text are possible.
enum SpeechBlockPlanner {
    /// The cut goes at the quietest moment of this stretch before the limit.
    static let searchSeconds = 30
    private static let windowSeconds = 0.3
    /// Audio kept around the speech, so that no first or last syllable is cut.
    private static let speechPadding: TimeInterval = 0.3
    /// Longer pauses are left out.
    static let maximumPause: TimeInterval = 3

    /// Contiguous ranges of at most `maxSeconds` that cover all the samples.
    static func blocks(_ samples: [Float], sampleRate: Int, maxSeconds: Int) -> [Range<Int>] {
        let limit = maxSeconds * sampleRate
        let search = min(searchSeconds, maxSeconds / 2) * sampleRate
        var blocks: [Range<Int>] = []
        var start = 0
        while samples.count - start > limit {
            let end = quietestPoint(samples, in: (start + limit - search)..<(start + limit), sampleRate: sampleRate)
            blocks.append(start..<end)
            start = end
        }
        if start < samples.count { blocks.append(start..<samples.count) }
        return blocks
    }

    /// Blocks with speech only. Two stretches share a block when the pause between them is short.
    static func blocks(_ samples: [Float], speech: [TimeSpan], sampleRate: Int, maxSeconds: Int) -> [Range<Int>] {
        let rate = Double(sampleRate)
        var joined: [Range<Int>] = []
        for span in speech {
            let start = max(0, Int((span.start - speechPadding) * rate))
            let end = min(samples.count, Int((span.end + speechPadding) * rate))
            guard start < end else { continue }
            if let last = joined.last, start - last.upperBound <= Int(maximumPause * rate),
               start < last.upperBound || end - last.lowerBound <= maxSeconds * sampleRate {
                joined[joined.count - 1] = last.lowerBound..<max(last.upperBound, end)
            } else {
                joined.append(start..<end)
            }
        }
        return joined.flatMap { stretch in
            blocks(Array(samples[stretch]), sampleRate: sampleRate, maxSeconds: maxSeconds)
                .map { ($0.lowerBound + stretch.lowerBound)..<($0.upperBound + stretch.lowerBound) }
        }
    }

    /// Middle of the window with the least energy.
    private static func quietestPoint(_ samples: [Float], in range: Range<Int>, sampleRate: Int) -> Int {
        let window = Int(windowSeconds * Double(sampleRate))
        var best = (position: range.upperBound, energy: Float.infinity)
        samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            for position in stride(from: range.lowerBound, through: range.upperBound - window, by: window / 3) {
                var energy: Float = 0
                vDSP_measqv(base + position, 1, &energy, vDSP_Length(window))
                if energy < best.energy { best = (position + window / 2, energy) }
            }
        }
        return best.position
    }
}
