import AVFoundation
import MediaToolbox
import PlayerCore

/// Состояние обработчика звука. Меняется только из звукового потока.
final class NightSoundContext {
    var compressor = NightCompressor(sampleRate: 48_000)
    var isFloat = false
    /// true, если формат дорожки оказался неподходящим и звук идёт без обработки.
    var unsupported = false

    func prepare(_ format: AudioStreamBasicDescription) {
        compressor.setSampleRate(format.mSampleRate)
        isFloat = format.mFormatID == kAudioFormatLinearPCM
            && format.mFormatFlags & kAudioFormatFlagIsFloat != 0
            && format.mBitsPerChannel == 32
        unsupported = !isFloat
    }

    func process(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        guard isFloat else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        for frame in 0..<frames {
            var peak: Float = 0
            for buffer in buffers {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let channels = Int(buffer.mNumberChannels)
                for c in 0..<channels { peak = max(peak, abs(data[frame * channels + c])) }
            }
            let gain = compressor.gain(peak: peak)
            for buffer in buffers {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let channels = Int(buffer.mNumberChannels)
                for c in 0..<channels { data[frame * channels + c] *= gain }
            }
        }
    }
}

private func context(of tap: MTAudioProcessingTap) -> NightSoundContext {
    Unmanaged<NightSoundContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
}

private let tapInit: MTAudioProcessingTapInitCallback = { _, clientInfo, storageOut in
    storageOut.pointee = clientInfo
}

private let tapFinalize: MTAudioProcessingTapFinalizeCallback = { tap in
    Unmanaged<NightSoundContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
}

private let tapPrepare: MTAudioProcessingTapPrepareCallback = { tap, _, format in
    context(of: tap).prepare(format.pointee)
}

private let tapUnprepare: MTAudioProcessingTapUnprepareCallback = { _ in }

private let tapProcess: MTAudioProcessingTapProcessCallback = { tap, frames, _, buffers, framesOut, flagsOut in
    guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else { return }
    context(of: tap).process(buffers, frames: framesOut.pointee)
}

/// «Ночной звук» через MTAudioProcessingTap: системный громкостный тракт не трогаем.
enum NightSoundTap {
    static func makeMix(tracks: [AVAssetTrack]) -> (mix: AVAudioMix, contexts: [NightSoundContext])? {
        var parameters: [AVMutableAudioMixInputParameters] = []
        var contexts: [NightSoundContext] = []
        for track in tracks {
            let state = NightSoundContext()
            let retained = Unmanaged.passRetained(state)
            var callbacks = MTAudioProcessingTapCallbacks(
                version: kMTAudioProcessingTapCallbacksVersion_0,
                clientInfo: retained.toOpaque(),
                init: tapInit,
                finalize: tapFinalize,
                prepare: tapPrepare,
                unprepare: tapUnprepare,
                process: tapProcess)
            var tap: MTAudioProcessingTap?
            let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks,
                                                    kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
            guard status == noErr, let tap else {
                retained.release()
                return nil
            }
            let input = AVMutableAudioMixInputParameters(track: track)
            input.audioTapProcessor = tap
            parameters.append(input)
            contexts.append(state)
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = parameters
        return (mix, contexts)
    }
}
