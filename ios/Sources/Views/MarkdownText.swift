import SwiftUI

/// Shows the Markdown that the model tends to write: bold, italics, code, links, headings and lists.
struct MarkdownText: View {
    private enum Line {
        case heading(AttributedString)
        case item(marker: String, depth: Int, AttributedString)
        case text(AttributedString)
        case rule
    }

    private let lines: [Line]

    init(_ source: String) {
        lines = source.split(whereSeparator: \.isNewline).compactMap(Self.parse)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                switch line {
                case .heading(let text):
                    Text(text)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                case .item(let marker, let depth, let text):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(marker)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Text(text)
                    }
                    .padding(.leading, CGFloat(depth) * 16)
                case .text(let text):
                    Text(text)
                case .rule:
                    Rule(color: .hairline)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private static func parse(_ line: Substring) -> Line? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return nil }
        if trimmed.count >= 3, let first = trimmed.first, "-*_".contains(first), trimmed.allSatisfy({ $0 == first }) {
            return .rule
        }
        if let match = trimmed.wholeMatch(of: #/#{1,6}\s+(.+)/#) {
            return .heading(inline(match.1))
        }
        let indent = line.prefix { $0.isWhitespace }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let depth = min(indent / 2, 3)
        if let match = trimmed.wholeMatch(of: #/[-*+•]\s+(.+)/#) {
            return .item(marker: "•", depth: depth, inline(match.1))
        }
        if let match = trimmed.wholeMatch(of: #/(\d+[.)])\s+(.+)/#) {
            return .item(marker: String(match.1), depth: depth, inline(match.2))
        }
        return .text(inline(trimmed[...]))
    }

    /// Bold is found here, because the Markdown rules do not close it in text such as "**치과(3시)**는".
    private static func inline(_ source: Substring) -> AttributedString {
        var result = AttributedString()
        var rest = source
        while let match = rest.firstMatch(of: #/\*\*(.+?)\*\*/#) {
            result += styled(rest[..<match.range.lowerBound])
            var bold = styled(match.1)
            bold.inlinePresentationIntent = .stronglyEmphasized
            result += bold
            rest = rest[match.range.upperBound...]
        }
        return result + styled(rest)
    }

    private static func styled(_ source: Substring) -> AttributedString {
        let text = String(source)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        // Text that is not valid Markdown is shown as it is.
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
