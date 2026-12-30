import SwiftUI
import WatchLink

struct ChatView: View {
    @Environment(PhoneModel.self) private var model
    let id: String
    @State private var isAtEnd = true
    @State private var position = ScrollPosition(edge: .bottom)

    private var log: ChatLog? { model.chats[id] }
    private var session: LinkSession? { model.session(id) }
    private var outgoing: [Outgoing] { model.outbox.filter { $0.message.sessionID == id } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if let log {
                    if log.earlier != nil {
                        ProgressView().frame(maxWidth: .infinity).padding(8)
                            .onAppear { model.loadOlder(id) }
                            // A page that adds nothing visible leaves this on screen.
                            .onChange(of: log.earlier) { model.loadOlder(id) }
                            .onChange(of: model.isConnected) { model.loadOlder(id) }
                    } else if log.items.isEmpty, outgoing.isEmpty, model.isConnected {
                        Text("Nothing said yet").foregroundStyle(Palette.muted).frame(maxWidth: .infinity).padding(.top, 60)
                    }
                    ForEach(log.items) { item in
                        ChatRow(item: item, result: log.results[item.id], isOver: session?.state != .working && session?.state != .needsYou).id(item.id)
                    }
                } else if model.isConnected {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                } else {
                    Text("This chat isn’t kept on this iPhone. It loads once your Mac is back.").font(.subheadline)
                        .foregroundStyle(Palette.muted).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 60)
                }
                ForEach(outgoing) { OutgoingRow(item: $0).transition(.move(edge: .bottom).combined(with: .opacity)) }
                if let session { SessionStatus(session: session) }
            }
            .animation(Motion.move, value: outgoing.map(\.id))
            .scrollTargetLayout()
            .frame(maxWidth: .infinity)
            .padding(16)
        }
        .scrollPosition($position, anchor: .bottom)
        .defaultScrollAnchor(.bottom)
        .scrollDismissesKeyboard(.interactively)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.containerSize.height >= $0.contentSize.height - 120 } action: { isAtEnd = $1 }
        // The first page starts at its end, once it has been laid out.
        .task(id: log == nil) {
            guard log != nil else { return }
            try? await Task.sleep(for: .milliseconds(50))
            position.scrollTo(edge: .bottom)
        }
        .onChange(of: log?.items.last?.id) { if isAtEnd { withAnimation { position.scrollTo(edge: .bottom) } } }
        .onChange(of: outgoing.count) { old, new in if new > old { withAnimation { position.scrollTo(edge: .bottom) } } }
        .overlay(alignment: .bottomTrailing) {
            if !isAtEnd, log != nil {
                Button { withAnimation { position.scrollTo(edge: .bottom) } } label: {
                    Image(systemName: "arrow.down").font(.body.weight(.semibold)).frame(width: 44, height: 44).background(Palette.menu, in: .circle)
                }
                .padding(12).accessibilityLabel("Go to the newest message")
            }
        }
        .safeAreaInset(edge: .top) { if !model.isConnected { ConnectionBanner().padding(.horizontal, 16) } }
        .safeAreaInset(edge: .bottom) { ChatFooter(id: id) }
        .screen()
        .navigationTitle(session?.name ?? "Chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 9) {
                    if let session { StateGem(state: session.state, isPaused: session.isPaused, size: 24, ground: Palette.panel) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(session?.name ?? "Chat").font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(session.map { [$0.stateText, $0.project].joined(separator: " · ") } ?? "This session has ended")
                            .font(.caption2).foregroundStyle(session.map { Palette.text(for: $0.state) } ?? Palette.muted).lineLimit(1)
                            .contentTransition(.opacity).animation(Motion.quick, value: session?.state)
                    }
                }
            }
            if let session {
                ToolbarItem(placement: .topBarTrailing) {
                    TimelineView(.periodic(from: .now, by: 1)) { SessionClock(session: session, now: $0.date, isSmall: true) }.padding(.horizontal, 6)
                }
            }
        }
        // Messages must not show through the name.
        .toolbarBackground(Palette.panel, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        .sensoryFeedback(trigger: session?.state) { old, new in
            switch new {
            case .done where old == .working: .success
            case .needsYou: .warning
            case .failed: .error
            default: nil
            }
        }
        .onAppear { model.openChat(id) }
        .onDisappear { model.closeChat(id) }
    }
}

private struct ChatRow: View {
    let item: ChatItem
    let result: ToolResult?
    /// The turn has ended, so a call without a result won't get one.
    let isOver: Bool

