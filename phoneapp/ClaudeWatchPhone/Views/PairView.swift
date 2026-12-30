import AVFoundation
import SwiftUI
import VisionKit
import WatchLink

struct PairView: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// On top of the app, to add one more Mac.
    var isExtra = false
    @State private var isScanning = false
    @State private var isPairing = false
    @State private var problem: String?

    @State private var nearby = NearbyMacs()

    var body: some View {
        VStack(spacing: 22) {
            switch nearby.step {
            case .looking, .asking: start
            case .comparing(let digits, let name): compare(digits, name, isWaiting: false)
            case .waiting(let digits, let name): compare(digits, name, isWaiting: true)
            }
        }
        .padding(24)
        .background { Aura(color: Palette.accent) }
        .screen()
        .animation(Motion.move, value: nearby.found)
        .animation(Motion.move, value: nearby.step)
        .sensoryFeedback(.impact, trigger: nearby.found.count)
        .sensoryFeedback(.success, trigger: nearby.step) { _, new in if case .comparing = new { true } else { false } }
        .onAppear {
            nearby.paired = { mac in
                do {
                    try model.adopt(mac)
                    if isExtra { dismiss() }
                } catch { problem = "The pairing couldn’t be saved on this iPhone. Try again." }
            }
            nearby.start()
        }
        .onDisappear { nearby.stop() }
        .fullScreenCover(isPresented: $isScanning) {
            ZStack(alignment: .bottom) {
                CodeScanner(found: found).ignoresSafeArea()
                Button("Cancel") { isScanning = false }.buttonStyle(.kit(.primary)).padding(.bottom, 32)
            }
        }
        #if DEBUG && targetEnvironment(simulator)
        // The simulator has no camera.
        .task { if let text = ProcessInfo.processInfo.environment["CW_PAIR"] { found(text) } }
        #endif
    }

    @ViewBuilder
    private var start: some View {
        Spacer()
        Beacon(isFound: !nearby.found.isEmpty).frame(height: 190)
        Text(nearby.found.count > 1 ? "Which Mac?" : isExtra ? "Pair another Mac" : "Pair with your Mac").font(.title.weight(.bold))
        if nearby.found.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                step(1, "On your Mac, open Claude Watch, then Settings, then iPhone.")
                step(2, "Turn on iPhone access. If an iPhone is paired already, click Pair.")
                step(3, "Keep this iPhone near it. Your Mac shows up here.")
            }
            .card()
            if let obstacle = nearby.obstacle {
                Text(obstacle).font(.subheadline).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
            } else {
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Looking for your Mac") }.font(.subheadline).foregroundStyle(Palette.muted)
            }
        } else {
            VStack(spacing: 8) {
                ForEach(nearby.found) { mac in
                    Button { problem = nil; nearby.pair(with: mac) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "laptopcomputer").foregroundStyle(Palette.accentText).accessibilityHidden(true)
                            Text(mac.name).font(.body.weight(.semibold))
                            Spacer()
                            if nearby.step == .asking { ProgressView().controlSize(.small) } else { Text("Pair").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.accentText) }
                        }
                        .card().contentShape(.rect)
                    }
                    .buttonStyle(.plain).disabled(nearby.step == .asking || isPairing)
                }
            }
        }
        if let problem = problem ?? nearby.problem {
            Text(problem).font(.subheadline).foregroundStyle(Palette.failedFill).multilineTextAlignment(.center)
        }
        Spacer()
        Button(isPairing ? "Pairing…" : "Scan a code instead") { Task { await scan() } }.buttonStyle(.kit(.quiet, wide: true)).disabled(isPairing)
        if isExtra { Button("Cancel") { dismiss() }.buttonStyle(.kit(wide: true)) }
    }

    @ViewBuilder
    private func compare(_ digits: String, _ name: String, isWaiting: Bool) -> some View {
        Spacer()
        Text("Does \(name) show this code?").font(.title2.weight(.bold)).multilineTextAlignment(.center)
        HStack(spacing: 8) {
            ForEach(Array(digits.enumerated()), id: \.offset) { index, digit in
                if digit == " " {
                    Color.clear.frame(width: 6, height: 1)
                } else {
                    Text(String(digit)).font(.system(size: 38, weight: .bold)).monospacedDigit().frame(maxWidth: 48, minHeight: 62)
                        .background(Palette.menu, in: .rect(cornerRadius: 12)).entrance(index * 2)
                }
            }
        }
        .accessibilityElement(children: .ignore)
            .accessibilityLabel(digits.map(String.init).joined(separator: " "))
        Text(isWaiting ? "Now click Pair on your Mac." : "It opened from the menu bar on your Mac.").foregroundStyle(Palette.muted)
        Spacer()
        if isWaiting {
            ProgressView()
        } else {
            Button("They match") { nearby.confirm() }.buttonStyle(.kit(.primary, wide: true))
        }
        Button(isWaiting ? "Cancel" : "They don’t match") { nearby.cancel() }.buttonStyle(.kit(.quiet, wide: true))
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").font(.subheadline.weight(.bold)).foregroundStyle(Palette.accentText)
            Text(text).font(.subheadline)
        }
    }

    private func scan() async {
        problem = nil
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            problem = "Allow the camera for Claude Watch in Settings to scan the code."
            return
        }
        guard DataScannerViewController.isSupported, DataScannerViewController.isAvailable else {
            problem = "This iPhone can’t scan codes right now."
            return
        }
        isScanning = true
    }

    private func found(_ text: String) {
        guard !isPairing else { return }
        let code: PairingCode
        do {
            guard let read = try PairingCode(text: text) else { return }
            code = read
        } catch {
            isScanning = false
            problem = "The app on your Mac and this one don’t match. Update both."
            return
        }
        isScanning = false
        isPairing = true
        problem = nil
        Task {
            do {
                try await model.pair(with: code)
                if isExtra { dismiss() }
            } catch {
                problem = switch error as? LinkError {
                case .codeExpired: "This code has run out. Show a new one on your Mac."
                case .unreachable: "Your Mac couldn’t be reached. Check that both are on the same Wi-Fi, and that Claude Watch may use the local network in Settings."
                default: "Pairing didn’t work. Show a new code on your Mac and try again."
                }
            }
            isPairing = false
        }
    }
}

/// The gem, sending out rings while it looks for a Mac.
private struct Beacon: View {
    let isFound: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            if !isFound, !reduceMotion {
                TimelineView(.animation) { time in
                    ZStack { ForEach(0..<3, id: \.self) { index in
                        let at = (time.date.timeIntervalSinceReferenceDate / 3.2 + Double(index) / 3).truncatingRemainder(dividingBy: 1)
                        Circle().strokeBorder(Palette.accentText.opacity(0.45 * (1 - at)), lineWidth: 1.5).frame(width: 70 + 120 * at, height: 70 + 120 * at)
                    } }
                }
            }
            StateGem(state: isFound ? .done : .idle, size: 72)
        }
        .accessibilityHidden(true)
    }
}

private struct CodeScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(found) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }
    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) { scanner.stopScanning() }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void
        init(_ found: @escaping (String) -> Void) { self.found = found }
        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in items { if let text = code.payloadStringValue { found(text) } }
        }
    }
}
