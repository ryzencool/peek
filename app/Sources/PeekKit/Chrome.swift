import SwiftUI

/// What lies over a picture.
@Observable
final class TileModel {
    enum Face { case picture, permission }

    var face = Face.picture
    var title = ""
    var phase = Session.Phase.running
    var hovered = false
    /// Its app is in front: the picture is a button that sends it back.
    var front = false
    /// The corner that sizes the picture, and whether the mouse is at an edge
    /// that does.
    var grip = Alignment.topLeading
    var sizes = false
    /// A tab says its name already.
    var tabbed = false
    /// Whether the app can come forward.
    var comes = false
    var tucked: Side?

    @ObservationIgnored var close: () -> Void = {}
    @ObservationIgnored var come: () -> Void = {}
}

struct Chrome: View {
    nonisolated static let radius = 14.0
    static let button = 28.0
    static let inset = 9.0
    static let between = 6.0

    let model: TileModel

    private var controls: Bool { model.hovered && !model.front && model.tucked == nil }

    var body: some View {
        ZStack {
            if model.front {
                back.transition(.opacity)
            } else if model.face == .permission {
                permission.transition(.opacity)
            } else {
                picture.transition(.opacity)
            }
            if let side = model.tucked {
                tab(side).transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.18), value: model.front)
        .animation(.easeOut(duration: 0.2), value: model.tucked)
        .animation(.spring(response: 0.28, dampingFraction: 0.75), value: controls)
        .animation(.spring(response: 0.42, dampingFraction: 0.62), value: model.phase)
        .animation(.easeOut(duration: 0.12), value: model.sizes)
    }

    // MARK: The picture

    private var picture: some View {
        ZStack {
            if model.phase == .passed { passed }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: Alignment(horizontal: across, vertical: .top)) { buttons }
        .overlay(alignment: .bottom) { caption }
        .padding(Self.inset)
        .overlay { ring }
        .overlay(alignment: model.grip) {
            if controls || model.sizes { grip.transition(.opacity) }
        }
    }

    /// Across from the side that sizes it.
    private var across: HorizontalAlignment { model.grip.horizontal == .leading ? .trailing : .leading }

    /// The one to close it is the outer one.
    @ViewBuilder private var buttons: some View {
        if controls {
            HStack(spacing: Self.between) {
                if across == .leading { close }
                if model.comes {
                    RoundButton(symbol: "pip.exit", size: Self.button, label: text("front"), action: model.come)
                }
                if across == .trailing { close }
            }
            .transition(.scale(scale: 0.6, anchor: across == .leading ? .topLeading : .topTrailing).combined(with: .opacity))
        }
    }

    private var close: some View {
        RoundButton(symbol: "xmark", size: Self.button, label: text("close"), action: model.close)
    }

    @ViewBuilder private var ring: some View {
        if case .failed = model.phase {
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .strokeBorder(.red, lineWidth: 2.5)
                .transition(.opacity)
        }
    }

    /// The corner to pull at, as light and dark as what lies under it asks.
    private var grip: some View {
        ZStack {
            Bracket().stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: model.sizes ? 6 : 5, lineCap: .round))
            Bracket().stroke(.black.opacity(model.sizes ? 0.85 : 0.5), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
        .frame(width: 26, height: 26)
        .scaleEffect(
            x: model.grip.horizontal == .leading ? 1 : -1, y: model.grip.vertical == .top ? 1 : -1)
        .accessibilityHidden(true)
    }

    private var passed: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 24, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 56, height: 56)
            .glassEffect(.regular.tint(.green), in: .circle)
            .transition(.scale(scale: 0.3).combined(with: .opacity))
            .accessibilityLabel(text("passed"))
    }

    @ViewBuilder private var caption: some View {
        if case .failed(let why) = model.phase {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.white, .red)
                        .accessibilityLabel(text("failed"))
                    Text(model.title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                }
                if let why {
                    Text(why).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.system(size: 11))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: .rect(cornerRadius: 12, style: .continuous))
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if controls, !model.tabbed {
            Text(model.title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .glassEffect(.regular, in: .capsule)
                .transition(.scale(scale: 0.85).combined(with: .opacity))
        }
    }

    // MARK: Its other faces

    private var back: some View {
        HStack(spacing: 6) {
            Image(systemName: "pip.enter")
            Text(text("back")).lineLimit(1).fixedSize()
        }
        .font(.system(size: 13, weight: .medium))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: Layout.pill.height / 2, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.come() }
    }

    private var permission: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.dashed.badge.record")
                .font(.system(size: 30))
                .symbolRenderingMode(.hierarchical)
            Text(text("permission"))
                .font(.system(size: 13, weight: .medium))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(text("allow"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .glassEffect(.regular.tint(.accentColor).interactive(), in: .capsule)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: Self.radius, style: .continuous))
        .overlay(alignment: Alignment(horizontal: across, vertical: .top)) {
            if controls { close.padding(Self.inset) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.come() }
    }

    /// How it ended also shows on what is left of it at the side.
    private var outcome: Color? {
        switch model.phase {
        case .running: nil
        case .passed: .green
        case .failed: .red
        }
    }

    /// Behind the side of the screen, what stays out says how to get it back.
    private func tab(_ side: Side) -> some View {
        Image(systemName: side == .right ? "chevron.compact.left" : "chevron.compact.right")
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: Layout.tab)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: side == .right ? .leading : .trailing)
            .glassEffect(.regular.tint(outcome), in: .rect(cornerRadius: Self.radius, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text("show"))
            .accessibilityAddTraits(.isButton)
    }
}

/// Along the inside of a rounded corner, the top left one.
private nonisolated struct Bracket: Shape {
    func path(in rect: CGRect) -> Path {
        let inset = 4.5, corner = Chrome.radius, radius = corner - inset
        var path = Path()
        path.move(to: CGPoint(x: inset, y: rect.maxY - 3))
        path.addLine(to: CGPoint(x: inset, y: corner))
        path.addArc(
            center: CGPoint(x: corner, y: corner), radius: radius,
            startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX - 3, y: inset))
        return path
    }
}

private struct RoundButton: View {
    let symbol: String
    let size: CGFloat
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .semibold))
                .frame(width: size, height: size)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(label)
    }
}

/// Peek's words are in its bundle; its own tests, run without one, say where.
nonisolated(unsafe) var words = Bundle.main

nonisolated func text(_ key: String) -> String {
    words.localizedString(forKey: key, value: nil, table: nil)
}
