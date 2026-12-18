import Accelerate
import AVFoundation
import Foundation

/// Streaming port of Strix's `AudioDSP.enhanceDialogue` for live call audio.
/// 1) 1st-order 70 Hz high-pass (removes hum/rumble), state carried across buffers.
/// 2) Soft AGC toward -18 dBFS RMS (max 4x gain), time-smoothed with a per-buffer linear ramp.
/// 3) tanh soft limiter so boosted peaks never clip.
/// Phone/ARS audio captured from the system is often quiet and band-limited; this lifts it
/// into the level range the speech models expect without touching silence.
/// Not thread-safe: call from the single capture thread only.
final class StreamingDialogueEnhancer {
    private var sampleRate: Double = 0
    private var alpha: Float = 0
    private var prevInput: Float = 0
    private var prevOutput: Float = 0
    private var gain: Float = 1

    private let targetRMS: Float = 0.125      // ≈ -18 dBFS
    private let noiseFloorRMS: Float = 0.004  // below this, treat as silence and do not boost
    private let maxGain: Float = 4.0
    private let minGain: Float = 0.5
    private let gainTimeConstant: Double = 0.30 // seconds

    func reset() {
        sampleRate = 0
        prevInput = 0
        prevOutput = 0
        gain = 1
    }

    /// Returns a new mono Float32 buffer with the enhancement applied, or nil if the format is unsupported.
    func process(_ input: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let frames = Int(input.frameLength)
        guard frames > 0,
              input.format.commonFormat == .pcmFormatFloat32,
              !input.format.isInterleaved,
              let channels = input.floatChannelData else {
            return nil
        }

        let sr = input.format.sampleRate
        if sr != sampleRate {
            reset()
            sampleRate = sr
            let rc = 1.0 / (2.0 * Float.pi * 70.0)
            let dt = Float(1.0 / sr)
            alpha = rc / (rc + dt)
        }

        guard let monoFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sr,
            channels: 1,
            interleaved: false
        ),
        let out = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: input.frameLength),
        let dst = out.floatChannelData?[0] else {
            return nil
        }
        out.frameLength = input.frameLength

        // Mono mixdown (no-op copy for mono input).
        let channelCount = max(1, Int(input.format.channelCount))
        if channelCount == 1 {
            memcpy(dst, channels[0], frames * MemoryLayout<Float>.size)
        } else {
            vDSP_vclr(dst, 1, vDSP_Length(frames))
            for ch in 0..<channelCount {
                vDSP_vadd(dst, 1, channels[ch], 1, dst, 1, vDSP_Length(frames))
            }
            var scale = 1.0 / Float(channelCount)
            vDSP_vsmul(dst, 1, &scale, dst, 1, vDSP_Length(frames))
        }

        // 1) High-pass with carried state.
        var pIn = prevInput
        var pOut = prevOutput
        for i in 0..<frames {
            let x = dst[i]
            let y = alpha * (pOut + x - pIn)
            pIn = x
            pOut = y
            dst[i] = y
        }
        prevInput = pIn
        prevOutput = pOut

        // 2) Soft AGC.
        var rms: Float = 0
        vDSP_rmsqv(dst, 1, &rms, vDSP_Length(frames))
        let desired: Float = rms > noiseFloorRMS ? min(maxGain, max(minGain, targetRMS / rms)) : 1.0
        let duration = Double(frames) / sr
        let k = Float(1.0 - exp(-duration / gainTimeConstant))
        let startGain = gain
        let endGain = startGain + (desired - startGain) * k
        gain = endGain

        var rampStart = startGain
        var rampStep = frames > 1 ? (endGain - startGain) / Float(frames - 1) : 0
        let ramp = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        defer { ramp.deallocate() }
        vDSP_vramp(&rampStart, &rampStep, ramp, 1, vDSP_Length(frames))
        vDSP_vmul(dst, 1, ramp, 1, dst, 1, vDSP_Length(frames))

        // 3) Soft limiter.
        var count = Int32(frames)
        vvtanhf(dst, dst, &count)

        return out
    }
}
