import SwiftUI

struct AboutView: View {
    var body: some View {
        VStack(spacing: 6) {
            BrandMark(size: 96)
            Text("Claude Watch").font(.system(size: 20, weight: .bold)).foregroundStyle(Palette.text).padding(.top, 8)
            Text("Version \(BuildInfo.version)\(BuildInfo.suffix)").kitSub()
            Text("Not affiliated with Anthropic.").kitSub()
            Link("Source on GitHub", destination: URL(string: "https://github.com/sbalagan22/claude-watch")!)
                .buttonStyle(.app).padding(.top, 14)
        }
        .padding(.top, 48).padding(.bottom, 26)
        .frame(width: 320)
        .closesWithKeyboard()
        .ignoresSafeArea()
    }
}
