import Foundation

/// Writes the marks that are said while dictating. The commands in English are the ones that Apple documents for
/// Dictation (support.apple.com/guide/mac-help/mh40695), and the Spanish ones are the names of the signs in the RAE.
enum SpokenPunctuation {
    private enum Mark: Equatable {
        /// Next to the previous word: «,».
        case after(String)
        /// A bracket or a quote, next to what is inside.
        case open(String), close(String)
        /// The same phrase opens and closes.
        case quote(String)
        /// Between spaces: «–».
        case alone(String)
        /// Joins two words: «-».
        case joins(String)
        case lines(Int)
    }

    /// A phrase, what it writes, and the words around that say that it is not a command.
    private struct Command {
        let words: [String]
        let mark: Mark
        var notAfter: Set<String> = []
        var notBefore: Set<String> = []

        init(_ phrase: String, _ mark: Mark, notAfter: String = "", notBefore: String = "") {
            words = phrase.split(separator: " ").map { SpokenPunctuation.key($0) }
            self.mark = mark
            self.notAfter = Set(notAfter.split(separator: " ").map { SpokenPunctuation.key($0) })
            self.notBefore = Set(notBefore.split(separator: " ").map { SpokenPunctuation.key($0) })
        }
    }

    private static let english: [Command] = [
        Command("comma", .after(","), notAfter: "a the each every this that missing serial oxford", notBefore: "separated"),
        Command("period", .after("."),
                notAfter: "a an the this that each every any one same first second third last next time grace trial long short whole entire brief waiting notice warranty probation school class historical busy difficult my your his her our their",
                notBefore: "of piece drama"),
        Command("full stop", .after("."), notAfter: "a the"),
        Command("semicolon", .after(";"), notAfter: "a the"), Command("semi colon", .after(";"), notAfter: "a the"),
        Command("colon", .after(":"), notAfter: "a the my your his her", notBefore: "cancer"),
        Command("question mark", .after("?"), notAfter: "a the big"), Command("exclamation mark", .after("!"), notAfter: "a the"),
        Command("exclamation point", .after("!"), notAfter: "a the"), Command("ellipsis", .after("..."), notAfter: "an the"), Command("dot dot dot", .after("...")),
        Command("open parenthesis", .open("(")), Command("close parenthesis", .close(")")), Command("open paren", .open("(")), Command("close paren", .close(")")),
        Command("open parentheses", .open("(")), Command("close parentheses", .close(")")),
        Command("open bracket", .open("[")), Command("close bracket", .close("]")), Command("open square bracket", .open("[")), Command("close square bracket", .close("]")),
        Command("open brace", .open("{")), Command("close brace", .close("}")), Command("open curly bracket", .open("{")), Command("close curly bracket", .close("}")),
        Command("open curly brace", .open("{")), Command("close curly brace", .close("}")),
        Command("open quote", .open("\"")), Command("close quote", .close("\"")), Command("open quotes", .open("\"")), Command("close quotes", .close("\"")),
        Command("begin quote", .open("\"")), Command("end quote", .close("\"")), Command("unquote", .close("\"")), Command("double quote", .quote("\""), notAfter: "a the"),
        Command("quotation mark", .quote("\""), notAfter: "a the"), Command("single quote", .quote("'"), notAfter: "a the"),
        Command("quote", .quote("\""), notAfter: "a an the this that my your his her our their to i we you they can will would could should must please and or famous direct price",
                notBefore: "from of for me him her them us by the this that a is was unquote"),
        Command("apostrophe", .joins("'"), notAfter: "an the"),
        Command("dash", .alone("–"), notAfter: "a the to quick mad", notBefore: "of"), Command("em dash", .alone("—"), notAfter: "an the"),
        Command("hyphen", .joins("-"), notAfter: "a the"),
        Command("new line", .lines(1), notAfter: "a an the this our your their", notBefore: "of"), Command("newline", .lines(1), notAfter: "a the"),
        Command("new paragraph", .lines(2), notAfter: "a an the this", notBefore: "of"),
    ]

