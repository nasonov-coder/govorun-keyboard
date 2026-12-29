import Foundation

/// Helpers for the 16 kHz mono Int16 little-endian PCM that the recorders produce.
enum PCM {
    static let sampleRate = 16_000

    static func duration(ofInt16 data: Data) -> TimeInterval {
        Double(data.count / 2) / Double(sampleRate)
    }

    /// Float samples in -1...1 for the on-device models.
    static func floats(fromInt16 data: Data) -> [Float] {
        let count = data.count / 2
        var samples = [Float](repeating: 0, count: count)
        data.withUnsafeBytes { raw in
            for index in 0..<count {
                let value = raw.loadUnaligned(fromByteOffset: index * 2, as: Int16.self)
                samples[index] = Float(Int16(littleEndian: value)) / 32768
            }
        }
        return samples
    }

    /// Even byte offset of the quietest 100 ms between two offsets: a safe place to cut speech.
    static func quietestOffset(in data: Data, from: Int, to: Int) -> Int {
        let step = sampleRate / 10 * 2
        var best = (offset: from, energy: Float.infinity)
        for offset in stride(from: from, to: to, by: step) {
            let window = floats(fromInt16: Data(data.dropFirst(offset).prefix(step)))
            let energy = window.reduce(0) { $0 + $1 * $1 }
            if energy < best.energy { best = (offset + step / 2, energy) }
        }
        return best.offset & ~1
    }

    /// A complete WAV file for upload.
    static func wav(fromInt16 data: Data) -> Data {
        let byteCount = UInt32(data.count)
        let rate = UInt32(sampleRate)
        var wav = Data(capacity: data.count + 44)

        func append32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) } }
        func append16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) } }

        wav.append(contentsOf: Array("RIFF".utf8))
        append32(36 + byteCount)
        wav.append(contentsOf: Array("WAVE".utf8))
        wav.append(contentsOf: Array("fmt ".utf8))
        append32(16)  // PCM format chunk size
        append16(1)  // PCM
        append16(1)  // mono
        append32(rate)
        append32(rate * 2)  // bytes per second
        append16(2)  // bytes per frame
        append16(16)  // bits per sample
        wav.append(contentsOf: Array("data".utf8))
        append32(byteCount)
        wav.append(data)
        return wav
    }
}