    var body: some View {
        switch item.content {
        case .user(let text, let author):
            VStack(alignment: .trailing, spacing: 4) {
                Bubble(text: text)
                if author == .inbox { Label("iPhone", systemImage: "iphone").font(.caption2).foregroundStyle(Palette.off) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        case .claude(let text):
            MarkdownView(text).font(.body).textSelection(.enabled)
        case .tool(let tool):
            ToolRow(tool: tool, result: result, isOver: isOver)
        case .note(let text):
            Text(text).font(.footnote).foregroundStyle(Palette.muted).frame(maxWidth: .infinity)
        }
    }
}

private struct Bubble: View {
    let text: String
    var body: some View {
        Text(text).textSelection(.enabled).padding(.horizontal, 14).padding(.vertical, 10)
            .background(Palette.menu, in: .rect(cornerRadii: .init(topLeading: 18, bottomLeading: 18, bottomTrailing: 5, topTrailing: 18))).padding(.leading, 44)
    }
}

/// One line that opens to the input and the output.
private struct ToolRow: View {
    let tool: ChatItem.Tool
    let result: ToolResult?
    let isOver: Bool
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.snappy(duration: 0.2)) { isOpen.toggle() } } label: {
                HStack(spacing: 8) {
                    mark.frame(width: 14)
                    Text(tool.name).fontWeight(.semibold)
                    Text(tool.title).foregroundStyle(Palette.muted).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(Palette.off).rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .font(.footnote).padding(.horizontal, 10).frame(minHeight: 38).background(Palette.card, in: .rect(cornerRadius: 10)).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(isOpen ? "Hides the details" : "Shows the details")
            if isOpen {
                if !tool.input.isEmpty { CodeBlock(text: tool.input, title: "Input", isDiff: ["Edit", "MultiEdit", "Write"].contains(tool.name)) }
                if let result { CodeBlock(text: result.text.isEmpty ? "(nothing)" : result.text, title: result.isError ? "Error" : "Output") }
            }
        }
    }

    @ViewBuilder
    private var mark: some View {
        if let result {
            Glyph(result.isError ? "ui/warning" : "ui/check", size: 13).foregroundStyle(result.isError ? Palette.failed : Palette.muted)
        } else if isOver {
            Circle().fill(Palette.off).frame(width: 5, height: 5)
        } else {
            ProgressView().controlSize(.mini)
        }
    }
}

private struct OutgoingRow: View {
    @Environment(PhoneModel.self) private var model
    let item: Outgoing

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Bubble(text: item.message.text).opacity(item.status == .sending ? 0.6 : 1)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(label.title).fontWeight(.semibold).contentTransition(.opacity).animation(Motion.quick, value: label.title).foregroundStyle(label.isBad ? Palette.failedFill : Palette.muted)
                if let detail = label.detail { Text(detail).foregroundStyle(Palette.muted) }
            }
            .font(.caption).multilineTextAlignment(.trailing).accessibilityElement(children: .combine)
            if case .known(let status) = item.status {
                HStack(spacing: 18) {
                    if !status.mayHaveArrived {
                        Button("Send again") { model.retry(item) }.disabled(model.obstacle(item.message.sessionID) != nil)
                        Button("Edit") { model.edit(item) }
                    } else if label.isBad {
                        Button("Copy text") { UIPasteboard.general.string = item.message.text }
                        Button("Dismiss") { model.discard(item) }
                    }
                }
                .font(.footnote.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var label: (title: String, detail: String?, isBad: Bool) {
        switch item.status {
        case .sending: model.isConnected ? ("Sending", nil, false) : ("Connection lost", "Checking whether it arrived once your Mac is back.", false)
        case .known(.sent): ("Sent", nil, false)
        case .known(.received): ("Received", nil, false)
        case .known(.held(let why)): ("Held", why, true)
        case .known(.refused(let why)): ("Refused", why, true)
        case .known(.failed(let why)): ("Not sent", why, true)
        }
    }
}

/// What Claude is doing, under the last message.
private struct SessionStatus: View {
    let session: LinkSession
    var body: some View {
        switch session.state {
        case .working, .waiting:
            HStack(spacing: 10) {
                StateGem(state: session.state, size: 22)
                Text(session.stateText).font(.subheadline.weight(.medium)).shimmer(session.state == .working)
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    let text = Format.duration(time.date.timeIntervalSince(session.workingSince ?? session.updatedAt))
                    Text(text).font(.subheadline).foregroundStyle(Palette.muted).monospacedDigit().contentTransition(.numericText()).animation(Motion.quick, value: text)
                }
            }
            .padding(.vertical, 4).transition(.opacity)
        case .failed:
            Text(session.isPaused ? "Paused by a limit" : session.failure ?? "Failed").font(.footnote).foregroundStyle(Palette.failedFill)
        default: EmptyView()
        }
    }
}

