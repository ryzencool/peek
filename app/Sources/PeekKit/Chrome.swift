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
    /// Whether its test can be held, and is.
    var holds = false
    var held = false
    /// It waits for the person, where that has it.
    var isYours = false
    /// The person had it in their hands: why it failed may be that.
    var touched = false

    /// The round buttons, from the outer one in.
    enum Act { case close, front, hold }
    var acts: [Act] {
        let runs = phase == .running
        return [.close] + (face == .picture ? (comes ? [.front] : []) + (holds && runs ? [.hold] : []) : [])
    }

    @ObservationIgnored var hold: () -> Void = {}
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
        .animation(.spring(response: 0.32, dampingFraction: 0.7), value: model.held)
        .animation(.spring(response: 0.32, dampingFraction: 0.7), value: model.isYours)
    }

    // MARK: The picture

    private var picture: some View {
        ZStack {
            if model.phase == .passed {
                badge("checkmark", .green, text("passed"))
            } else if model.held, !controls {
                badge("pause.fill", nil, text("held"))
            } else if model.isYours, !controls {
                badge("hand.raised.fill", nil, text("yours"))
            }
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
                ForEach(across == .leading ? model.acts : model.acts.reversed(), id: \.self) { button($0) }
            }
            .transition(.scale(scale: 0.6, anchor: across == .leading ? .topLeading : .topTrailing).combined(with: .opacity))
        }
    }

    @ViewBuilder private func button(_ act: TileModel.Act) -> some View {
        switch act {
        case .close: close
        case .front: RoundButton(symbol: "pip.exit", size: Self.button, label: text("front"), action: model.come)
        case .hold: hold
        }
    }

    private var hold: some View {
        RoundButton(
            symbol: model.held ? "play.fill" : "pause.fill", size: Self.button,
            label: text(model.held ? "go" : "hold"), action: model.hold)
    }

    private var close: some View {
        RoundButton(symbol: "xmark", size: Self.button, label: text("close"), action: model.close)
    }

    @ViewBuilder private var ring: some View {
        if case .failed = model.phase {
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .strokeBorder(model.touched ? .orange : .red, lineWidth: 2.5)
                .transition(.opacity)
        } else if case .asks = model.phase {
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2.5).transition(.opacity)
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

    private func badge(_ symbol: String, _ tint: Color?, _ label: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 24, weight: .bold))
            .foregroundStyle(tint == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
            .frame(width: 56, height: 56)
            .glassEffect(.regular.tint(tint), in: .circle)
            .transition(.scale(scale: 0.3).combined(with: .opacity))
            .accessibilityLabel(label)
    }

    /// Why it failed, or what an agent asks.
    private var says: (String?, String, Color, String)? {
        switch model.phase {
        case .failed(let why): model.touched ? (why, "hand.raised.circle.fill", .orange, "touched") : (why, "xmark.circle.fill", .red, "failed")
        case .asks(let question): (question, "questionmark.circle.fill", .accentColor, "asks")
        default: nil
        }
    }

    @ViewBuilder private var caption: some View {
        if let (why, symbol, color, label) = says {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Image(systemName: symbol).foregroundStyle(.white, color).accessibilityLabel(text(label))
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
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.come() }
        .padding(.trailing, model.holds ? Self.button : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: Layout.pill.height / 2, style: .continuous))
        .overlay(alignment: .trailing) {
            if model.holds { hold.padding(.trailing, (Layout.pill.height - Self.button) / 2) }
        }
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
        case .failed: model.touched ? .orange : .red
        case .asks: .accentColor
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
