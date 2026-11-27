import Foundation

/// Encodes mono Float32 samples as a 16-bit PCM WAV file, for "Save last recording…".
public enum WAVEncoder {
    public static func encode(_ samples: [Float], sampleRate: Int = Int(AudioAnalysis.sampleRate)) -> Data {
        var pcm = Data(capacity: samples.count * 2)
        for sample in samples {
            let clamped = sample.isFinite ? max(-1, min(1, sample)) : 0
            let value = Int16(clamped * Float(Int16.max)).littleEndian
            withUnsafeBytes(of: value) { pcm.append(contentsOf: $0) }
        }

        var data = Data(capacity: 44 + pcm.count)
        func ascii(_ s: String) { data.append(contentsOf: Array(s.utf8)) }
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }

        ascii("RIFF"); u32(36 + UInt32(pcm.count)); ascii("WAVE")
        ascii("fmt "); u32(16)
        u16(1)                              // PCM
        u16(1)                              // mono
        u32(UInt32(sampleRate))
        u32(UInt32(sampleRate * 2))         // byte rate
        u16(2)                              // block align
        u16(16)                             // bits per sample
        ascii("data"); u32(UInt32(pcm.count))
        data.append(pcm)
        return data
    }
}