    private static let spanish: [Command] = [
        Command("coma", .after(","), notAfter: "en un el la una del al que no se lo me te le profundo", notBefore: "profundo inducido etílico diabético algo mucho poco bien"),
        Command("punto", .after("."),
                notAfter: "a al en el un este ese aquel cada primer segundo tercer último algún ningún hasta qué otro mismo tu su mi del buen cierto tal medio de y",
                notBefore: "de débil fuerte muerto medio cero clave crítico ciego"),
        Command("punto final", .after("."), notAfter: "el un"), Command("punto y seguido", .after("."), notAfter: "el un"),
        Command("punto y aparte", .lines(-2), notAfter: "el un"), Command("punto y coma", .after(";"), notAfter: "el un"),
        Command("dos puntos", .after(":"), notAfter: "los estos esos por de en con a tiene tengo hay son otros las", notBefore: "de más menos porcentuales suspensivos"),
        Command("puntos suspensivos", .after("..."), notAfter: "los unos"),
        Command("abrir interrogación", .open("¿")), Command("cerrar interrogación", .close("?")), Command("abre interrogación", .open("¿")), Command("cierra interrogación", .close("?")),
        Command("signo de interrogación", .after("?"), notAfter: "un el"), Command("interrogación", .after("?"), notAfter: "una la de"),
        Command("abrir exclamación", .open("¡")), Command("cerrar exclamación", .close("!")), Command("abre exclamación", .open("¡")), Command("cierra exclamación", .close("!")),
        Command("signo de exclamación", .after("!"), notAfter: "un el"), Command("exclamación", .after("!"), notAfter: "una la de"),
        Command("abrir paréntesis", .open("(")), Command("cerrar paréntesis", .close(")")), Command("abre paréntesis", .open("(")), Command("cierra paréntesis", .close(")")),
        Command("abrir comillas", .open("«")), Command("cerrar comillas", .close("»")), Command("abre comillas", .open("«")), Command("cierra comillas", .close("»")),
        Command("abrir corchetes", .open("[")), Command("cerrar corchetes", .close("]")), Command("abrir corchete", .open("[")), Command("cerrar corchete", .close("]")),
        Command("abrir llaves", .open("{")), Command("cerrar llaves", .close("}")), Command("abrir llave", .open("{")), Command("cerrar llave", .close("}")),
        Command("guion", .joins("-"), notAfter: "un el del al mi tu su este ese", notBefore: "de"), Command("raya", .alone("—"), notAfter: "una la de a", notBefore: "de"),
        Command("nueva línea", .lines(1), notAfter: "una la esta nuestra", notBefore: "de"), Command("salto de línea", .lines(1), notAfter: "un el"),
        Command("nuevo párrafo", .lines(2), notAfter: "un el este", notBefore: "de"),
    ]

    /// By their first word, the longest first: «punto y coma» goes before «punto».
    private static func index(_ commands: [Command]) -> [String: [Command]] {
        Dictionary(grouping: commands) { $0.words[0] }.mapValues { $0.sorted { $0.words.count > $1.words.count } }
    }

    private static let inEnglish = index(english), inSpanish = index(spanish), inBoth = index(spanish + english)

    private static let edges = CharacterSet.punctuationCharacters.union(.symbols)

    private static func key(_ word: some StringProtocol) -> String {
        word.trimmingCharacters(in: edges).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    static func apply(_ text: String, language: String) -> String {
        let commands = language.lowercased().hasPrefix("en") ? inEnglish : language.lowercased().hasPrefix("es") ? inSpanish : inBoth
        var writer = Writer(language: language)
        for (number, line) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            if number > 0 { writer.write(.lines(1)) }
            let words = line.split(whereSeparator: \.isWhitespace).map(String.init), keys = words.map { key($0) }
            var index = 0
            while index < words.count {
                if let command = command(at: index, words: words, keys: keys, in: commands), !(keys[index] == "unquote" && !writer.isQuoting) {
                    writer.write(command.mark)
                    index += command.words.count
                    // The model may write its own mark behind the command: «coma,». Only a bracket keeps it.
                    if case .close = command.mark { writer.keep(words[index - 1].suffix(while: { ",.;:!?".contains($0) })) }
                } else {
                    writer.write(words[index])
                    index += 1
                }
            }
        }
        return writer.text
    }