/// What Claude waits for, or the message box.
private struct ChatFooter: View {
    @Environment(PhoneModel.self) private var model
    let id: String

    var body: some View {
        VStack(spacing: 10) {
            if let ask = model.state?.asks.first(where: { $0.sessionID == id }) {
                AskCard(ask: ask).id(ask.id)
            } else if let question = model.state?.questions.first(where: { $0.sessionID == id }) {
                QuestionCard(question: question).id(question.id)
            } else if model.isConnected, model.session(id)?.state == .needsYou {
                WaitingOnMac(id: id)
            }
            Composer(id: id)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Palette.footer.ignoresSafeArea())
        .overlay(alignment: .top) { Palette.line.frame(height: 1) }
    }
}

/// Something only the Mac can answer. Shows the question if there is one.
private struct WaitingOnMac: View {
    @Environment(PhoneModel.self) private var model
    let id: String

    private var question: String? {
        guard let log = model.chats[id] else { return nil }
        for item in log.items.reversed() {
            guard case .tool(let tool) = item.content, log.results[item.id] == nil else { continue }
            return ["AskUserQuestion", "ExitPlanMode"].contains(tool.name) ? tool.input : nil
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Glyph("still/needs-you", size: 18).foregroundStyle(Palette.accentText)
                Text("Answer on your Mac").font(.subheadline.weight(.semibold))
            }
            if let question {
                ScrollView { MarkdownView(question).font(.subheadline) }.frame(maxHeight: 200).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Claude is waiting for something that can’t be answered from here.").font(.footnote).foregroundStyle(Palette.muted)
            }
        }
        .card(Palette.raised, padding: 12)
    }
}

private struct Composer: View {
    @Environment(PhoneModel.self) private var model
    let id: String
    @State private var dictation = Dictation()
    /// What was there before talking; speech is added to it.
    @State private var before = ""
    @FocusState private var isTyping: Bool
    @State private var sent = 0

    private var draft: Binding<String> { Binding(get: { model.drafts[id] ?? "" }, set: { model.drafts[id] = $0 }) }
    private var isCommand: Bool { PhoneModel.isCommand(draft.wrappedValue) }
    private var isEmpty: Bool { draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let note = dictation.problem ?? model.obstacle(id) ?? (isCommand ? "Commands like this only run when typed on your Mac." : nil) {
                Text(note).font(.caption).foregroundStyle(Palette.muted).padding(.horizontal, 4)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(dictation.isListening ? "Listening…" : "Message Claude", text: draft, axis: .vertical)
                    .lineLimit(1...8).focused($isTyping)
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background(Palette.field, in: .rect(cornerRadius: 22))
                    .overlay { if dictation.isListening { RoundedRectangle(cornerRadius: 22).strokeBorder(Palette.accentText) } }
                round(dictation.isListening ? "stop.fill" : "mic", dictation.isListening ? "Stop listening" : "Talk", isOn: dictation.isListening) {
                    if dictation.isListening { dictation.stop() } else { talk() }
                }
                round("arrow.up", "Send", isOn: true) {
                    sent += 1
                    dictation.stop()
                    model.sendDraft(to: id)
                }
                .disabled(isEmpty || isCommand || model.obstacle(id) != nil)
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: sent)
        .sensoryFeedback(.selection, trigger: dictation.isListening)
        .onDisappear { dictation.stop() }
    }

    private func talk() {
        isTyping = false
        model.speaker.stop()
        before = draft.wrappedValue
        Task {
            await dictation.start { heard in
                draft.wrappedValue = before.isEmpty || heard.isEmpty ? before + heard : before + " " + heard
            }
        }
    }

    private func round(_ symbol: String, _ label: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.semibold)).contentTransition(.symbolEffect(.replace)).frame(width: 44, height: 44)
        }
        .buttonStyle(RoundStyle(isOn: isOn)).accessibilityLabel(label)
    }

    private struct RoundStyle: ButtonStyle {
        let isOn: Bool
        @Environment(\.isEnabled) private var isEnabled
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(isOn && isEnabled ? Palette.onAccent : Palette.muted)
                .background(isOn && isEnabled ? Palette.accent : Palette.field, in: .circle)
                .scaleEffect(configuration.isPressed ? 0.88 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
                .animation(Motion.quick, value: isEnabled)
        }
    }
}
