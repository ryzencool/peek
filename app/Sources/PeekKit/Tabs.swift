import AppKit
import SwiftUI

struct Tab: Identifiable, Equatable {
    let id: Int
    var title: String
    var phase: Session.Phase
    var asks: Bool { if case .asks = phase { true } else { false } }

    /// What the tabs are called: the test alone, with its project where two
    /// would be called the same.
    static func labels(_ titles: [String]) -> [String] {
        let short = titles.map { $0.components(separatedBy: " · ").last ?? $0 }
        return zip(titles, short).map { title, name in short.count { $0 == name } > 1 ? title : name }
    }
}

@Observable
final class TabsModel {
    var tabs: [Tab] = []
    var selected: Int?
    var hovered: Int?
    @ObservationIgnored var choose: (Int) -> Void = { _ in }
    @ObservationIgnored var close: (Int) -> Void = { _ in }
}

/// The tests that run at once, one a tab, along the outer edge of the
/// picture of the one that is shown: that edge stays when another is.
final class TabBar {
    private static let room = 1.0

    let model = TabsModel()
    let panel = FloatingPanel()
    let view: TabBarView
    private let shadow: Shadow
    private var alpha = Moving(0)
    private var width = Moving(0)
    /// 0 under the picture, 1 over it.
    private var side = Moving(0)
    private(set) var rect = CGRect.zero

    init() {
        view = TabBarView(model: model)
        shadow = Shadow(under: panel)
        panel.contentView = view
        panel.hasShadow = false
        panel.alphaValue = 0
    }

    var isShown: Bool { alpha.target == 1 }

    func aim(shown: Bool, width: Double, over: Bool) {
        if alpha.value == 0 {
            self.width.jump(to: width)
            side.jump(to: over ? 1 : 0)
        }
        alpha.target = shown ? 1 : 0
        self.width.target = width
        side.target = over ? 1 : 0
    }

    /// A frame of its movement, beside the picture as it is now.
    func step(_ dt: Double, beside picture: CGRect, right: Bool) -> Bool {
        var moves = alpha.step(dt, .fade, near: 0.002)
        moves = width.step(dt, .size) || moves
        moves = side.step(dt, .size, near: 0.002) || moves
        let shown = min(max(alpha.value, 0), 1)
        guard shown > 0 else {
            if panel.isVisible {
                shadow.remove()
                panel.orderOut(nil)
            }
            return moves
        }
        let over = picture.maxY + Layout.gap, under = picture.minY - Layout.gap - Layout.tabs
        rect = CGRect(
            x: right ? picture.maxX - width.value : picture.minX, y: under + (over - under) * side.value,
            width: width.value, height: Layout.tabs)
        let frame = rect.insetBy(dx: -Self.room, dy: -Self.room).integral
        if !panel.isVisible { panel.orderFrontRegardless() }
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        view.lay(rect.offsetBy(dx: -frame.minX, dy: -frame.minY))
        if panel.alphaValue != shown { panel.alphaValue = shown }
        shadow.lay(rect, radius: (Layout.tabs - 1) / 2, alpha: shown)
        return moves
    }
}

final class TabBarView: NSView {
    weak var stage: Stage?
    let model: TabsModel
    private let host: NSHostingView<TabsView>

    init(model: TabsModel) {
        self.model = model
        host = NSHostingView(rootView: TabsView(model: model))
        host.sizingOptions = []
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(host)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect],
            owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    func lay(_ rect: CGRect) {
        if host.frame != rect { host.frame = rect }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    /// The tab under the mouse, and whether its button to close it is.
    func tab(at point: CGPoint) -> (id: Int, closes: Bool)? {
        guard host.frame.contains(point), !model.tabs.isEmpty else { return nil }
        let each = host.frame.width / Double(model.tabs.count), x = point.x - host.frame.minX
        let index = min(max(Int(x / each), 0), model.tabs.count - 1)
        return (model.tabs[index].id, x - Double(index) * each < 26 && each > 52)
    }

    private func tab(_ event: NSEvent) -> (id: Int, closes: Bool)? { tab(at: convert(event.locationInWindow, from: nil)) }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { model.hovered = nil }

    override func mouseMoved(with event: NSEvent) {
        let id = tab(event)?.id
        if model.hovered != id { model.hovered = id }
    }

    override func mouseDown(with event: NSEvent) {
        guard let tab = tab(event) else { return }
        // Moved, it takes the picture along.
        stage?.down(at: TileView.place(event)) { [model] in
            if tab.closes, model.hovered == tab.id { model.close(tab.id) } else { model.choose(tab.id) }
        }
    }

    override func mouseDragged(with event: NSEvent) { stage?.drag(to: TileView.place(event), at: event.timestamp) }

    override func mouseUp(with event: NSEvent) {
        stage?.up(at: event.timestamp, free: event.modifierFlags.contains(.command))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        tab(event).flatMap { stage?.menu?($0.id) }
    }
}

struct TabsView: View {
    let model: TabsModel
    @Namespace private var space

    var body: some View {
        let labels = Tab.labels(model.tabs.map(\.title))
        GeometryReader { room in
            let each = room.size.width / Double(max(model.tabs.count, 1))
            HStack(spacing: 0) {
                ForEach(Array(zip(model.tabs, labels)), id: \.0.id) { tab, label in
                    cell(tab, label, named: each > 52)
                        .frame(width: each)
                        .transition(.opacity)
                }
            }
        }
        .glassEffect(.regular, in: .capsule)
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: model.selected)
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: model.tabs)
        .animation(.easeOut(duration: 0.12), value: model.hovered)
    }

    private func cell(_ tab: Tab, _ label: String, named: Bool) -> some View {
        HStack(spacing: 5) {
            ZStack {
                if named, model.hovered == tab.id {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
                } else {
                    mark(tab.phase)
                }
            }
            .frame(width: 13)
            if named {
                Text(label)
                    .font(.system(size: 11, weight: model.selected == tab.id ? .semibold : .medium))
                    .foregroundStyle(model.selected == tab.id ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if model.selected == tab.id {
                Capsule().fill(.primary.opacity(0.1)).padding(3).matchedGeometryEffect(id: "selected", in: space)
            } else if model.hovered == tab.id {
                Capsule().fill(.primary.opacity(0.05)).padding(3)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tab.title)
        .accessibilityValue(tab.phase == .running ? "" : text(tab.phase == .passed ? "passed" : tab.asks ? "asks" : "failed"))
        .accessibilityAddTraits(model.selected == tab.id ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.choose(tab.id) }
        .accessibilityAction(named: text("close")) { model.close(tab.id) }
    }

    @ViewBuilder private func mark(_ phase: Session.Phase) -> some View {
        switch phase {
        case .running:
            Circle().fill(.blue).frame(width: 6, height: 6)
        case .passed:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(.white, .green)
                .transition(.scale(scale: 0.3).combined(with: .opacity))
        case .asks:
            Image(systemName: "questionmark.circle.fill").font(.system(size: 11)).foregroundStyle(.white, Color.accentColor)
        case .failed:
            Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(.white, .red)
                .transition(.scale(scale: 0.3).combined(with: .opacity))
        }
    }
}
