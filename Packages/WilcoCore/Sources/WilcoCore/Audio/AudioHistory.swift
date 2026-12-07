import Foundation

/// The most recent stretch of a channel's audio, keyed by session offset, so
/// the audio behind a line can be fetched after the line is recognised.
///
/// Bounded: once full, the oldest audio is overwritten. Appended to by a
/// transcriber's pump, never by the capture callback. Assumes the audio it is
/// given is continuous: each append ends where the samples it holds end.
///
/// A time that isn't a real one (infinite, NaN, a negative length) leaves the
/// clock where it was, so one bad reading can't break every later fetch.
public struct AudioHistory: Sendable {
    public let sampleRate: Double
    /// Samples the history can hold.
    private let capacity: Int
    /// Allocated on the first audio kept, so a history that only ever skips
    /// costs nothing.
    private var buffer: [Float] = []
    /// Where the next sample goes.
    private var writeIndex = 0
    /// Samples held, up to the buffer's size.
    private var count = 0
    /// Session offset of the end of the newest sample.
    private var endOffset: Double = 0

    public init(sampleRate: Double = 16_000, seconds: Double = 30) {
        self.sampleRate = sampleRate
        capacity = max(Int(safely: sampleRate * seconds), 1)
    }

    /// Adds `samples`, the last of which ends `offset` seconds into the session.
    public mutating func append(_ samples: [Float], endingAt offset: Double) {
        guard offset.isFinite else { return }
        endOffset = offset
        guard !samples.isEmpty else { return }
        if buffer.isEmpty { buffer = [Float](repeating: 0, count: capacity) }
        let capacity = capacity
        // Only the newest `capacity` samples can be kept.
        let kept = samples.count > capacity ? samples[(samples.count - capacity)...] : samples[...]
        buffer.withUnsafeMutableBufferPointer { out in
            var index = writeIndex
            for sample in kept {
                out[index] = sample
                index += 1
                if index == capacity { index = 0 }
            }
            writeIndex = index
        }
        count = min(count + kept.count, capacity)
    }

    /// Adds the next `seconds` of audio, moving the timeline on by exactly
    /// that much. Nil `samples` (audio that couldn't be converted) adds
    /// silence of that length, so later audio is still found where it was
    /// heard.
    public mutating func append(_ samples: [Float]?, lasting seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        let end = endOffset + seconds
        if let samples {
            append(samples, endingAt: end)
        } else {
            // Silence: only the newest `capacity` samples are kept, so build no
            // more than that. A huge gap would otherwise trap converting to Int
            // or try to allocate the whole gap.
            let frames = min(max((seconds * sampleRate).rounded(), 0), Double(capacity))
            append([Float](repeating: 0, count: Int(safely: frames)), endingAt: end)
        }
    }

    /// Moves the timeline on by `seconds` without keeping any audio, for a
    /// stretch nobody will ask for. Audio held from before it is let go, as
    /// the history only holds continuous audio.
    public mutating func skip(_ seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        endOffset += seconds
        count = 0
        writeIndex = 0
    }

    /// The audio between two session offsets. Any part older than the history,
    /// or newer than its last sample, is left out.
    public func samples(from start: Double, to end: Double) -> [Float] {
        // Also false for NaN. A history with no usable rate holds no timeline.
        guard count > 0, end > start, sampleRate > 0, sampleRate.isFinite else { return [] }
        let oldest = endOffset - Double(count) / sampleRate
        // Clamped while still a Double: converting an infinite or huge
        // position to Int would crash.
        func index(_ offset: Double) -> Int {
            Int(safely: min(max(((offset - oldest) * sampleRate).rounded(), 0), Double(count)))
        }
        let first = index(start)
        let last = index(end)
        guard first < last else { return [] }
        let capacity = capacity
        // The oldest held sample sits at `writeIndex` once the buffer has wrapped.
        let base = count == capacity ? writeIndex : 0
        var out = [Float]()
        out.reserveCapacity(last - first)
        for i in first..<last {
            out.append(buffer[(base + i) % capacity])
        }
        return out
    }
}
