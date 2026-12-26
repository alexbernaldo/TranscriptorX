import Foundation

// Usage: tx-eval <reference.txt> <transcript.txt>
//
// Compares a transcript with its reference and prints the word and character
// error rates as JSON. Case, accents and punctuation do not count.

struct Comparison: Encodable {
    let referenceWords: Int
    let transcriptWords: Int
    let wordErrorRate: Double
    let characterErrorRate: Double
}

/// Lowercase words without accents or punctuation.
func normalizedWords(_ text: String) -> [String] {
    text.lowercased()
        .folding(options: .diacriticInsensitive, locale: nil)
        .components(separatedBy: CharacterSet.alphanumerics.inverted)
        .filter { !$0.isEmpty }
}

/// Levenshtein distance with two rows, so long transcripts fit in memory.
func editDistance<Element: Equatable>(_ reference: [Element], _ transcript: [Element]) -> Int {
    var previous = Array(0...transcript.count)
    for (row, expected) in reference.enumerated() {
        var current = [row + 1]
        current.reserveCapacity(transcript.count + 1)
        for (column, found) in transcript.enumerated() {
            let substitution = previous[column] + (expected == found ? 0 : 1)
            current.append(min(substitution, previous[column + 1] + 1, current[column] + 1))
        }
        previous = current
    }
    return previous[transcript.count]
}

func compare(reference: String, transcript: String) -> Comparison {
    let expected = normalizedWords(reference)
    let found = normalizedWords(transcript)
    let expectedCharacters = Array(expected.joined().utf16)
    let foundCharacters = Array(found.joined().utf16)
    return Comparison(
        referenceWords: expected.count,
        transcriptWords: found.count,
        wordErrorRate: Double(editDistance(expected, found)) / Double(max(expected.count, 1)),
        characterErrorRate: Double(editDistance(expectedCharacters, foundCharacters)) / Double(max(expectedCharacters.count, 1))
    )
}

guard CommandLine.arguments.count == 3 else {
    FileHandle.standardError.write(Data("usage: tx-eval <reference.txt> <transcript.txt>\n".utf8))
    exit(64)
}
let comparison = compare(
    reference: try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8),
    transcript: try String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8)
)
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
print(String(decoding: try encoder.encode(comparison), as: UTF8.self))
