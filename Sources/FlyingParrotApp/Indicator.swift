import AppKit
import SwiftUI

@MainActor final class Indicator: ObservableObject {
    @Published var levels = [CGFloat](repeating: 0, count: 19)
    @Published var preview = ""
    @Published var notice = ""
    enum Phase { case idle, capturing, processing }
    @Published private(set) var phase: Phase = .idle
    private lazy var panel: NSPanel = {
        let p = NSPanel(contentRect: .init(x: 0, y: 0, width: 520, height: 108), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.backgroundColor = .clear; p.isOpaque = false; p.hasShadow = false; p.ignoresMouseEvents = true; p.hidesOnDeactivate = false
        p.level = .statusBar; p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.contentView = NSHostingView(rootView: IndicatorView(model: self)); return p
    }()
    private var noticeID = UUID(), lastLevel = 0.0
    func show() {
        let p = NSEvent.mouseLocation, screen = NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main
        if let rect = screen?.visibleFrame { panel.setFrameOrigin(.init(x: rect.midX - panel.frame.width/2, y: rect.minY + 22)) }; panel.orderFrontRegardless()
    }
    func start() { noticeID = UUID(); notice = ""; preview = ""; phase = .capturing; levels = .init(repeating: 0, count: levels.count); show() }
    func level(_ rms: Float) {
        let now = ProcessInfo.processInfo.systemUptime; guard phase == .capturing, now - lastLevel > 0.045 else { return }; lastLevel = now
        levels.removeFirst(); levels.append(CGFloat(min(1, sqrt(max(0, rms)) * 2.6)))
    }
    func beginProcessing() {
        guard phase == .capturing else { return }
        phase = .processing; preview = ""
    }
    func stop() { phase = .idle; preview = ""; notice = ""; noticeID = UUID(); panel.orderOut(nil) }
    func message(_ value: String, seconds: Double = 3) {
        notice = value; let id = UUID(); noticeID = id; show()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.noticeID == id else { return }; self.notice = ""; if self.phase == .idle { self.panel.orderOut(nil) }
        }
    }
}
private struct IndicatorView: View {
    @ObservedObject var model: Indicator
    let ink = Color(red: 0.125, green: 0.165, blue: 0.145)
    var body: some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)
            if !model.notice.isEmpty { Text(model.notice).font(.callout).padding(.horizontal, 12).padding(.vertical, 5).background(.regularMaterial, in: Capsule()) }
            if model.phase == .capturing && !model.preview.isEmpty { Text(model.preview).lineLimit(2).padding(.horizontal, 14).padding(.vertical, 6).foregroundStyle(.white).background(ink, in: RoundedRectangle(cornerRadius: 9)) }
            if model.phase != .idle {
                Group {
                    if model.phase == .processing {
                        ProgressView().controlSize(.small).environment(\.colorScheme, .dark)
                    } else {
                        HStack(spacing: 2) {
                            ForEach(model.levels.indices, id: \.self) { i in Capsule().fill(Color(red: 0.64, green: 0.91, blue: 0.73)).frame(width: 3, height: 3 + model.levels[i] * 18) }
                        }
                    }
                }
                .frame(width: 118, height: 31).background(ink, in: Capsule())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(model.phase == .processing ? "Processando ditado" : "Ditado ativo")
            }
        }.padding(3).frame(maxWidth: .infinity)
    }
}
