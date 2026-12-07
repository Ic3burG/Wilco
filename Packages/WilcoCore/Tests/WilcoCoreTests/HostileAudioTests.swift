import Foundation
import Synchronization
import Testing
@testable import WilcoCore

/// Audio hardware is an input like any other. A device that stops reports a
/// 0 Hz sample rate, a glitching driver can hand over NaN or infinite
/// samples, and frame counters can jump. Every audio helper is fed the
/// values no test would think to try, together, and must neither trap nor
/// allocate without bound.
@Suite("Hostile audio values")
struct HostileAudioTests {
    static let times: [Double] = [.nan, .infinity, -.infinity, -1, 0, 1e-300, 1e300, 86_400 * 365, Double(Int.max)]
    static let samples: [[Float]] = [[], [.nan], [.infinity, -.infinity], [Float.greatestFiniteMagnitude, -1e38, 0], [Float](repeating: 0.5, count: 48)]

    // MARK: Audio history

    @Test(arguments: times)
    func audioHistorySurvivesAnyTime(_ time: Double) {
        var history = AudioHistory(sampleRate: 16_000, seconds: 1)
        history.append([0.1, 0.2, 0.3], endingAt: 1)
        history.append(nil, lasting: time)
        history.append([0.4], lasting: time)
        history.append([0.5], endingAt: time)
        history.skip(time)
        for other in Self.times {
            #expect(history.samples(from: time, to: other).count <= 16_000)
            #expect(history.samples(from: other, to: time).count <= 16_000)
        }
    }

    /// A long gap is silence the history can hold at most `seconds` of, so
    /// it must not build the whole gap first.
    @Test func aLongSilentGapKeepsOnlyWhatFits() {
        var history = AudioHistory(sampleRate: 16_000, seconds: 1)
        history.append(nil, lasting: 86_400 * 365)
        let held = history.samples(from: 0, to: .greatestFiniteMagnitude)
        #expect(held.count <= 16_000)
        #expect(held.allSatisfy { $0 == 0 })
    }

    @Test func historyWithNoUsableRateStillWorks() {
        for rate in [0, -1, 1e-9] as [Double] {
            var history = AudioHistory(sampleRate: rate, seconds: 30)
            history.append([0.1, 0.2], endingAt: 1)
            history.append(nil, lasting: 5)
            _ = history.samples(from: 0, to: 10)
        }
    }

    // MARK: Ring buffer

    @Test func emptyRingReadsAndWritesDoNothing() {
        let ring = AudioRingBuffer(capacity: 8)
        #expect(ring.write([]) == 0)
        #expect(ring.read(maxCount: 10).isEmpty)
        #expect(ring.read(maxCount: 0).isEmpty)
        #expect(ring.read(maxCount: -5).isEmpty)
        #expect(ring.write([1, 2, 3]) == 3)
        #expect(ring.read(maxCount: -1).isEmpty)
        #expect(ring.read(maxCount: 10) == [1, 2, 3])
    }

