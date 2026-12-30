import SwiftUI

/// How many tokens were used, when, and on what. With "Show cost" on, also what
/// they cost at API prices.
struct UsageView: View {
    let context: AppContext
    @State private var range: UsageRange

    init(context: AppContext, range: UsageRange = .day) {
        self.context = context
        _range = State(initialValue: range)
    }

    private var usage: any UsageSource { context.services.usage }

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(onBack: { context.route = .sessions }) {
                SegmentedPicker(options: [(.day, "Day"), (.week, "Week"), (.month, "Month")], selection: $range)
            }
            // Scrolls only on a display too low to hold it.
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }.scrollBounceBehavior(.basedOnSize)
            }
        }
        // Ends when the screen goes away.
        .task { await (context.services.data as? DataService)?.followList() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Metrics.space18) {
            if let report = usage.report(range) {
                UsageSummary(report: report)
                UsageBars(report: report)
                HStack(alignment: .top, spacing: Metrics.space18) {
                    UsageShares(title: "Projects", shares: report.projects)
                    UsageShares(title: "Models", shares: report.models)
                }
                UsageCalendar(days: report.days)
            } else {
                StateCard(icon: .noSessions, title: "No usage yet",
                          message: "It appears after Claude’s next reply, or import what you used before.")
            }
            limits
            UsageImportCard(usage: usage)
        }
        .padding(EdgeInsets(top: 4, leading: 16, bottom: 16, trailing: 16))
    }

    private var limits: some View {
        let limits = context.services.data.limits
        return VStack(alignment: .leading, spacing: Metrics.space8) {
            HStack(spacing: Metrics.space8) {
                if let limit = limits?.fiveHour { LimitCard(title: "5 hour limit", limit: limit) }
                if let limit = limits?.weekly { LimitCard(title: "Weekly limit", limit: limit) }
            }
            if limits?.fiveHour == nil, limits?.weekly == nil {
                Text("Limits show after Claude reports them, on plans that have them.")
                    .font(Typography.small).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct UsageSummary: View {
    let report: UsageReport

    private var title: String {
        switch report.range {
        case .day: "Today"
        case .week: "This week"
        case .month: (report.bars.last?.start ?? Date()).formatted(.dateTime.month(.wide))
        }
    }

    private var showCost: Bool { Preferences.shared.showCost }

    private var before: String {
        switch report.range {
        case .day: "yesterday"
        case .week: "last week"
        case .month: "last month"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space4) {
            Text(title).font(Typography.small).foregroundStyle(Palette.muted)
            HStack(alignment: .firstTextBaseline, spacing: Metrics.space6) {
                Text(TokenCount.short(report.tokens))
                    .font(Typography.largeAmount).tracking(-1).monospacedDigit()
                    .counts(Double(report.tokens))
                    .foregroundStyle(Palette.text)
                Text("tokens").font(Typography.body).foregroundStyle(Palette.muted)
            }
            .help("Everything Claude read and wrote, including what it read from its cache")
            HStack(spacing: Metrics.space6) {
                if let change = report.change {
                    let percent = Int((change * 100).rounded())
                    Text(percent == 0 ? "Same as \(before)" : "\(percent > 0 ? "↑" : "↓") \(abs(percent))% from \(before)")
                        .foregroundStyle(percent > 0 ? Palette.accentText : Palette.text)
                        .accessibilityLabel(percent == 0 ? "Same as \(before)" : "\(abs(percent)) percent \(percent > 0 ? "more" : "less") than \(before)")
                }
                if showCost {
                    if report.change != nil { Text("·").accessibilityHidden(true) }
                    Text("\(Format.cost(report.costUSD)) API cost")
                        .help("Your tokens at Claude’s API prices. It is not your bill.")
                }
            }
            .font(Typography.secondary).monospacedDigit().foregroundStyle(Palette.muted)
            if showCost, !report.unpricedModels.isEmpty {
                Text("Not in the cost, because the price is unknown: \(report.unpricedModels.joined(separator: ", ")).")
                    .font(Typography.small).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The last few periods. The amount above a bar shows for the current one, or
/// for the one under the pointer.
private struct UsageBars: View {
    let report: UsageReport
    @State private var hovered: Date?
    /// Bars grow from the axis when the screen opens.
    @State private var isShown = false
    private static let height: CGFloat = 60

    var body: some View {
        let most = report.bars.map(\.tokens).max() ?? 0
        HStack(alignment: .bottom, spacing: Metrics.space10) {
            ForEach(report.bars) { bar in
                let isCurrent = bar.id == report.bars.last?.id
                let isNamed = hovered == bar.id || (hovered == nil && isCurrent)
                let part = most > 0 ? Double(bar.tokens) / Double(most) : 0
                VStack(spacing: Metrics.space6) {
                    ZStack(alignment: .bottom) {
                        Color.clear
                        VStack(spacing: Metrics.space4) {
                            Text(TokenCount.short(bar.tokens))
                                .foregroundStyle(Palette.text).monospacedDigit().fixedSize()
                                .opacity(isNamed ? 1 : 0)
                                .frame(width: 1)
                            UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                                .fill(isCurrent ? Palette.accent : hovered == bar.id ? Palette.heat[3] : Palette.heat[1])
                                // A period without use keeps a sliver, so the axis stays readable.
                                .frame(height: isShown ? max(Self.height * part, 2) : 2)
                        }
                    }
                    .frame(height: Self.height + 20)
                    Text(label(bar.start)).foregroundStyle(isNamed ? Palette.text : Palette.muted)
                }
                .font(Typography.small)
                .frame(maxWidth: .infinity)
                .contentShape(.rect)
                .onHover { inside in
                    if inside { hovered = bar.id } else if hovered == bar.id { hovered = nil }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(label(bar.start)), \(TokenCount.short(bar.tokens)) tokens")
            }
        }
        .motion(.easeOut(duration: 0.3), value: isShown)
        .motion(value: report)
        .motion(.easeOut(duration: 0.15), value: hovered)
        .onAppear { isShown = true }
    }

    private func label(_ start: Date) -> String {
        switch report.range {
        case .day: start.formatted(.dateTime.weekday(.abbreviated))
        case .week: start.formatted(.dateTime.day().month(.abbreviated))
        case .month: start.formatted(.dateTime.month(.abbreviated))
        }
    }
}

/// Where the tokens went, most first.
private struct UsageShares: View {
    let title: String
    let shares: [UsageReport.Share]

    var body: some View {
        let total = shares.reduce(0) { $0 + $1.tokens }
        VStack(alignment: .leading, spacing: Metrics.space8) {
            Text(title).font(Typography.section).foregroundStyle(Palette.text)
                .accessibilityAddTraits(.isHeader)
            if shares.isEmpty {
                Text("Nothing used in this period.").font(Typography.small).foregroundStyle(Palette.muted)
            }
            ForEach(shares) { share in
                let percent = total > 0 ? Double(share.tokens) / Double(total) * 100 : nil
                VStack(spacing: Metrics.space4) {
                    HStack(spacing: Metrics.space8) {
                        Text(verbatim: share.name).lineLimit(1).truncationMode(.middle).help(share.name)
                        Spacer(minLength: 0)
                        if Preferences.shared.showCost {
                            Text(share.costUSD == nil ? "No price" : Format.cost(share.costUSD)).foregroundStyle(Palette.muted).fixedSize()
                        }
                        Text(TokenCount.short(share.tokens)).fixedSize()
                    }
                    .font(Typography.small).monospacedDigit().foregroundStyle(Palette.text)
                    if percent != nil { Meter(percent: percent, fill: Palette.accent, height: 3) }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Twenty weeks, a column each, Monday at the top.
struct UsageCalendar: View {
    /// From a Monday, so each seven are one column.
    let days: [UsageReport.Bar]
    @State private var hovered: Date?

    private static let cell: CGFloat = 11
    private static let gap: CGFloat = 3
    private static let labels: CGFloat = 28

    private var weeks: [ArraySlice<UsageReport.Bar>] {
        stride(from: 0, to: days.count, by: 7).map { days[$0..<min($0 + 7, days.count)] }
    }

    var body: some View {
        let step = Self.step(days.map(\.tokens))
        VStack(alignment: .leading, spacing: Metrics.space8) {
            Text("Calendar").font(Typography.section).foregroundStyle(Palette.text)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .bottom, spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                weekdays
                HStack(alignment: .top, spacing: Self.gap) {
                    ForEach(Array(weeks.enumerated()), id: \.offset) { index, week in
                        VStack(spacing: Self.gap) {
                            Text(month(index) ?? " ").font(Typography.badge).foregroundStyle(Palette.muted)
                                .fixedSize().frame(width: Self.cell, height: 14, alignment: .leading)
                            ForEach(week) { day in square(day, step: step) }
                        }
                    }
                }
            }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(summary)
                Spacer(minLength: Metrics.space8)
                VStack(alignment: .trailing, spacing: 0) {
                    // The day under the pointer, today otherwise.
                    if let day = days.first(where: { $0.id == hovered }) ?? days.last { readout(day) }
                    Spacer(minLength: 0)
                    legend(step)
                }
                .frame(height: 7 * (Self.cell + Self.gap) - Self.gap)
            }
        }
    }

    private func square(_ day: UsageReport.Bar, step: Int) -> some View {
        let isToday = day.id == days.last?.id
        return RoundedRectangle(cornerRadius: 2.5)
            .fill(Palette.heat[Self.level(day, step: step)])
            .overlay {
                if isToday || hovered == day.id {
                    RoundedRectangle(cornerRadius: 2.5).strokeBorder(Palette.text.opacity(isToday ? 1 : 0.6), lineWidth: isToday ? 1.5 : 1)
                }
            }
            .frame(width: Self.cell, height: Self.cell)
            // The gap belongs to the square, so the readout doesn't flicker.
            .padding(Self.gap / 2)
            .contentShape(.rect)
            .onHover { inside in
                if inside { hovered = day.id } else if hovered == day.id { hovered = nil }
            }
            .padding(-Self.gap / 2)
    }

    private var weekdays: some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            Color.clear.frame(width: Self.labels, height: 14)
            ForEach(Array(days.prefix(7).enumerated()), id: \.offset) { index, day in
                Text(index % 2 == 0 ? day.start.formatted(.dateTime.weekday(.abbreviated)) : " ")
                    .font(Typography.badge).foregroundStyle(Palette.muted)
                    .frame(width: Self.labels, height: Self.cell, alignment: .leading)
            }
        }
    }

    private func readout(_ day: UsageReport.Bar) -> some View {
        VStack(alignment: .trailing, spacing: Metrics.space2) {
            Text(day.id == days.last?.id ? "Today" : day.start.formatted(.dateTime.day().month(.abbreviated)))
            Text(TokenCount.short(day.tokens)).font(Typography.section).foregroundStyle(Palette.text)
            if Preferences.shared.showCost {
                Text(day.costUSD == nil && day.tokens > 0 ? "No price" : Format.cost(day.costUSD ?? 0))
            }
        }
        .font(Typography.small).monospacedDigit().foregroundStyle(Palette.muted).lineLimit(1).fixedSize()
    }

    private func legend(_ step: Int) -> some View {
        VStack(alignment: .trailing, spacing: Metrics.space4) {
            HStack(spacing: 2) {
                ForEach(Palette.heat.indices, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 2).fill(Palette.heat[level]).frame(width: 8, height: 8)
                        .help(Self.range(level, step: step))
                }
            }
            Text("\(TokenCount.short(step * 3))+")
        }
        .font(Typography.badge).foregroundStyle(Palette.muted)
        .accessibilityHidden(true)
    }

    // MARK: - Steps

    /// The width of one colour, a round number picked so that an ordinary busy
    /// day reaches the last one. The very busiest days don't count, or a single
    /// one would leave the rest pale.
    static func step(_ tokens: [Int]) -> Int {
        let used = tokens.filter { $0 > 0 }.sorted()
        guard !used.isEmpty else { return 1000 }
        let busy = used[Int(Double(used.count - 1) * 0.85)]
        var unit = 1000
        while true {
            if let size = [unit, unit * 2, unit * 5].first(where: { $0 * 3 >= busy }) { return size }
            unit *= 10
        }
    }

    static func level(_ day: UsageReport.Bar, step: Int) -> Int {
        min((day.tokens + step - 1) / step, 4)
    }

    private static func range(_ level: Int, step: Int) -> String {
        switch level {
        case 0: "Nothing"
        case 4: "Over \(TokenCount.short(step * 3)) tokens"
        default: "Up to \(TokenCount.short(step * level)) tokens"
        }
    }

    /// Named above the first week that starts in it, with room for the name.
    private func month(_ week: Int) -> String? {
        let calendar = UsagePeriod.calendar(), weeks = weeks
        guard let start = weeks[week].first?.start else { return nil }
        if week > 0, let last = weeks[week - 1].first?.start,
           calendar.component(.month, from: start) == calendar.component(.month, from: last) { return nil }
        if week == 0, weeks.count > 1, let next = weeks[1].first?.start,
           calendar.component(.month, from: start) != calendar.component(.month, from: next) { return nil }
        return start.formatted(.dateTime.month(.abbreviated))
    }

    private var summary: String {
        guard let top = days.filter({ $0.tokens > 0 }).max(by: { $0.tokens < $1.tokens }) else {
            return "Tokens per day, nothing used yet"
        }
        return "Tokens per day. The most was \(TokenCount.short(top.tokens)) on \(top.start.formatted(date: .long, time: .omitted))"
    }
}

private struct LimitCard: View {
    let title: String
    let limit: RateLimit

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(Typography.small).foregroundStyle(Palette.muted)
                Spacer(minLength: 0)
                Text(Format.percent(limit.usedPercent)).counts(limit.usedPercent)
                    .font(Typography.elapsed).monospacedDigit()
                    .foregroundStyle(isFull ? Palette.failed : isNear ? Palette.warning : isOld ? Palette.muted : Palette.text)
            }
            Meter(percent: limit.usedPercent,
                  fill: isFull ? Palette.failedFill : isNear ? Palette.warning : isOld ? Palette.off : Palette.fill)
            Text([limit.resetsAt.map { "Resets \(Format.time($0))" } ?? "Reset time unknown", limit.age()]
                .compactMap(\.self).joined(separator: " · "))
                .font(Typography.small).foregroundStyle(Palette.muted).lineLimit(1)
        }
        .cardSurface()
        .accessibilityElement(children: .combine)
    }

    private var isFull: Bool { limit.usedPercent >= 100 }
    private var isNear: Bool { limit.usedPercent >= Limits.nearPercent }
    private var isOld: Bool { limit.age() != nil }
}

/// The offer to read old transcripts once. Gone when it has been done.
private struct UsageImportCard: View {
    let usage: any UsageSource

    var body: some View {
        switch usage.importState {
        case .finished:
            EmptyView()
        case .notStarted:
            card("Import past usage", "Reads the transcripts already on this Mac. Nothing leaves it.") {
                Button("Import") { usage.startImport() }.buttonStyle(.app)
            }
        case .running(let progress):
            VStack(alignment: .leading, spacing: Metrics.space8) {
                HStack {
                    Text("Importing past usage").font(Typography.body).foregroundStyle(Palette.text)
                    Spacer()
                    Text(Format.percent(progress * 100)).font(Typography.small).monospacedDigit().foregroundStyle(Palette.muted)
                    Button("Cancel") { usage.cancelImport() }.buttonStyle(.app(.ghost))
                }
                Meter(percent: progress * 100)
            }
            .cardSurface()
        case .failed(let reason):
            card("Past usage was not imported", reason) {
                Button("Try again") { usage.startImport() }.buttonStyle(.app)
            }
        }
    }

    private func card(_ title: String, _ message: String, @ViewBuilder button: () -> some View) -> some View {
        HStack(spacing: Metrics.space12) {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                Text(title).font(Typography.body).foregroundStyle(Palette.text)
                Text(message).font(Typography.small).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            button()
        }
        .cardSurface()
    }
}
