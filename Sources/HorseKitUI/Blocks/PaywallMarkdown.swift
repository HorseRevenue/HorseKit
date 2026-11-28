import SwiftUI

/// Text from a design: `**bold**`, `*italic*` and `~~struck~~`, as the dashboard's preview draws
/// them, with bold runs in the emphasis colour when the block has one.
struct MarkdownText: View {
    let text: String
    var emphasis: Color?

    init(_ text: String, emphasis: Color? = nil) { self.text = text; self.emphasis = emphasis }

    var body: some View { Text(Self.attributed(text, emphasis: emphasis)) }

    static func attributed(_ text: String, emphasis: Color?) -> AttributedString {
        guard text.contains("*") || text.contains("~") || text.contains("_") else { return AttributedString(text) }
        var s = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        if let emphasis {
            for run in s.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
                s[run.range].foregroundColor = emphasis
            }
        }
        return s
    }
}
