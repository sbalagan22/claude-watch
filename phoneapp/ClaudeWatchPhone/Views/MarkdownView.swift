import SwiftUI
import WatchLink

struct MarkdownView: View {
    let blocks: [Markdown.Block]
    init(_ text: String) { blocks = Markdown.blocks(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in view(block) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func view(_ block: Markdown.Block) -> some View {
        switch block {
        case .paragraph(let text): inline(text)
        case .heading(let level, let text):
            inline(text).font(level == 1 ? .title3.weight(.bold) : level == 2 ? .headline : .subheadline.weight(.bold))
                .padding(.top, 4).accessibilityAddTraits(.isHeader)
        case .item(let indent, let marker, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker).foregroundStyle(Palette.muted).monospacedDigit()
                inline(text)
            }
            .padding(.leading, CGFloat(min(indent, 4)) * 16)
        case .quote(let text):
            inline(text).foregroundStyle(Palette.muted).padding(.leading, 12)
                .overlay(alignment: .leading) { Capsule().fill(Palette.track).frame(width: 3) }
        case .code(let language, let text): CodeBlock(text: text, title: language)
        case .rule: Palette.line.frame(height: 1)
        case .table(let header, let rows):
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                    GridRow { ForEach(Array(header.enumerated()), id: \.offset) { inline($1).fontWeight(.semibold) } }
                    Palette.line.frame(height: 1).gridCellUnsizedAxes(.horizontal)
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        GridRow { ForEach(Array(row.enumerated()), id: \.offset) { inline($1) } }
                    }
                }
                .font(.subheadline).padding(12)
            }
            .background(Palette.code, in: .rect(cornerRadius: 10))
        }
    }

    private func inline(_ text: String) -> Text {
        guard var styled = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                                                failurePolicy: .returnPartiallyParsedIfPossible)) else { return Text(text) }
        for run in styled.runs {
            if run.inlinePresentationIntent?.contains(.code) == true {
                styled[run.range].font = .callout.monospaced()
                styled[run.range].foregroundColor = Palette.accentText
            }
            // Only the web. A link to an app could do anything.
            if let link = run.link, !["http", "https"].contains(link.scheme?.lowercased()) { styled[run.range].link = nil }
        }
        return Text(styled)
    }
}

/// Code as written, scrolling sideways, with lines of a diff in their colours.
struct CodeBlock: View {
    let text: String
    var title = ""
    var isDiff = false
    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).foregroundStyle(Palette.muted)
                Spacer()
                Button(isCopied ? "Copied" : "Copy") {
                    UIPasteboard.general.string = text
                    isCopied = true
                }
                .foregroundStyle(Palette.muted).frame(minWidth: 44, minHeight: 32, alignment: .trailing)
            }
            .font(.caption.weight(.medium)).padding(.horizontal, 12)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(styled).font(.footnote.monospaced()).textSelection(.enabled).fixedSize()
                    .padding(.horizontal, 12).padding(.bottom, 12)
            }
        }
        .background(Palette.code, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line))
    }

    private var styled: AttributedString {
        guard isDiff || title == "diff" else { return AttributedString(text) }
        var all = AttributedString()
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            var part = AttributedString((index > 0 ? "\n" : "") + line)
            if line.hasPrefix("+") { part.foregroundColor = Palette.ok } else if line.hasPrefix("-") { part.foregroundColor = Palette.failedFill }
            all += part
        }
        return all
    }
}
