import SwiftUI
import WatchLink

struct UsageView: View {
    @Environment(PhoneModel.self) private var model
    @State private var range = LinkRange.day

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                ConnectionBanner()
                RangePicker(range: $range)
                if let usage = model.usage[range] {
                    figures(usage)
                } else if model.askedUsage.contains(range) {
                    Message(icon: "ui/usage", title: "No usage recorded yet", text: "Your Mac adds it up as Claude works.")
                } else if model.isConnected {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                } else {
                    Message(icon: "ui/usage", title: "Usage isn’t known right now", text: "It comes from your Mac, which isn’t connected.")
                }
                limits
            }
            .padding(18)
            .animation(Motion.move, value: range)
        }
        .scrollIndicators(.never)
        .screen().navigationTitle("Usage").navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: range)
        .task(id: "\(range) \(model.isConnected)") {
            while !Task.isCancelled, model.isConnected {
                model.loadUsage(range)
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private var limits: some View {
        HStack(spacing: 10) {
            LimitRow(title: "5 hour limit", limit: model.state?.limits?.fiveHour, isReached: model.state?.limits?.reached == .fiveHour)
            LimitRow(title: "Weekly limit", limit: model.state?.limits?.weekly, isReached: model.state?.limits?.reached == .weekly)
        }
    }

    private var before: String { range == .day ? "yesterday" : range == .week ? "last week" : "last month" }

    @ViewBuilder
    private func figures(_ usage: LinkUsage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(range == .day ? "Today" : range == .week ? "This week" : "This month").font(.subheadline).foregroundStyle(Palette.muted)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(TokenCount.short(usage.tokens)).font(.system(size: 52, weight: .bold)).counts(Double(usage.tokens))
                Text("tokens").font(.title3).foregroundStyle(Palette.muted)
            }
            HStack(spacing: 7) {
                if let change = usage.change {
                    Text("\(change >= 0 ? "↑" : "↓") \(Int((abs(change) * 100).rounded()))% from \(before)").foregroundStyle(change >= 0 ? Palette.accentText : Palette.muted)
                }
                if usage.change != nil, usage.costUSD != nil { Text("·").foregroundStyle(Palette.off) }
                if let cost = usage.costUSD { Text("\(Format.cost(cost)) API cost").foregroundStyle(Palette.muted) }
            }
            .font(.subheadline)
            if !usage.unpricedModels.isEmpty {
                Text("Without \(usage.unpricedModels.formatted()), which has no known price").font(.caption).foregroundStyle(Palette.off)
            }
        }
        .monospacedDigit()
        UsageBars(bars: usage.bars, range: range).id(range)
        shares("Projects", usage.projects, total: usage.tokens)
        shares("Models", usage.models, total: usage.tokens)
        UsageCalendar(days: usage.days)
    }

    @ViewBuilder
    private func shares(_ title: String, _ list: [LinkUsage.Share], total: Int) -> some View {
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 13) {
                Text(title).font(.subheadline.weight(.semibold))
                ForEach(list) { share in
                    VStack(spacing: 7) {
                        HStack(spacing: 12) {
                            Text(share.name).lineLimit(1)
                            Spacer()
                            if let cost = share.costUSD { Text(Format.cost(cost)).foregroundStyle(Palette.muted) }
                            Text(TokenCount.short(share.tokens)).fontWeight(.semibold)
                        }
                        .font(.subheadline).monospacedDigit()
                        Bar(percent: total > 0 ? Double(share.tokens) / Double(total) * 100 : nil, fill: Palette.accent)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// Day, week or month, with the pill sliding over.
private struct RangePicker: View {
    @Binding var range: LinkRange
    @Namespace private var pill
    var body: some View {
        HStack(spacing: 0) {
            ForEach(LinkRange.allCases, id: \.self) { item in
                Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { range = item } } label: {
                    Text(item.rawValue.capitalized).font(.subheadline.weight(.medium)).foregroundStyle(item == range ? Palette.text : Palette.muted)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background { if item == range { RoundedRectangle(cornerRadius: 9).fill(Palette.track).matchedGeometryEffect(id: "pill", in: pill) } }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityAddTraits(item == range ? .isSelected : [])
            }
        }
        .padding(3).background(Palette.card, in: .rect(cornerRadius: 12))
    }
}

private struct LimitRow: View {
    let title: String
    let limit: LinkLimit?
    let isReached: Bool

    private var percent: Double? { isReached ? max(limit?.usedPercent ?? 100, 100) : limit?.usedPercent }
    private var color: Color { isReached ? Palette.failedFill : (percent ?? 0) >= 90 ? Palette.warning : Palette.fill }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.footnote).foregroundStyle(Palette.muted)
            Text(percent == nil ? "Not known" : Format.percent(percent)).font(percent == nil ? .headline : .title2.weight(.bold)).monospacedDigit()
                .foregroundStyle(percent == nil ? Palette.muted : color == Palette.fill ? Palette.text : color).counts(percent ?? 0)
            Bar(percent: percent, fill: color)
            if let note { Text(note).font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true) }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top).card()
        .accessibilityElement(children: .combine)
    }

    private var note: String? {
        guard let limit else { return "Not reported yet" }
        let age = limit.seenAt.map { Date().timeIntervalSince($0) }.flatMap { $0 > 900 ? "as of \(Format.ago($0))" : nil }
        return [limit.resetsAt.map { "Resets \(Format.time($0))" }, age].compactMap(\.self).joined(separator: ", ")
    }
}

