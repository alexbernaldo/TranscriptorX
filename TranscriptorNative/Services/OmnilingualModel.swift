import Accelerate
import CoreML

/// The characters that Omnilingual can write: a SentencePiece vocabulary with one character per token.
struct OmnilingualVocabulary {
    /// The token that writes nothing.
    static let blank = 0

    /// Nil for the tokens that write nothing.
    let characters: [String?]

    init(sentencePiece data: Data) throws {
        var characters: [String?] = []
        var reader = ProtobufReader(data)
        while let field = try reader.next() {
            guard field.number == 1, let piece = field.bytes else { continue }
            var text: String?
            var kind: UInt64 = 1
            var inner = ProtobufReader(piece)
            while let part = try inner.next() {
                if part.number == 1 { text = part.bytes.map { String(decoding: $0, as: UTF8.self) } }
                if part.number == 3 { kind = part.value }
            }
            characters.append(kind == 1 ? text : nil)
        }
        guard characters.count > 1 else { throw CocoaError(.fileReadCorruptFile) }
        self.characters = characters
    }

    /// Zero for the tokens that can be written with this script and minus infinity for the others, or nil without a script.
    func penalties(script: WritingScript?) -> [Float]? {
        guard let script else { return nil }
        return characters.enumerated().map { index, character in
            guard index != Self.blank else { return 0 }
            guard let character else { return -.infinity }
            return script.writes(character) ? 0 : -.infinity
        }
    }
}

/// The few parts of the protobuf format that a SentencePiece file uses.
private struct ProtobufReader {
    private let data: Data
    private var position: Data.Index

    init(_ data: Data) {
        self.data = data
        position = data.startIndex
    }

    mutating func next() throws -> (number: UInt64, value: UInt64, bytes: Data?)? {
        guard position < data.endIndex else { return nil }
        let key = try variableInteger()
        switch key & 7 {
        case 0: return (key >> 3, try variableInteger(), nil)
        case 1: return (key >> 3, 0, try take(8))
        case 2: return (key >> 3, 0, try take(Int(clamping: try variableInteger())))
        case 5: return (key >> 3, 0, try take(4))
        default: throw CocoaError(.fileReadCorruptFile)
        }
    }

    private mutating func variableInteger() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while position < data.endIndex, shift < 64 {
            let byte = data[position]
            position += 1
            result |= UInt64(byte & 127) << shift
            if byte < 128 { return result }
            shift += 7
        }
        throw CocoaError(.fileReadCorruptFile)
    }

    private mutating func take(_ count: Int) throws -> Data {
        guard count <= data.endIndex - position else { throw CocoaError(.fileReadCorruptFile) }
        defer { position += count }
        return data[position..<(position + count)]
    }
}

/// One loaded Omnilingual model. It hears ten seconds at a time and writes the most likely character of each moment.
final class OmnilingualModel {
    /// A character and the moment when it is heard.
    struct Heard: Equatable {
        let character: String
        let start: TimeInterval
        let end: TimeInterval
        let probability: Float
    }

    static let windowSeconds = 10
    private static let frameSeconds = 0.02
    private static let windowSamples = windowSeconds * 16_000

    let vocabulary: OmnilingualVocabulary
    private let model: MLModel

    init(model url: URL, vocabulary: OmnilingualVocabulary, computeUnits: MLComputeUnits) throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = computeUnits
        model = try MLModel(contentsOf: url, configuration: configuration)
        self.vocabulary = vocabulary
    }

    /// Up to ten seconds of 16 kHz mono audio.
    func hear(_ samples: ArraySlice<Float>, penalties: [Float]?) throws -> [Heard] {
        guard samples.count >= 400 else { return [] }
        let input = try Self.normalized(samples)
        let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["audio": input]))
        guard let logits = output.featureValue(for: "logits")?.multiArrayValue else { throw CocoaError(.coderValueNotFound) }
        return Self.decode(logits, frames: samples.count / 320 + 2, penalties: penalties, characters: vocabulary.characters)
    }

    /// Zero mean and unit variance, as in training; the rest of the window is silence.
    private static func normalized(_ samples: ArraySlice<Float>) throws -> MLMultiArray {
        let array = try MLMultiArray(shape: [1, NSNumber(value: windowSamples)], dataType: .float32)
        array.withUnsafeMutableBufferPointer(ofType: Float.self) { target, _ in
            guard let out = target.baseAddress else { return }
            vDSP_vclr(out, 1, vDSP_Length(target.count))
            samples.withUnsafeBufferPointer { source in
                guard let base = source.baseAddress else { return }
                let count = vDSP_Length(min(source.count, windowSamples))
                var mean: Float = 0
                var square: Float = 0
                vDSP_meanv(base, 1, &mean, count)
                vDSP_measqv(base, 1, &square, count)
                var offset = -mean
                var scale = 1 / (max(0, square - mean * mean) + 1e-5).squareRoot()
                vDSP_vsadd(base, 1, &offset, out, 1, count)
                vDSP_vsmul(out, 1, &scale, out, 1, count)
            }
        }
        return array
    }

    /// The best token of each frame; the repeated ones are the same character held.
    static func decode(_ logits: MLMultiArray, frames: Int, penalties: [Float]?, characters: [String?]) -> [Heard] {
        let shape = logits.shape.map(\.intValue)
        let total = shape[shape.count - 2]
        let size = shape[shape.count - 1]
        let stride = logits.strides[shape.count - 2].intValue
        var row = [Float](repeating: 0, count: size)
        var heard: [Heard] = []
        var previous = OmnilingualVocabulary.blank
        for frame in 0..<min(frames, total) {
            copy(logits, from: frame * stride, to: &row)
            if let penalties { vDSP_vadd(row, 1, penalties, 1, &row, 1, vDSP_Length(size)) }
            var best: Float = 0
            var index: vDSP_Length = 0
            vDSP_maxvi(row, 1, &best, &index, vDSP_Length(size))
            let token = Int(index)
            let time = Double(frame) * frameSeconds
            if token != OmnilingualVocabulary.blank, let character = characters[token] {
                if token == previous, let last = heard.last {
                    heard[heard.count - 1] = Heard(
                        character: last.character, start: last.start, end: time + frameSeconds, probability: last.probability)
                } else {
                    heard.append(Heard(
                        character: character, start: time, end: time + frameSeconds, probability: probability(of: best, in: row)))
                }
            }
            previous = token
        }
        return heard
    }

    private static func copy(_ logits: MLMultiArray, from offset: Int, to row: inout [Float]) {
        let count = row.count
        if logits.dataType == .float16 {
            row.withUnsafeMutableBytes { target in
                var source = vImage_Buffer(
                    data: logits.dataPointer.advanced(by: offset * 2), height: 1, width: vImagePixelCount(count), rowBytes: count * 2)
                var destination = vImage_Buffer(
                    data: target.baseAddress, height: 1, width: vImagePixelCount(count), rowBytes: count * 4)
                vImageConvert_Planar16FtoPlanarF(&source, &destination, 0)
            }
        } else {
            let source = logits.dataPointer.assumingMemoryBound(to: Float.self).advanced(by: offset)
            row.withUnsafeMutableBufferPointer { $0.baseAddress?.update(from: source, count: count) }
        }
    }

    private static func probability(of best: Float, in row: [Float]) -> Float {
        var shift = -best
        var values = row
        vDSP_vsadd(values, 1, &shift, &values, 1, vDSP_Length(values.count))
        vForce.exp(values, result: &values)
        return 1 / max(1, vDSP.sum(values))
    }
}
