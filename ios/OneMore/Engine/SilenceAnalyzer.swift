import AVFoundation
import PlayerCore

/// «Без тишины»: читает звуковую дорожку и находит тихие места.
enum SilenceAnalyzer {
    static func analyze(_ media: EngineMedia) async throws -> [TimeSpan] {
        switch media {
        case .asset(let asset): return try await analyze(asset)
        case .file(let url): return try await MPVAnalysis.analyze(url).spans
        }
    }

    enum Failure: Error { case noAudio, unreadable }

    static func analyze(_ asset: AVAsset) async throws -> [TimeSpan] {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let track = tracks.first else { throw Failure.noAudio }
        let reader = try AVAssetReader(asset: asset)
        let sampleRate = 16_000.0
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Failure.unreadable }
        reader.add(output)
        guard reader.startReading() else { throw Failure.unreadable }

        var detector = SilenceDetector()
        let window = Int(sampleRate * SilenceDetector.windowSeconds)
        var sum = 0.0
        var count = 0
        var samples: [Int16] = []

        while let buffer = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            if length < 2 { continue }
            samples = [Int16](repeating: 0, count: length / 2)
            let status = samples.withUnsafeMutableBytes { raw -> OSStatus in
                guard let base = raw.baseAddress else { return -1 }
                return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: raw.count, destination: base)
            }
            guard status == kCMBlockBufferNoErr else { throw Failure.unreadable }
            for sample in samples {
                let v = Double(sample) / 32_768
                sum += v * v
                count += 1
                if count == window {
                    detector.append(rms: Float((sum / Double(count)).squareRoot()))
                    sum = 0
                    count = 0
                }
            }
        }
        guard reader.status == .completed else { throw Failure.unreadable }
        return detector.finish()
    }
}
