import AppKit
import SmooshCore
import SwiftUI

struct Candidate: Identifiable {
    let id: WindowID, name: String, icon: NSImage
}

final class QuickAdd {
    private var panel: NSPanel?
    private var hide: DispatchWorkItem?

    func show(_ list: [Candidate], under frame: CGRect, pick: @escaping (WindowID) -> Void) {
        close()
        guard !list.isEmpty else { return }
        let host = NSHostingView(rootView: QuickAddView(list: Array(list.prefix(8)), pick: pick, close: { [weak self] in self?.close() }))
        let size = host.fittingSize, area = flip(screen(for: frame).visibleFrame)
        var r = CGRect(x: frame.midX - size.width / 2, y: frame.maxY + 14, width: size.width, height: size.height)
        if r.maxY > area.maxY { r.origin.y = frame.maxY - size.height - 24 }
        let p = NSPanel(contentRect: flip(r.fitted(in: area)), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.level = .statusBar; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
        p.contentView = host
        p.orderFrontRegardless()
        panel = p
        let work = DispatchWorkItem { [weak self] in self?.close() }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 7, execute: work)
    }

    func close() { hide?.cancel(); panel?.orderOut(nil); panel = nil }
}

struct QuickAddView: View {
    let list: [Candidate]
    let pick: (WindowID) -> Void, close: () -> Void
    @State private var hovered: WindowID?

    var body: some View {
        HStack(spacing: 6) {
            Text(list.first { $0.id == hovered }?.name ?? "Add another").font(.system(size: 13, weight: .medium)).lineLimit(1)
                .frame(width: 130, alignment: .leading)
            ForEach(list) { c in
                Button { pick(c.id) } label: {
                    Image(nsImage: c.icon).resizable().frame(width: 34, height: 34)
                        .scaleEffect(hovered == c.id ? 1.18 : 1)
                        .animation(.spring(response: 0.25, dampingFraction: 0.55), value: hovered)
                }
                .buttonStyle(.plain).help(c.name).accessibilityLabel("Add \(c.name)")
                .onHover { hovered = $0 ? c.id : nil }
            }
            Button("Close", systemImage: "xmark", action: close).labelStyle(.iconOnly).buttonStyle(.plain)
                .foregroundStyle(.secondary).padding(.leading, 6)
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
        .glassEffect(.regular, in: .capsule)
        .padding(6)
        .fixedSize()
    }
}
