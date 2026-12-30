import AppKit
import SwiftUI
import XCTest
@testable import ClaudeWatch

/// `make previews` draws screens to build/previews, to hold beside the frames
/// in design/frames. Skipped in a normal test run.
@MainActor
final class RenderPreviewTests: XCTestCase {
    private func folder() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["CW_PREVIEWS"] else { throw XCTSkip("run make previews") }
        return URL(filePath: path)
    }

    func testPanel() throws {
        let full = Fixture.context(Fixture.sessions, limits: Fixture.limits, metrics: Fixture.metrics, cost: 7.42,
                                   asks: Fixture.asks)
        try draw(PanelView(context: full), "panel")
        Preferences.shared.showCost = false
        defer { Preferences.shared.showCost = true }
        try draw(PanelView(context: full), "panel-no-cost")
        Preferences.shared.showCost = true
        var waiting = Fixture.session("w", .waiting, name: "A chat with a very long name that has to be cut off somewhere sensible",
                                      project: "claudecode_indicator", branch: "feature/a-long-branch-name", terminal: "VS Code")
        waiting.backgroundTasks = 2
        let quiet = [Fixture.session("q", .working, terminal: "VS Code"), waiting, Fixture.session("s", .scheduled, name: "Nightly check"),
                     Fixture.session("d", .done, name: "Write the README", seconds: 182), Fixture.session("i", .idle, name: "Old chat", seconds: 9000)]
        try draw(PanelView(context: Fixture.context(quiet, limits: Fixture.limits,
                                                    metrics: ["q": Fixture.metrics["c"]!, "w": Fixture.metrics["d"]!])), "panel-groups")
        try draw(PanelView(context: Fixture.context(Fixture.sessions)), "panel-no-data")
        var near = Fixture.limits
        near.fiveHour?.usedPercent = 92
        try draw(PanelView(context: Fixture.context(Array(Fixture.sessions.dropFirst(2)), limits: near, metrics: Fixture.metrics, cost: 7.42)), "panel-near-limit")
        try draw(PanelView(context: Fixture.context(Fixture.sessions + Fixture.sessions.map {
            var copy = $0; copy = Fixture.session($0.id + "2", .working, name: $0.displayName); return copy
        }, limits: Fixture.limits)), "panel-scrolling")
    }

    func testCompactPanel() throws {
        Preferences.shared.rowSize = .compact
        defer { Preferences.shared.rowSize = .comfortable }
        try draw(PanelView(context: Fixture.context(Fixture.sessions, limits: Fixture.limits, metrics: Fixture.metrics, cost: 7.42,
                                                    asks: Fixture.asks)), "compact-panel")
        var waiting = Fixture.session("w", .waiting, name: "A chat with a very long name that has to be cut off somewhere sensible",
                                      project: "claudecode_indicator", branch: "feature/a-long-branch-name", terminal: "VS Code")
        waiting.backgroundTasks = 2
        var bypass = Fixture.session("d", .working, name: "Runs without asking", project: "claudecode_indicator", branch: "feature/a-long-branch-name")
        bypass.permissionMode = "bypassPermissions"
        let mixed = [Fixture.session("f", .failed, name: "Generate client"), bypass, waiting, Fixture.session("s", .scheduled, name: "Nightly check"),
                     Fixture.session("e", .done, name: "A finished chat with a very long name that has to be cut off", project: "scratch", seconds: 182),
                     Fixture.session("i", .idle, name: "Old chat", seconds: 9000)]
        var near = Fixture.limits
        near.fiveHour?.usedPercent = 92
        var metrics = Fixture.metrics
        metrics["w"] = metrics["d"]
        try draw(PanelView(context: Fixture.context(mixed, limits: near, metrics: metrics, cost: 7.42)), "compact-groups")
        try draw(PanelView(context: Fixture.context(Fixture.sessions)), "compact-no-data")
        var full = Fixture.limitsReached
        full.weekly?.usedPercent = 100
        full.weekly?.resetsAt = Fixture.now.addingTimeInterval(6.9 * 86_400)
        try draw(PanelView(context: Fixture.context(Fixture.sessions, limits: full, cost: 1231.42)), "footer-widest")
        Preferences.shared.rowSize = .comfortable
        try draw(PanelView(context: Fixture.context(Fixture.sessions, limits: full, cost: 1231.42)), "footer-widest-comfortable")
    }

    func testStates() throws {
        let failed = Fixture.session("f", .failed, name: "Generate client", project: "infra", seconds: 60, error: "server_error")
        try draw(PanelView(context: Fixture.context([failed], limits: Fixture.limits, cost: 7.42)), "state-failed")
        try draw(PanelView(context: Fixture.context([], limits: Fixture.limits, cost: 7.42)), "state-empty")
        try draw(PanelView(context: Fixture.context([], isLoaded: false)), "state-loading")
        try draw(PanelView(context: Fixture.context([], isUnreadable: true)), "state-error")
        try draw(PanelView(context: Fixture.context([Fixture.session("p", .failed, name: "Refactor", error: "rate_limit")],
                                                    limits: Fixture.limitsReached, cost: 7.42)), "state-limit")
    }

    /// Frames 02 and 05, with the frames' own figures.
    func testDataScreens() throws {
        let now = Fixture.now, calendar = UsagePeriod.calendar()
        func bars(_ period: UsagePeriod, _ costs: [Double?]) -> [UsageReport.Bar] {
            zip(period.periods(endingAt: now, calendar: calendar), costs).map { .init(start: $0.start, costUSD: $1, tokens: Int(($1 ?? 0) * 420_000)) }
        }
        let days = UsagePeriod.heatmapDays(endingAt: now, calendar: calendar).enumerated().map {
            UsageReport.Bar(start: $1.start, costUSD: Double(($0 * 73 + $0 / 7 * 41) % 97) / ($0 % 7 > 4 ? 20 : 6), tokens: (($0 * 73 + $0 / 7 * 41) % 97) * ($0 % 7 > 4 ? 20_000 : 70_000))
        }
        let usage = PreviewUsage([
            .day: .init(range: .day, costUSD: 7.42, tokens: 3_100_000, bars: bars(.day, [4, 9, 12, 6, 14, 3, 7.42]), days: days,
                        projects: [.init(id: "1", name: "api", tokens: 1730400, costUSD: 4.12), .init(id: "2", name: "webapp", tokens: 940800, costUSD: 2.24),
                                   .init(id: "3", name: "infra", tokens: 382200, costUSD: 0.91), .init(id: "4", name: "scratch", tokens: 63000, costUSD: 0.15)],
                        models: [.init(id: "a", name: "Opus 5.6", tokens: 2_300_000, costUSD: 6), .init(id: "b", name: "Sonnet 5.6", tokens: 800_000, costUSD: 1.42)]),
            .month: .init(range: .month, costUSD: 214.6, unpricedModels: ["Next 9"], tokens: 91_400_000,
                          bars: bars(.month, [96, 0, 182, 0.42, 1231, 215]), days: days, projects: [],
                          models: [.init(id: "a", name: "Opus 5.6", tokens: 61403999, costUSD: 146.2), .init(id: "b", name: "Next 9", tokens: 900000, costUSD: nil)]),
        ])
        func context(_ usage: any UsageSource, limits: Limits?, metrics: [String: SessionMetrics]) -> AppContext {
            let base = Fixture.context(Fixture.sessions, limits: limits, metrics: metrics)
            var services = base.services
            services.usage = usage
            return AppContext(model: base.model, services: services, sounds: SoundPlayer(output: { _ in }))
        }
        let full = context(usage, limits: Fixture.limits, metrics: Fixture.metrics)
        let empty = context(PreviewUsage([:], .running(0.42)), limits: nil, metrics: [:])
        func panel(_ view: some View) -> some View { view.frame(width: Metrics.panelWidth).background(Palette.panel) }
        try draw(panel(UsageView(context: full)), "usage-day")
        try draw(panel(UsageView(context: context(PreviewUsage(usage.reports, .notStarted), limits: Fixture.limitsReached, metrics: [:]),
                                 range: .month)), "usage-month")
        try draw(panel(UsageView(context: empty)), "usage-empty")
        try draw(panel(SessionDetailView(context: full, sessionID: "d")), "detail")
        try draw(panel(SessionDetailView(context: full, sessionID: "a")), "detail-needs-you")
        try draw(panel(SessionDetailView(context: empty, sessionID: "d")), "detail-empty")
        try draw(panel(SessionDetailView(context: empty, sessionID: "gone")), "detail-ended")
    }

    /// Frames 03 and 04.
    func testReview() throws {
        func input(_ pairs: [(String, String)]) -> JSON {
            .object(pairs.map { .init(key: $0.0, value: .string($0.1)) })
        }
        for (name, tool, values) in [
            ("review-risky", "Bash", [("command", "rm -rf ./dist ../shared/.cache")]),
            ("review-edit", "Edit", [("file_path", "/Users/me/code/webapp/prisma/schema.prisma"),
                                     ("old_string", "  plan    String"),
                                     ("new_string", "  planId  String\n  tier    Tier   @default(FREE)")]),
        ] {
            let ask = try XCTUnwrap(PermissionAsk(id: name, payload: .object([
                .init(key: "session_id", value: .string("b")), .init(key: "tool_name", value: .string(tool)),
                .init(key: "cwd", value: .string("/Users/me/code/webapp")), .init(key: "tool_input", value: input(values)),
            ]), at: Date().addingTimeInterval(-42)))
            let context = Fixture.context(Fixture.sessions, asks: [ask])
            context.route = .review(askID: name)
            try draw(PanelView(context: context), name)
        }
    }

    func testWindows() throws {
        let context = Fixture.context([])
        for window in AppWindow.allCases {
            try draw(window.content(context).background(Palette.panel), "window-\(window.rawValue)")
        }
    }

    /// Every state on a light and a dark menu bar, at 2x.
    func testMenuBarIcons() throws {
        let strip = VStack(spacing: 0) {
            ForEach([NSAppearance.Name.aqua, .darkAqua], id: \.rawValue) { name in
                HStack(spacing: 14) {
                    ForEach(IconState.allCases, id: \.self) { state in
                        ForEach([true, false], id: \.self) { isAnimating in
                            if let image = TrayIcon.image(TrayFrame(state: state, isAnimating: isAnimating),
                                                          appearance: NSAppearance(named: name)!, scale: 2) {
                                Image(decorative: image, scale: 2)
                            }
                        }
                    }
                }
                .padding(8)
                .background(name == .aqua ? Color(white: 0.92) : Color(white: 0.12))
            }
        }
        try draw(strip, "menu-bar")

        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let row = HStack(spacing: 10) { ForEach([nil, 0, 8, 34, 52, 78, 93, 100], id: \.self) { RingPreview(percent: $0, appearance: name) } }
            try draw(row.padding(8).background(name == .aqua ? Color(white: 0.92) : Color(white: 0.12)), "limit-ring-\(name == .aqua ? "light" : "dark")")
        }
    }

    /// Through a real window, because ScrollView draws nothing in ImageRenderer.
    private func draw(_ view: some View, _ name: String) throws {
        let folder = try folder()
        let host = NSHostingController(rootView: view.environment(\.colorScheme, .dark))
        host.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: host)
        window.appearance = NSAppearance(named: .darkAqua)
        window.styleMask = .borderless
        host.view.layoutSubtreeIfNeeded()
        window.setContentSize(host.view.fittingSize)
        host.view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))

        let size = host.view.bounds.size
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = size
        host.view.cacheDisplay(in: host.view.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            .write(to: folder.appending(path: "\(name).png"))
    }
}

@Observable
private final class PreviewUsage: UsageSource {
    let reports: [UsageRange: UsageReport]
    let importState: UsageImportState
    init(_ reports: [UsageRange: UsageReport], _ state: UsageImportState = .finished) { self.reports = reports; importState = state }
    func report(_ range: UsageRange) -> UsageReport? { reports[range] }
    func startImport() {}
    func cancelImport() {}
    func deleteHistory() async throws {}
    func start() {}
    func stop() {}
}

private struct RingPreview: NSViewRepresentable {
    let percent: Double?
    let appearance: NSAppearance.Name

    func makeNSView(context: Context) -> LimitRingView {
        let view = LimitRingView()
        view.appearance = NSAppearance(named: appearance)
        view.show(percent)
        return view
    }
    func updateNSView(_ view: LimitRingView, context: Context) {}
    func sizeThatFits(_ size: ProposedViewSize, nsView: LimitRingView, context: Context) -> CGSize? {
        CGSize(width: LimitRingView.size, height: LimitRingView.size)
    }
}
