import Foundation

public struct VocabularyEntry: Equatable, Codable, Sendable {
    public let pronunciation: String
    public let spelling: String

    public init(pronunciation: String, spelling: String) {
        self.pronunciation = pronunciation
        self.spelling = spelling
    }
}

public struct Vocabulary: Sendable {
    public static let distributed: [VocabularyEntry] = [
        .init(pronunciation: "use state", spelling: "useState"),
        .init(pronunciation: "react", spelling: "React"),
        .init(pronunciation: "java script", spelling: "JavaScript"),
        .init(pronunciation: "type script", spelling: "TypeScript"),
        .init(pronunciation: "git hub", spelling: "GitHub"),
        .init(pronunciation: "open ai", spelling: "OpenAI"),
        .init(pronunciation: "pytorch", spelling: "PyTorch"),
        .init(pronunciation: "llm", spelling: "LLM")
    ]

    private struct Rule: Sendable {
        let words: [String]
        let spelling: String
    }
    private let rules: [Rule]

    public init(personal: [VocabularyEntry] = []) {
        var byPhrase = [[String]: String]()
        for entry in Self.distributed + personal {
            let words = entry.pronunciation.split(whereSeparator: \.isWhitespace).map { $0.lowercased() }
            let spelling = entry.spelling.trimmingCharacters(in: .whitespacesAndNewlines)
            if !words.isEmpty && !spelling.isEmpty { byPhrase[words] = spelling }
        }
        for entry in Self.distributed {
            let phrase = entry.pronunciation.split(whereSeparator: \.isWhitespace).map { $0.lowercased() }
            let alias = [entry.spelling.lowercased()]
            if let replacement = byPhrase[phrase], replacement != entry.spelling, byPhrase[alias] == nil {
                byPhrase[alias] = replacement
            }
        }
        rules = byPhrase.map { Rule(words: $0.key, spelling: $0.value) }
            .sorted { $0.words.count > $1.words.count }
    }

    func apply(to input: [TimedWord]) -> [TimedWord] {
        var output: [TimedWord] = []
        var i = 0
        while i < input.count {
            // Only repair the explicit weekday pattern, never general negation or hedges.
            if let repair = Self.weekdayRepair(input, at: i) {
                output.append(repair)
                i += 5
                continue
            }
            let match = rules.first { rule in
                guard rule.words.count <= input.count - i else { return false }
                return rule.words.indices.allSatisfy { n in
                    let parts = Self.parts(input[i + n].text)
                    return parts.word.lowercased() == rule.words[n]
                        && (n == 0 || parts.leading.isEmpty)
                        && (n == rule.words.count - 1 || parts.trailing.isEmpty)
                }
            }
            if let match {
                let last = input[i + match.words.count - 1]
                let text = Self.parts(input[i].text).leading + match.spelling + Self.parts(last.text).trailing
                output.append(TimedWord(text, samples: input[i].samples.lowerBound..<last.samples.upperBound))
                i += match.words.count
            } else {
                output.append(input[i]); i += 1
            }
        }
        return output
    }

    private static func parts(_ text: String) -> (leading: String, word: String, trailing: String) {
        guard let first = text.firstIndex(where: { $0.isLetter || $0.isNumber }),
              let last = text.lastIndex(where: { $0.isLetter || $0.isNumber }) else { return ("", text, "") }
        return (String(text[..<first]), String(text[first...last]), String(text[text.index(after: last)...]))
    }

    private static let weekdays = Set(["segunda", "terça", "quarta", "quinta", "sexta",
                                       "segunda-feira", "terça-feira", "quarta-feira", "quinta-feira", "sexta-feira"])

    private static func weekdayRepair(_ input: [TimedWord], at i: Int) -> TimedWord? {
        guard input.count - i >= 5 else { return nil }
        let first = input[i].text, old = parts(input[i + 1].text), marker = input[i + 2].text.lowercased()
        let new = parts(input[i + 4].text)
        guard first.lowercased() == "na", old.leading.isEmpty, weekdays.contains(old.word.lowercased()),
              ["", ",", "…", "..."].contains(old.trailing), marker == "não,",
              input[i + 3].text.lowercased() == "na", new.leading.isEmpty, weekdays.contains(new.word.lowercased()) else { return nil }
        return TimedWord(first + " " + input[i + 4].text,
                         samples: input[i].samples.lowerBound..<input[i + 4].samples.upperBound)
    }
}
