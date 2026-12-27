import AVFoundation
import Foundation

struct SpectralWaveformSample: Sendable {
    let amplitude: Float
    let low: Float
    let mid: Float
    let high: Float
}

/// Computes a fast 3-band RGB spectral waveform matching the Mac app's Rekordbox-inspired palette.
actor WaveformSampler {
    static let shared = WaveformSampler()

    private var cache: [String: [SpectralWaveformSample]] = [:]

    func samples(for url: URL, count: Int = 220) async -> [SpectralWaveformSample] {
        let key = "\(url.path)|\(count)"
        if let cached = cache[key] {
            return cached
        }

        let computed = await Task.detached(priority: .utility) {
            Self.computeSpectralSamples(for: url, count: count)
        }.value

        if !computed.isEmpty {
            if cache.count > 40 {
                cache.removeAll()
            }
            cache[key] = computed
        }
        return computed
    }

    private static func computeSpectralSamples(for url: URL, count: Int) -> [SpectralWaveformSample] {
        guard let file = try? AVAudioFile(forReading: url) else { return [] }
        let format = file.processingFormat
        let total = max(1, Int(file.length))
        let framesPerBin = max(1, total / count)

        var fullPeaks = [Float](repeating: 0, count: count)
        var lowPeaks = [Float](repeating: 0, count: count)
        var midPeaks = [Float](repeating: 0, count: count)
        var highPeaks = [Float](repeating: 0, count: count)

        let chunk: AVAudioFrameCount = 16_384
        var frameIndex = 0
        var lowState: Float = 0
        var highSmoothingState: Float = 0
        let sampleRate = Float(max(1, format.sampleRate))
        let lowCoefficient = min(1, 2 * Float.pi * 220 / sampleRate)
        let highCoefficient = min(1, 2 * Float.pi * 3_200 / sampleRate)
        let channelCount = Int(format.channelCount)

        while file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { break }
            do { try file.read(into: buffer, frameCount: chunk) } catch { break }
            guard let channels = buffer.floatChannelData else { break }
            let length = Int(buffer.frameLength)

            for i in 0..<length {
                let bin = min(count - 1, frameIndex / framesPerBin)
                var mono: Float = 0
                for c in 0..<channelCount {
                    mono += channels[c][i]
                }
                mono /= Float(max(1, channelCount))

                lowState += lowCoefficient * (mono - lowState)
                highSmoothingState += highCoefficient * (mono - highSmoothingState)
                let low = abs(lowState)
                let high = abs(mono - highSmoothingState)
                let mid = abs(highSmoothingState - lowState)

                let amp = abs(mono)
                if amp > fullPeaks[bin] { fullPeaks[bin] = amp }
                if low > lowPeaks[bin] { lowPeaks[bin] = low }
                if mid > midPeaks[bin] { midPeaks[bin] = mid }
                if high > highPeaks[bin] { highPeaks[bin] = high }
                frameIndex += 1
            }
        }

        let maximum = fullPeaks.max() ?? 0
        guard maximum > 0.001 else {
            return [SpectralWaveformSample](
                repeating: SpectralWaveformSample(amplitude: 0, low: 0, mid: 0, high: 0),
                count: count
            )
        }

        return fullPeaks.indices.map { i in
            let amp = fullPeaks[i]
            if amp < 0.001 {
                return SpectralWaveformSample(amplitude: 0, low: 0, mid: 0, high: 0)
            }
            return SpectralWaveformSample(
                amplitude: min(1.0, amp / maximum),
                low: min(1.0, lowPeaks[i] / maximum),
                mid: min(1.0, midPeaks[i] / maximum),
                high: min(1.0, highPeaks[i] / maximum)
            )
        }
    }
}
