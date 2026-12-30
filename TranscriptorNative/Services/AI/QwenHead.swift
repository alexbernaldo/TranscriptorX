import Foundation

/// Makes `mtp.safetensors`, the part of Qwen that guesses the next words. Nobody publishes it alone: it is inside the 19 GB of the
/// original model, and only its pieces are downloaded. The result is always the same file, and it is checked.
enum QwenHead {
    struct Tensor {
        let name: String
        let shape: [Int]
        /// Kapitsa keeps the values of the normalisations with one added, as MLX does.
        var addsOne = false
        var bytes: Int { shape.reduce(2, *) }
    }

    /// A run of tensors that are together in a file of the original.
    struct Piece {
        let file: String
        let start: Int64
        let tensors: [String]
    }

    private static let layer = "mtp.layers.0."

    /// In the order in which they are written.
    static let tensors: [Tensor] = [
        .init(name: "mtp.fc.weight", shape: [4_096, 8_192]),
        .init(name: layer + "input_layernorm.weight", shape: [4_096], addsOne: true),
        .init(name: layer + "mlp.down_proj.weight", shape: [4_096, 12_288]),
        .init(name: layer + "mlp.gate_proj.weight", shape: [12_288, 4_096]),
        .init(name: layer + "mlp.up_proj.weight", shape: [12_288, 4_096]),
        .init(name: layer + "post_attention_layernorm.weight", shape: [4_096], addsOne: true),
        .init(name: layer + "self_attn.k_norm.weight", shape: [256], addsOne: true),
        .init(name: layer + "self_attn.k_proj.weight", shape: [1_024, 4_096]),
        .init(name: layer + "self_attn.o_proj.weight", shape: [4_096, 4_096]),
        .init(name: layer + "self_attn.q_norm.weight", shape: [256], addsOne: true),
        .init(name: layer + "self_attn.q_proj.weight", shape: [8_192, 4_096]),
        .init(name: layer + "self_attn.v_proj.weight", shape: [1_024, 4_096]),
        .init(name: "mtp.norm.weight", shape: [4_096], addsOne: true),
        .init(name: "mtp.pre_fc_norm_embedding.weight", shape: [4_096], addsOne: true),
        .init(name: "mtp.pre_fc_norm_hidden.weight", shape: [4_096], addsOne: true),
    ]

    static let pieces: [Piece] = [
        .init(file: "model.safetensors-00002-of-00004.safetensors", start: 5_033_171_624,
              tensors: ["mlp.down_proj.weight", "mlp.gate_proj.weight", "mlp.up_proj.weight"].map { layer + $0 }),
        .init(file: "model.safetensors-00003-of-00004.safetensors", start: 5_234_499_712,
              tensors: ["mtp.fc.weight", layer + "self_attn.q_proj.weight"]),
        .init(file: "model.safetensors-00004-of-00004.safetensors", start: 3_275_622_080,
              tensors: ["input_layernorm.weight", "post_attention_layernorm.weight", "self_attn.k_norm.weight", "self_attn.k_proj.weight",
                        "self_attn.o_proj.weight", "self_attn.q_norm.weight", "self_attn.v_proj.weight"].map { layer + $0 }
                  + ["mtp.norm.weight", "mtp.pre_fc_norm_embedding.weight", "mtp.pre_fc_norm_hidden.weight"]),
    ]

    static func range(of piece: Piece) -> Range<Int64> {
        piece.start..<(piece.start + Int64(piece.tensors.compactMap { name in tensors.first { $0.name == name }?.bytes }.reduce(0, +)))
    }

    private static func place(of piece: Piece, in folder: URL) -> URL { folder.appendingPathComponent("head/\(piece.file)") }

    static func received(in folder: URL) -> Int64 {
        pieces.reduce(0) { $0 + ResumableDownload.size(of: place(of: $1, in: folder)) }
    }

    /// Downloads the pieces and joins them. `onProgress` receives how many bytes there are.
    static func fetch(
        to folder: URL, configuration: URLSessionConfiguration = .ephemeral, onProgress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        guard let file = QwenModel.head.files.first, !QwenModel.head.isComplete(in: folder) else { return onProgress(QwenModel.head.bytes) }
        var before: Int64 = 0
        for piece in pieces {
            let begin = before
            try await ResumableDownload.run(
                try QwenModel.head.address(of: piece.file), range: range(of: piece), to: place(of: piece, in: folder),
                configuration: configuration
            ) { onProgress(begin + $0) }
            before += Int64(range(of: piece).count)
        }
        let destination = folder.appendingPathComponent(file.path)
        let partial = RemoteModel.partial(destination)
        try join(pieces.map { place(of: $0, in: folder) }, to: partial)
        // Without its pieces, a damaged one begins again.
        try FileManager.default.removeItem(at: folder.appendingPathComponent("head"))
        try RemoteModel.place(partial, at: destination, sha256: file.sha256)
    }

    /// Joins the pieces, which are in `files` in the order of `pieces`.
    static func join(_ files: [URL], to destination: URL) throws {
        var places: [String: (file: URL, offset: UInt64)] = [:]
        for (piece, file) in zip(pieces, files) {
            var offset: UInt64 = 0
            for tensor in piece.tensors.compactMap({ name in tensors.first { $0.name == name } }) {
                places[tensor.name] = (file, offset)
                offset += UInt64(tensor.bytes)
            }
        }
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        try output.write(contentsOf: header())
        for tensor in tensors {
            guard let place = places[tensor.name] else { throw CocoaError(.fileReadCorruptFile) }
            let input = try FileHandle(forReadingFrom: place.file)
            defer { try? input.close() }
            try input.seek(toOffset: place.offset)
            var left = tensor.bytes
            while left > 0 {
                guard let data = try input.read(upToCount: min(left, 1 << 22)), !data.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                try output.write(contentsOf: tensor.addsOne ? addingOne(data) : data)
                left -= data.count
            }
        }
    }

    /// The start of a safetensors file: the size of the list of tensors, and the list.
    static func header() -> Data {
        var list = #"{"__metadata__":{"format":"mlx","source":"Qwen/Qwen3.5-9B","norms":"mlx (+1)","base_hidden_variant":"post_norm"}"#
        var offset = 0
        for tensor in tensors {
            let shape = tensor.shape.map(String.init).joined(separator: ",")
            list += #","\#(tensor.name)":{"dtype":"BF16","shape":[\#(shape)],"data_offsets":[\#(offset),\#(offset + tensor.bytes)]}"#
            offset += tensor.bytes
        }
        list += "}"
        list += String(repeating: " ", count: (8 - list.utf8.count % 8) % 8)
        return withUnsafeBytes(of: UInt64(list.utf8.count).littleEndian) { Data($0) } + Data(list.utf8)
    }

    /// Numbers of 16 bits that are the first half of a Float.
    static func addingOne(_ data: Data) -> Data {
        var values = data.withUnsafeBytes { Array($0.bindMemory(to: UInt16.self)) }
        for index in values.indices {
            let bits = (Float(bitPattern: UInt32(values[index]) << 16) + 1).bitPattern
            // To the nearest, and to the even one when it is in the middle.
            values[index] = UInt16(truncatingIfNeeded: (bits + 0x7FFF + ((bits >> 16) & 1)) >> 16)
        }
        return values.withUnsafeBytes { Data($0) }
    }
}