    private static func command(at index: Int, words: [String], keys: [String], in commands: [String: [Command]]) -> Command? {
        commands[keys[index]]?.first { command in
            let end = index + command.words.count
            guard end <= words.count, Array(keys[index..<end]) == command.words else { return false }
            // A mark inside the phrase: they are two sentences and not a command.
            guard words[index..<(end - 1)].allSatisfy({ $0.last!.isLetter }) else { return false }
            if index > 0, words[index - 1].last!.isLetter, command.notAfter.contains(keys[index - 1]) { return false }
            return end == words.count || !words[end - 1].last!.isLetter || !command.notBefore.contains(keys[end])
        }
    }

    /// The text that is being written, with its spaces and its capital letters.
    private struct Writer {
        let language: String
        private(set) var text = ""
        private var isStart = true
        private var wantsSpace = false
        /// The quotes and brackets without closing.
        private var open: Set<String> = []

        init(language: String) { self.language = language }

        var isQuoting: Bool { open.contains("\"") }

        mutating func write(_ word: String) {
            if wantsSpace { text += " " }
            // «¿qué» at the start is «¿Qué».
            let letter = word.firstIndex { !"¿¡".contains($0) } ?? word.startIndex
            text += isStart && word[letter].isLowercase ? word[..<letter] + word[letter].uppercased() + word[word.index(after: letter)...] : word
            isStart = SentenceBoundary.endsSentence(word, language: language)
            wantsSpace = true
        }

        mutating func write(_ mark: Mark) {
            switch mark {
            case .after(let sign):
                dropMarks(",;:.")
                let isDone = text.last.map { "?!….".contains($0) } ?? false
                if sign != "." || !isDone { text += sign }
                isStart = !",;:".contains(sign)
                wantsSpace = true
            case .open(let sign):
                text += (wantsSpace ? " " : "") + sign
                if sign != "¿", sign != "¡" { isStart = false }
                open.insert(sign)
                wantsSpace = false
            case .close(let sign):
                let asks = sign == "?" || sign == "!"
                dropMarks(asks ? ",;:." : ",;:")
                isStart = asks || (isStart && !text.isEmpty)
                open.remove(sign)
                text += sign
                wantsSpace = true
            case .quote(let sign):
                write(open.contains(sign) ? .close(sign) : .open(sign))
            case .alone(let sign):
                text += (wantsSpace ? " " : "") + sign
                wantsSpace = true
            case .joins(let sign):
                // At the start of a line it is the one of a list.
                if text.last.map(\.isNewline) ?? true { return write(.alone(sign)) }
                dropMarks(",;:.")
                isStart = false
                text += sign
                wantsSpace = false
            case .lines(let count):
                // Below zero, with a full stop.
                if count < 0 { write(.after(".")) } else { dropMarks(",;") }
                text += String(repeating: "\n", count: abs(count))
                (isStart, wantsSpace) = (true, false)
            }
        }

        /// The marks that were behind a closing bracket.
        mutating func keep(_ marks: Substring) {
            guard !marks.isEmpty, text.last.map({ !"?!".contains($0) }) ?? false else { return }
            text += marks
            isStart = marks.contains { ".?!".contains($0) }
        }

        /// The mark that the model wrote before the command. The stop of «etc.» and the three of «...» stay.
        private mutating func dropMarks(_ marks: String) {
            while let last = text.last, marks.contains(last), !text.hasSuffix("..") {
                if last == ".", !SentenceBoundary.endsSentence(String(text.suffix(while: { !$0.isWhitespace })), language: language) { return }
                text.removeLast()
            }
        }
    }
}

private extension String {
    func suffix(while isKept: (Character) -> Bool) -> Substring { self[(lastIndex { !isKept($0) }.map(index(after:)) ?? startIndex)...] }
}
