import AppKit
import XCTest
@testable import ClaudeWatch

@MainActor
final class StatusItemTests: XCTestCase {
    /// A closed panel must not stay alive: its timers and memory would too.
    func testClosedPanelIsReleased() async throws {
        let controller = StatusItemController()
        controller.start()
        defer { controller.stop() }

        weak var content: NSViewController?
        var footprints: [Int] = []
        for cycle in 0..<25 {
            controller.togglePanel()
            content = controller.panelContent
            XCTAssertNotNil(content, "cycle \(cycle)")
            try await Task.sleep(for: .milliseconds(30))
            controller.togglePanel()
            try await Task.sleep(for: .milliseconds(170))   // reopening sooner counts as the same click
            guard controller.panelContent == nil else { return XCTFail("still open in cycle \(cycle)") }
            footprints.append(footprint())
        }
        // What AppKit still holds is let go after the next event, and a test has none of its own.
        for _ in 0..<50 where content != nil {
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                              windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                NSApp.postEvent(event, atStart: false)
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNil(content, "the panel's views were kept")
        print("panel footprint MB:", footprints.map { $0 / 1_048_576 })
        XCTAssertLessThan(footprints[24] - footprints[9], 6 * 1_048_576, "\(footprints)")
    }

    private func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return Int(info.phys_footprint)
    }

    /// Every frame of every state exists for both menu bars, at both scales.
    func testEveryTrayFrameLoads() throws {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            for state in IconState.allCases {
                let frames = (0..<state.frames.count).map { TrayFrame(state: state, index: $0, isAnimating: state.animates) }
                for frame in frames + [TrayFrame(state: state)] {
                    for scale in [1, 2] {
                        let image = TrayIcon.image(frame, appearance: appearance, scale: CGFloat(scale))
                        XCTAssertEqual(image?.width, 18 * scale, "\(frame) \(name.rawValue)")
                    }
                }
            }
        }
    }

    /// The gem is drawn over a blank button image, so check that it really
    /// appears, in the menu bar's own colour where it should.
    func testGlyphIsDrawnOnBothMenuBars() throws {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            for state in [IconState.idle, .working, .needsYou, .doneUnseen] {
                let view = GlyphView()
                view.appearance = NSAppearance(named: name)
                view.show(TrayFrame(state: state))
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let centre = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?
                    .usingColorSpace(.sRGB))
                XCTAssertGreaterThan(centre.alphaComponent, 0.9, "\(state) \(name.rawValue)")
                if state.isMonochrome {
                    XCTAssertEqual(centre.redComponent, name == .aqua ? 0 : 1, accuracy: 0.05)
                }
            }
        }
    }

    func testFinishedStatesNeverMove() {
        XCTAssertEqual(IconState.allCases.filter(\.animates), [.working, .needsYou, .doneUnseen])
    }

    func testStatusText() {
        let model = IconModel()
        func text(_ sessions: [Session], unseen: Set<String> = [], limit: RateLimit? = nil) -> String {
            model.apply(.init(sessions: sessions, unseenDone: unseen, isLoaded: true), limit: limit)
            return StatusText.text(model)
        }
        for (state, label) in [(SessionState.needsYou, "Needs you"), (.working, "Working"), (.waiting, "Waiting"),
                               (.failed, "Failed"), (.done, "Done")] {
            let one = Fixture.session("a", state), two = Fixture.session("b", state)
            XCTAssertEqual(text([one], unseen: state == .done ? ["a"] : []), label)
            XCTAssertEqual(text([one, two], unseen: state == .done ? ["a", "b"] : []), "2 \(label)")
        }
        XCTAssertEqual(text([Fixture.session("a", .needsYou), Fixture.session("b", .working)]), "Needs you")
        XCTAssertEqual(text([Fixture.session("a", .idle), Fixture.session("b", .scheduled)]), "")
        XCTAssertEqual(text([], limit: RateLimit(window: .fiveHour, usedPercent: 100,
                                                 resetsAt: Date().addingTimeInterval(7139))), "1h 59m")
        XCTAssertEqual(text([], limit: RateLimit(window: .weekly, usedPercent: 100)), "Limit")
    }

    func testMenuHasAWayToQuit() {
        let context = AppContext(model: IconModel(), services: Fixture.services())
        XCTAssertEqual(StatusMenu.make(context).items.last?.title, "Quit")
    }

    /// A closed window is freed, and opening twice gives one window.
    func testWindowsOpenOnceAndAreReleased() async throws {
        let context = AppContext(model: IconModel(), services: Fixture.services())
        func visible(_ kind: AppWindow) -> Int { NSApp.windows.count { $0.title == kind.title && $0.isVisible } }
        for kind in AppWindow.allCases {
            // The app running the tests opens its own welcome window at launch.
            let before = visible(kind)
            context.windows.open(kind, context: context)
            context.windows.open(kind, context: context)
            XCTAssertEqual(visible(kind), before + 1)
            XCTAssertEqual(NSApp.windows.first { $0.title == kind.title }?.appearance?.name, .darkAqua)
            context.windows.close(kind)
            XCTAssertFalse(context.windows.isOpen(kind))
        }
    }

    func testLimitRing() async throws {
        XCTAssertEqual([0, 49.9, 50, 74.9, 75, 89.9, 90, 100].map(LimitRingView.Level.init),
                       [.normal, .normal, .half, .half, .high, .high, .critical, .critical])
        let controller = StatusItemController()
        controller.start()
        defer { controller.stop() }
        let ring = controller.ringView, button = try XCTUnwrap(ring.superview)
        XCTAssertTrue(ring.isHidden, "off until it is switched on")

        Preferences.shared.showLimitRing = true
        defer { Preferences.shared.showLimitRing = false }
        // macOS gives the item its new width a moment later.
        func fits() -> Bool {
            !ring.isHidden && button.bounds.contains(ring.frame) && button.bounds.contains(controller.glyphView.frame)
                && ring.frame.maxX < controller.glyphView.frame.minX
        }
        for _ in 0..<50 where !fits() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(fits(), "\(ring.frame), \(controller.glyphView.frame) in \(button.bounds)")
    }

    func testGlyphSitsInsideTheButton() throws {
        let controller = StatusItemController()
        controller.start()
        defer { controller.stop() }
        let glyph = try XCTUnwrap(controller.glyphView.superview as? NSStatusBarButton)
        XCTAssertTrue(glyph.bounds.contains(controller.glyphView.frame),
                      "\(controller.glyphView.frame) in \(glyph.bounds)")
        XCTAssertEqual(controller.glyphView.frame.size.width, Metrics.statusIconSize)
        let bitmap = try XCTUnwrap(glyph.bitmapImageRepForCachingDisplay(in: glyph.bounds))
        glyph.cacheDisplay(in: glyph.bounds, to: bitmap)
        XCTAssertGreaterThan(bitmap.pixelsWide, 0)
    }
}
