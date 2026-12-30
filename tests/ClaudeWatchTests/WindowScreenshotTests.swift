import AppKit
import SwiftUI
import XCTest
@testable import ClaudeWatch

/// The settings, onboarding, update and state screens for `make previews`,
/// through a real window so that menus and scroll views draw too.
extension RenderPreviewTests {
    private func folder() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["CW_PREVIEWS"] else { throw XCTSkip("run make previews") }
        return URL(filePath: path)
    }

    func testSettingsSections() async throws {
        let context = Fixture.context([])
        for tab in SettingsTab.allCases {
            try await shoot(SettingsView(context: context, tab: tab), "settings-\(tab.rawValue)")
        }
    }

    func testAppearancePreviews() async throws {
        let sounds = SoundPlayer(output: { _ in })
        try await shoot(VStack(spacing: 12) { ForEach(GemState.allCases, id: \.self) { StateDemo(sounds: sounds, state: $0) } }
            .frame(width: 508), "gem-states")
        Preferences.shared.rowSize = .compact
        defer { Preferences.shared.rowSize = .comfortable }
        try await shoot(SettingsView(context: Fixture.context([]), tab: .appearance), "settings-appearance-compact")
    }

    func testOnboardingSteps() async throws {
        let (folder, context) = (try folder(), Fixture.context([]))
        let installer = HookInstaller(settings: folder.appending(path: "none/settings.json"),
                                      support: folder.appending(path: "claude_watch"), bundledHelper: nil)
        let plan = try HookPlan.make(installer)
        for step in OnboardingView.Step.allCases {
            try await shoot(OnboardingView(context: context, step: step, plan: plan), "onboarding-\(step.rawValue + 1)")
        }
        context.model.apply(SessionStore.Snapshot(sessions: [NotificationTests.session(.working)]))
        try await shoot(OnboardingView(context: context, step: .first, plan: plan), "onboarding-4-found")
    }

    func testUpdatePhases() async throws {
        let notes = ["Allow or deny from the menu bar", "Cost and tokens by day, week and month",
                     "5 hour and weekly limits with reset times", "New icons for errors and limits"]
        let phases: [(String, UpdatePhase)] = [
            ("available", .available(version: "2.0", size: "13 MB", notes: notes)), ("none", .notConnected),
            ("downloading", .downloading(done: "8.1", total: "13 MB", fraction: 0.62)), ("ready", .ready), ("current", .upToDate),
        ]
        let updater = AppUpdater()
        var services = Fixture.services()
        services.updates = updater
        let context = AppContext(model: IconModel(), services: services)
        for (name, phase) in phases {
            updater.phase = phase
            try await shoot(UpdateView(context: context), "update-\(name)")
        }
        try await shoot(AboutView(), "about")
    }

    func testStateCards() async throws {
        let context = Fixture.context([])
        let failed = NotificationTests.session(.failed, error: "server_error")
        try await shoot(SessionFailedCard(context: context, session: failed).frame(width: 379), "state-failed")
        try await shoot(NoLimitDataCard(context: context).frame(width: 379), "state-nodata")
    }

    private func shoot(_ view: some View, _ name: String) async throws {
        let folder = try folder()
        let host = NSHostingView(rootView: view.background(Palette.panel).foregroundStyle(Palette.text).preferredColorScheme(.dark))
        host.frame.size = host.fittingSize
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.contentView = host
        try await Task.sleep(for: .milliseconds(300))
        host.layoutSubtreeIfNeeded()
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        try image.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "\(name).png"))
        window.close()
    }
}