private struct UsageBars: View {
    let bars: [LinkUsage.Bar]
    let range: LinkRange
    @State private var isIn = false
    @State private var chosen: Date?

    var body: some View {
        let most = max(bars.map(\.tokens).max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(bars) { bar in
                VStack(spacing: 5) {
                    let isChosen = bar.start == (chosen ?? bars.last?.start)
                    Text(TokenCount.short(bar.tokens)).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).opacity(isChosen ? 1 : 0)
                    UnevenRoundedRectangle(topLeadingRadius: 7, bottomLeadingRadius: 2, bottomTrailingRadius: 2, topTrailingRadius: 7)
                        .fill(isChosen ? Palette.accent : Palette.heat[1])
                        .frame(height: isIn ? max(4, 120 * CGFloat(bar.tokens) / CGFloat(most)) : 4)
                    Text(label(bar.start)).font(.caption).foregroundStyle(isChosen ? Palette.text : Palette.muted).lineLimit(1)
                }
                .frame(maxWidth: .infinity).contentShape(.rect)
                .onTapGesture { withAnimation(Motion.quick) { chosen = bar.start } }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(height: 166, alignment: .bottom)
        .sensoryFeedback(.selection, trigger: chosen)
        .onAppear { withAnimation(.spring(response: 0.6, dampingFraction: 0.75).delay(0.05)) { isIn = true } }
    }

    private func label(_ date: Date) -> String {
        switch range {
        case .day: date.formatted(.dateTime.weekday(.abbreviated))
        case .week: date.formatted(.dateTime.month(.defaultDigits).day())
        case .month: date.formatted(.dateTime.month(.abbreviated))
        }
    }
}

/// One square per day, a column per week. Tap one for its figures.
private struct UsageCalendar: View {
    let days: [LinkUsage.Bar]
    @State private var chosen: Date?

    private var weeks: [[LinkUsage.Bar]] { stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<min($0 + 7, days.count)]) } }

    var body: some View {
        let most = days.map(\.tokens).max() ?? 0
        let shown = days.first { $0.start == chosen } ?? days.last
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Calendar").font(.subheadline.weight(.semibold))
                Spacer()
                if let shown {
                    Text("\(shown.start.formatted(.dateTime.month(.abbreviated).day())) · \(TokenCount.short(shown.tokens)) tokens")
                        .font(.footnote).monospacedDigit().foregroundStyle(Palette.muted)
                }
            }
            HStack(alignment: .top, spacing: 3) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                    VStack(spacing: 3) {
                        ForEach(week) { day in
                            RoundedRectangle(cornerRadius: 3).fill(Palette.heat[level(day.tokens, most)])
                                .aspectRatio(1, contentMode: .fit)
                                .overlay { if day.start == chosen { RoundedRectangle(cornerRadius: 3).strokeBorder(Palette.text) } }
                                .onTapGesture { withAnimation(Motion.quick) { chosen = day.start } }
                                .accessibilityElement()
                                .accessibilityLabel("\(day.start.formatted(date: .abbreviated, time: .omitted)), \(TokenCount.short(day.tokens)) tokens")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func level(_ tokens: Int, _ most: Int) -> Int {
        tokens == 0 || most == 0 ? 0 : min(4, 1 + Int(Double(tokens) / Double(most) * 3.999))
    }
}