    /// Many channels polling empty rings at once. Run under Thread Sanitizer
    /// (`swift test --sanitize=thread`) this caught empty reads writing to the
    /// runtime's shared empty-array storage from several threads.
    @Test func manyReadersOfEmptyRingsDoNotRace() async {
        let rings = (0..<8).map { _ in AudioRingBuffer(capacity: 64) }
        await withTaskGroup(of: Int.self) { group in
            for ring in rings {
                group.addTask {
                    var total = 0
                    for _ in 0..<2_000 { total += ring.read(maxCount: 32).count }
                    return total
                }
            }
            for await total in group { #expect(total == 0) }
        }
    }

    /// Negative counts from a caller's arithmetic must not form a backwards range.
    @Test func ringPointerCallsSurviveNegativeCounts() {
        let ring = AudioRingBuffer(capacity: 4)
        var sample: Float = 1
        #expect(ring.write(&sample, count: -3) == 0)
        #expect(ring.read(into: &sample, maxCount: -3) == 0)
        #expect(ring.availableToRead == 0)
    }

    /// An empty read still tells the ring a reader is attached, so frames
    /// dropped after it are counted.
    @Test func anEmptyReadStillMarksTheReaderPresent() {
        let ring = AudioRingBuffer(capacity: 2)
        #expect(ring.read(maxCount: 4).isEmpty)
        _ = ring.write([1, 2, 3])
        #expect(ring.droppedFrames == 1)
    }

    @Test(arguments: samples)
    func ringCarriesHostileSamples(_ block: [Float]) {
        let ring = AudioRingBuffer(capacity: 1_024)
        let accepted = ring.write(block)
        #expect(accepted == min(block.count, 1_024))
        #expect(ring.read(maxCount: .max).count == accepted)
    }

    // MARK: Levels and meters

    @Test(arguments: samples)
    func levelsOfHostileSamplesStayInRange(_ block: [Float]) {
        let peak = block.withUnsafeBufferPointer { buffer in
            buffer.baseAddress.map { LevelMath.peak($0, count: buffer.count, stride: 1) } ?? 0
        }
        let position = LevelMath.meterPosition(peak)
        #expect(!(position < 0) && !(position > 1), "meter position \(position) for peak \(peak)")
        for amplitude in [Float.nan, .infinity, -.infinity, -1, 0, 1, 1e30] {
            let position = LevelMath.meterPosition(amplitude)
            #expect(!(position < 0) && !(position > 1), "meter position \(position) for \(amplitude)")
        }
    }

    @Test func peakSlotsIgnoreNaN() {
        let slots = PeakSlots(count: 2)
        slots.record(.nan, at: 0)
        slots.record(0.5, at: 0)
        slots.record(.nan, at: 0)
        #expect(slots.take(0) == 0.5)
        #expect(slots.take(1) == 0)
    }

    @Test(arguments: [0, -48_000, .nan, .infinity, 1e-300, 1e300] as [Double])
    func channelMeterSurvivesAnySampleRate(_ rate: Double) {
        let start = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let reports = Mutex<[MeterReport]>([])
        let tap = DiagnosticsTap(sessionStart: start) { report in reports.withLock { $0.append(report) } }
        var meter = ChannelMeter(channelID: UUID(), tap: tap, countsUtterances: true)
        for (index, block) in Self.samples.enumerated() {
            meter.add(block, sampleRate: rate, droppedFrames: index == 2 ? .max : -index, at: start.addingTimeInterval(Double(index) * 30))
            meter.recognized(modelSeconds: .nan, audioSeconds: .infinity, cut: true)
        }
        // The clock steps back and forward by a year.
        meter.add([0.1], sampleRate: 48_000, droppedFrames: 0, at: start.addingTimeInterval(-86_400 * 365))
        meter.add([0.1], sampleRate: 48_000, droppedFrames: .min, at: start.addingTimeInterval(86_400 * 365))
        meter.finish(at: .distantFuture)
        #expect(!reports.withLock { $0 }.isEmpty)
    }

    // MARK: Utterance segmenter

    /// A burst of garbage from a driver (samples so large their squares
    /// overflow) must not leave the channel deaf for the rest of the show.
    @Test(arguments: [Float(1e20), .infinity, .nan])
    func segmenterHearsSpeechAfterAGarbageBurst(_ garbage: Float) {
        let rate = 16_000
        var segmenter = UtteranceSegmenter(sampleRate: Double(rate))
        func sine(_ seconds: Double, amplitude: Float) -> [Float] {
            (0..<Int(seconds * Double(rate))).map { amplitude * sin(Float($0) * 2 * .pi * 220 / Float(rate)) }
        }
        _ = segmenter.append([Float](repeating: garbage, count: rate * 3))
        _ = segmenter.append(sine(3, amplitude: 0.0005))
        var heard = segmenter.append(sine(1.5, amplitude: 0.3))
        heard += segmenter.append(sine(2, amplitude: 0.0005))
        if let last = segmenter.flush() { heard.append(last) }
        #expect(!heard.isEmpty, "speech after a burst of \(garbage) was never heard")
    }

    // MARK: Capture routing and recovery

    @Test func routingSurvivesAbsurdChannels() {
        let taps = [Int.min, -1, 0, 1, 31, 32, Int.max].map { CaptureTap(id: UUID(), deviceChannel: $0) }
        for counts in [[], [0], [-4], [2, 8], [Int.max], [Int.max, Int.max]] {
            let plan = CaptureRouting.plan(taps: taps, bufferChannelCounts: counts)
            #expect(plan.routes.count + plan.unroutable.count == taps.count)
            for route in plan.routes {
                #expect(counts.indices.contains(route.bufferIndex))
                #expect(route.channelInBuffer >= 0 && route.channelInBuffer < counts[route.bufferIndex])
            }
        }
    }

    @Test func recoveryDelayStaysBounded() {
        let policy = RecoveryPolicy()
        for attempt in [Int.min, -1, 0, 1, 2, 64, 2_000, Int.max] {
            let delay = policy.delay(forAttempt: attempt)
            #expect(delay >= policy.initialDelay && delay <= policy.maximumDelay, "attempt \(attempt) waits \(delay)")
        }
        #expect(!policy.isStalled(secondsSinceLastCallback: .nan))
    }
}
