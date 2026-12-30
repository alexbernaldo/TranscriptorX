import Foundation

/// The AI that can be downloaded: Qwen 3.5, with 9 billion parameters in 4 bits.
enum QwenModel {
    static let id = "qwen3.5-9b"
    static let name = "Qwen 3.5"

    /// With less memory it would not fit beside macOS.
    static let minimumMemory: UInt64 = 16 * 1_024 * 1_024 * 1_024
    static var fitsInThisMac: Bool { ProcessInfo.processInfo.physicalMemory >= minimumMemory }

    static var directory: URL { folder("models/\(id)") }
    /// What its program writes: how it works best in this Mac, and never a text of the user.
    static var workFolder: URL { folder("kapitsa") }

    private static func folder(_ path: String) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Transcriptor/\(path)", isDirectory: true)
    }

    static var isDownloaded: Bool { isComplete(in: directory) }
    static func isComplete(in folder: URL) -> Bool { files.isComplete(in: folder) && head.isComplete(in: folder) }
    static var bytes: Int64 { files.bytes + head.bytes }

    static let files = RemoteModel(
        repository: "nace-ai/Qwen3.5-9B-MLX-4bit", revision: "867adaa1c6d84d1fd9b4f37f43836019c877ba59",
        files: [
            .init(path: "config.json", bytes: 2_833, sha256: nil),
            .init(path: "chat_template.jinja", bytes: 7_756, sha256: nil),
            .init(path: "model.safetensors.index.json", bytes: 118_540, sha256: nil),
            .init(path: "preprocessor_config.json", bytes: 390, sha256: nil),
            .init(path: "processor_config.json", bytes: 991, sha256: nil),
            .init(path: "video_preprocessor_config.json", bytes: 385, sha256: nil),
            .init(path: "tokenizer_config.json", bytes: 9_187, sha256: nil),
            .init(path: "tokenizer.json", bytes: 19_989_325, sha256: "06b9509352d2af50381ab2247e083b80d32d5c0aba91c272ca9ff729b6a0e523"),
            .init(path: "vocab.json", bytes: 6_722_759, sha256: nil),
            .init(path: "model-00002-of-00002.safetensors", bytes: 600_449_856,
                  sha256: "064abfd6ad459a2ff887ae80525dadad52601b95900ac803a7edca170b32aa46"),
            .init(path: "model-00001-of-00002.safetensors", bytes: 5_349_771_584,
                  sha256: "93f4d1d220472124cbf0cd6049ebcc2a2b72f71286a9292e01290592899880e6"),
        ])

    /// What is written in the folder until everything is there.
    static func received(in folder: URL) -> Int64 {
        let pieces = head.isComplete(in: folder) ? head.bytes : QwenHead.received(in: folder)
        return files.received(in: folder) + pieces
    }

    /// The part that guesses the next words, which makes it write more than twice as fast. It comes from the original model of Qwen.
    static let head = RemoteModel(
        repository: "Qwen/Qwen3.5-9B", revision: "c202236235762e1c871ad0ccb60c8ee5ba337b9a",
        files: [.init(path: "mtp.safetensors", bytes: 486_582_960, sha256: "5f7c656b3930220c704c52d6c9ad0ab82cacf8da4b66c2f2361cbc3acee25a1f")])
}
