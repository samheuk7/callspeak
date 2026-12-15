import Foundation

public enum TextChunker {
    public static let defaultMaxChunkCharacters = 260

    public static func normalize(_ rawText: String) -> String {
        rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Splits arbitrarily long Korean/English text into natural sentence/paragraph chunks
    /// so synthesis starts rapidly, supports responsive pause/stop, and avoids AVSpeechSynthesizer stalls.
    public static func split(_ rawText: String, maxCharacters: Int = defaultMaxChunkCharacters) -> [String] {
        let normalized = normalize(rawText)
        guard !normalized.isEmpty else { return [] }
        let limit = max(40, maxCharacters)

        let paragraphs = normalized
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var result: [String] = []
        for paragraph in paragraphs {
            if paragraph.count <= limit {
                result.append(paragraph)
                continue
            }
            let sentences = splitIntoSentences(paragraph)
            var current = ""
            for sentence in sentences {
                if sentence.count > limit {
                    if !current.isEmpty {
                        result.append(current)
                        current = ""
                    }
                    result.append(contentsOf: hardSplit(sentence, limit: limit))
                } else if current.isEmpty {
                    current = sentence
                } else if current.count + 1 + sentence.count <= limit {
                    current += " " + sentence
                } else {
                    result.append(current)
                    current = sentence
                }
            }
            if !current.isEmpty {
                result.append(current)
            }
        }
        return result
    }

    private static func splitIntoSentences(_ text: String) -> [String] {
        var sentences: [String] = []
        var buffer = ""
        let terminators: Set<Character> = [".", "!", "?", "。", "！", "？", "…"]

        for ch in text {
            buffer.append(ch)
            if terminators.contains(ch) {
                let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    sentences.append(trimmed)
                }
                buffer = ""
            }
        }
        let remainder = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !remainder.isEmpty {
            sentences.append(remainder)
        }
        return sentences
    }

    private static func hardSplit(_ sentence: String, limit: Int) -> [String] {
        var chunks: [String] = []
        var remaining = sentence[...]
        while remaining.count > limit {
            let cutIndex = remaining.index(remaining.startIndex, offsetBy: limit)
            let candidate = remaining[..<cutIndex]
            if let lastSpace = candidate.lastIndex(where: { $0 == " " || $0 == "," || $0 == "，" }) {
                let piece = String(remaining[...lastSpace]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !piece.isEmpty {
                    chunks.append(piece)
                }
                remaining = remaining[remaining.index(after: lastSpace)...]
                    .drop(while: { $0 == " " })
            } else {
                chunks.append(String(candidate))
                remaining = remaining[cutIndex...]
            }
        }
        let tail = String(remaining).trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            chunks.append(tail)
        }
        return chunks
    }
}
