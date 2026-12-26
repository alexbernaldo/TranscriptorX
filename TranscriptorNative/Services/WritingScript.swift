import Foundation

/// The letters of a language, by its ISO 15924 code: «Latn», «Cyrl», «Arab»…
struct WritingScript: Hashable, Sendable {
    let code: String

    /// Unicode blocks of each script that the models can write.
    private static let blocks: [String: [ClosedRange<UInt32>]] = [
        "Latn": [0x41...0x5A, 0x61...0x7A, 0xAA...0xAA, 0xBA...0xBA, 0xC0...0xD6, 0xD8...0xF6, 0xF8...0x2AF,
                 0x1D00...0x1DBF, 0x1E00...0x1EFF, 0x2C60...0x2C7F, 0xA720...0xA7FF, 0xAB30...0xAB6F, 0xFB00...0xFB06],
        "Arab": [0x600...0x6FF, 0x750...0x77F, 0x870...0x8FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF],
        "Armn": [0x530...0x58F, 0xFB13...0xFB17],
        "Beng": [0x980...0x9FF],
        "Cans": [0x1400...0x167F, 0x18B0...0x18FF],
        "Cyrl": [0x400...0x52F, 0x1C80...0x1C8F, 0x2DE0...0x2DFF, 0xA640...0xA69F],
        "Deva": [0x900...0x97F, 0xA8E0...0xA8FF],
        "Ethi": [0x1200...0x139F, 0x2D80...0x2DDF, 0xAB00...0xAB2F],
        "Geor": [0x10A0...0x10FF, 0x1C90...0x1CBF, 0x2D00...0x2D2F],
        "Grek": [0x370...0x3FF, 0x1F00...0x1FFF],
        "Gujr": [0xA80...0xAFF],
        "Guru": [0xA00...0xA7F],
        "Hang": [0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7FF],
        "Hans": [0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x323AF],
        "Hebr": [0x590...0x5FF, 0xFB1D...0xFB4F],
        "Jpan": [0x3005...0x3007, 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F, 0x3400...0x4DBF, 0x4E00...0x9FFF],
        "Kali": [0xA900...0xA92F],
        "Khmr": [0x1780...0x17FF, 0x19E0...0x19FF],
        "Knda": [0xC80...0xCFF],
        "Laoo": [0xE80...0xEFF],
        "Lisu": [0xA4D0...0xA4FF],
        "Mlym": [0xD00...0xD7F],
        "Mymr": [0x1000...0x109F, 0xA9E0...0xA9FF, 0xAA60...0xAA7F],
        "Orya": [0xB00...0xB7F],
        "Sinh": [0xD80...0xDFF],
        "Taml": [0xB80...0xBFF],
        "Telu": [0xC00...0xC7F],
        "Tfng": [0x2D30...0x2D7F],
        "Thaa": [0x780...0x7BF],
        "Thai": [0xE00...0xE7F],
        "Tibt": [0xF00...0xFFF],
    ]

    private static let sharedBlocks: [String: String] = ["Hant": "Hans"]
    /// Marks inside the block of one script that others use too: the Indian full stops and the Arabic comma and question mark.
    private static let sharedMarks: Set<UInt32> = [0x964, 0x965, 0x60C, 0x61B, 0x61F, 0x6D4]

    private var ranges: [ClosedRange<UInt32>] { Self.blocks[Self.sharedBlocks[code] ?? code] ?? [] }

    var isKnown: Bool { !ranges.isEmpty }


    /// Whether a text is read from right to left, by its first letter.
    static func isRightToLeft(_ text: String) -> Bool {
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            return rightToLeft.contains { $0.contains(scalar.value) }
        }
        return false
    }

    private static let rightToLeft = ["Arab", "Hebr", "Thaa"].flatMap { blocks[$0] ?? [] }

    /// Letters of this script, and the numbers, marks and spaces that every script uses.
    func writes(_ character: String) -> Bool {
        character.unicodeScalars.allSatisfy { scalar in
            Self.sharedMarks.contains(scalar.value) || ranges.contains { $0.contains(scalar.value) } || !Self.isLetterOfAnotherScript(scalar)
        }
    }

    private static func isLetterOfAnotherScript(_ scalar: Unicode.Scalar) -> Bool {
        blocks.values.contains { $0.contains { $0.contains(scalar.value) } }
    }
}
