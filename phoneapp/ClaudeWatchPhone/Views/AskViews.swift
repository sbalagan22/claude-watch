import SwiftUI
import WatchLink

/// A permission request above the message box. Allow is on the full view only.
struct AskCard: View {
    @Environment(PhoneModel.self) private var model
    let ask: LinkAsk
    @State private var isReviewing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Glyph("still/needs-you", size: 18).foregroundStyle(Palette.accentText)
                Text(ask.title).font(.subheadline.weight(.semibold))
            }
            Text(ask.summary).font(.footnote.monospaced()).lineLimit(3)
            HStack(spacing: 10) {
                Button("Deny") { model.deny(ask) }.buttonStyle(.kit(wide: true)).disabled(!model.isConnected)
                Button("Review") { isReviewing = true }.buttonStyle(.kit(.primary, wide: true))
            }
        }
        .card(Palette.raised, padding: 12)
        .sheet(isPresented: $isReviewing) { ReviewView(ask: ask) }
    }
}

/// The whole command or diff, with the answer.
struct ReviewView: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let ask: LinkAsk
    @State private var isAllowing = false

    private var review: LinkReview? { model.reviews[ask.id] }
    private var isWaiting: Bool { model.state?.asks.contains { $0.id == ask.id } == true }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let review {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(review.warnings, id: \.title) { warning in
                            HStack(alignment: .top, spacing: 10) {
                                Glyph("ui/warning")
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(warning.title).font(.subheadline.weight(.semibold))
                                    Text(warning.detail).font(.footnote).foregroundStyle(Palette.text)
                                }
                            }
                            .foregroundStyle(Palette.failed).card(Palette.failed.opacity(0.12), padding: 12)
                        }
                        ReviewLines(lines: review.lines)
                        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                            row("Tool", review.tool)
                            row("Runs in", review.folder)
                            if let session = model.session(ask.sessionID) { row("Session", session.name) }
                        }
                        .font(.footnote)
                    }
                    .padding(16)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                }
            }
            .safeAreaInset(edge: .bottom) { buttons }
            .screen()
            .navigationTitle(ask.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .task(id: model.isConnected) { if model.isConnected { model.loadReview(ask.id) } }
        // Answered on the Mac, or over.
        .onChange(of: isWaiting, initial: true) { if !isWaiting { dismiss() } }
    }

    private var buttons: some View {
        VStack(spacing: 8) {
            if let note { Text(note).font(.footnote).foregroundStyle(Palette.muted).multilineTextAlignment(.center) }
            HStack(spacing: 10) {
                Button("Deny") { model.deny(ask) }.buttonStyle(.kit(wide: true)).disabled(!model.isConnected)
                Button(isAllowing ? "Allowing…" : "Allow once") {
                    isAllowing = true
                    Task {
                        await model.allow(ask)
                        isAllowing = false
                    }
                }
                .buttonStyle(.kit(.primary, wide: true)).disabled(!model.isConnected || review == nil || isAllowing || (ask.isRisky && !Owner.canCheck))
            }
        }
        .padding(16).background(Palette.panel.ignoresSafeArea())
    }

    private var note: String? {
        if !model.isConnected { return "Your Mac isn’t connected. The request is still open there." }
        if ask.isRisky { return Owner.canCheck ? "This is risky, so it asks for Face ID." : "Risky requests need Face ID or a passcode on this iPhone. Answer on your Mac." }
        return nil
    }

    private func row(_ name: String, _ value: String) -> some View {
        GridRow { Text(name).foregroundStyle(Palette.muted); Text(value) }
    }
}

/// Every line, wrapped and never cut.
private struct ReviewLines: View {
    let lines: [LinkReview.Line]
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line.text.isEmpty ? " " : line.text).font(.footnote.monospaced())
                    .foregroundStyle(line.kind == .added ? Palette.ok : line.kind == .removed ? Palette.failedFill : line.kind == .note ? Palette.muted : Palette.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 2)
                    .background(line.kind == .added ? Palette.ok.opacity(0.1) : line.kind == .removed ? Palette.failed.opacity(0.1) : .clear)
            }
        }
        .padding(.vertical, 10)
        .background(Palette.code, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line))
    }
}

/// Claude's own question, with its choices or your own words.
struct QuestionCard: View {
    @Environment(PhoneModel.self) private var model
    let question: LinkQuestion
    @State private var chosen: [String: Set<String>] = [:]
    @State private var typed: [String: String] = [:]
    @State private var isSending = false

    private var answers: [String: String] {
        question.items.reduce(into: [:]) { result, item in
            let own = (typed[item.text] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let picked = item.options.map(\.label).filter { chosen[item.text]?.contains($0) == true }
            let all = item.allowsSeveral ? picked + [own].filter { !$0.isEmpty } : own.isEmpty ? picked : [own]
            if !all.isEmpty { result[item.text] = all.joined(separator: ", ") }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(question.items, id: \.text) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(item.text).font(.subheadline.weight(.semibold))
                            ForEach(item.options, id: \.label) { option(item, $0) }
                            if question.canAnswer {
                                TextField("Something else", text: Binding(get: { typed[item.text] ?? "" }, set: {
                                    typed[item.text] = $0
                                    if !item.allowsSeveral, !$0.isEmpty { chosen[item.text] = nil }
                                }))
                                .font(.subheadline).padding(11).background(Palette.field, in: .rect(cornerRadius: 11))
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 340).fixedSize(horizontal: false, vertical: true)
            if question.canAnswer {
                Button(isSending ? "Answering…" : "Answer") {
                    isSending = true
                    model.answer(question, answers)
                }
                .buttonStyle(.kit(.primary, wide: true))
                .disabled(answers.count < question.items.count || !model.isConnected || isSending)
                .onChange(of: model.isConnected) { isSending = false }
            } else {
                Text("Answer on your Mac").font(.footnote).foregroundStyle(Palette.muted)
            }
        }
        .card(Palette.raised, padding: 12)
    }

    private func option(_ item: LinkQuestion.Item, _ option: LinkQuestion.Option) -> some View {
        let isOn = chosen[item.text]?.contains(option.label) == true
        return Button {
            if item.allowsSeveral { chosen[item.text, default: []].formSymmetricDifference([option.label]) }
            else { chosen[item.text] = [option.label]; typed[item.text] = nil }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(option.label).font(.subheadline.weight(.medium))
                if !option.detail.isEmpty { Text(option.detail).font(.caption).foregroundStyle(Palette.muted) }
            }
            .multilineTextAlignment(.leading).padding(11).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(isOn ? Palette.accent.opacity(0.18) : Palette.field, in: .rect(cornerRadius: 11))
            .overlay { if isOn { RoundedRectangle(cornerRadius: 11).strokeBorder(Palette.accentText) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(!question.canAnswer).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
