import SwiftUI

struct HistoryView: View {
    @Bindable var model: History
    let settings: Settings
    let openSettings: () -> Void
    @State private var columns = NavigationSplitViewVisibility.all

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            projects.navigationSplitViewColumnWidth(min: 160, ideal: 190, max: 300)
        } detail: {
            ZStack {
                if let test = model.test, let replay = model.replay {
                    Page(model: model, test: test, replay: replay)
                        .transition(.opacity.combined(with: .scale(scale: 1.02)))
                } else {
                    Cards(model: model, settings: settings).transition(.opacity.combined(with: .scale(scale: 0.98)))
                }
            }
            .animation(.snappy(duration: 0.25), value: model.page == nil)
        }
        // The picture has all the room there is.
        .onChange(of: model.page == nil, initial: true) { was, isOut in
            withAnimation(was == isOut ? nil : .snappy(duration: 0.25)) { columns = isOut ? .all : .detailOnly }
        }
        .alert(text("rerun-failed"), isPresented: Binding(get: { model.trouble != nil }, set: { if !$0 { model.trouble = nil } })) {
        } message: {
            Text(model.trouble ?? "")
        }
    }

    private var projects: some View {
        List(selection: Binding(get: { model.project ?? "" }, set: { model.project = $0.flatMap { $0.isEmpty ? nil : $0 } })) {
            row(text("all"), "square.grid.2x2", model.open).tag("")
            Section {
                ForEach(model.projects) { project in row(project.id, "folder", project.open).tag(project.id) }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            Button(action: openSettings) {
                Label(text("settings"), systemImage: "gearshape").frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
    }

    private func row(_ name: String, _ symbol: String, _ open: Int) -> some View {
        Label(name, systemImage: symbol).badge(open)
    }
}

// MARK: The cards

private struct Cards: View {
    @Bindable var model: History
    let settings: Settings
    @FocusState private var searches: Bool

    private static let least = 250.0, between = 22.0, edge = 24.0

    var body: some View {
        let (open, others) = model.cards, twice = Dictionary(grouping: open + others, by: \.name).filter { $1.count > 1 }
        GeometryReader { area in
            let count = max(Int((area.size.width - 2 * Self.edge + Self.between) / (Self.least + Self.between)), 1)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 34) {
                        if !open.isEmpty { grid(open, count, twice) }
                        if !others.isEmpty { grid(others, count, twice) }
                    }
                    .padding(Self.edge)
                }
                .onChange(of: model.picked) { _, now in if now.count == 1 { reader.scrollTo(now.first!) } }
            }
            .onChange(of: count, initial: true) { _, now in model.columns = now }
            .background { Color.clear.contentShape(.rect).onTapGesture { model.picked = [] } }
        }
        .overlay {
            if model.isLoaded, open.isEmpty, others.isEmpty {
                if model.search.isEmpty { First(settings: settings) } else { ContentUnavailableView(text("no-results"), systemImage: "magnifyingglass") }
            }
        }
        .navigationTitle(model.project ?? text("history"))
        .searchable(text: $model.search, placement: .toolbar, prompt: text("search"))
        .searchFocused($searches)
        .onReceive(NotificationCenter.default.publisher(for: HistoryWindow.find)) { _ in searches = true }
    }

    private func grid(_ tests: [History.Test], _ count: Int, _ twice: [String: [History.Test]]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.between, alignment: .top), count: count), spacing: Self.between) {
            ForEach(tests) { test in
                Card(test: test, picked: model.picked.contains(test.id), runs: model.retries[test.id] != nil, from: test.last.about.repo?.copy ?? (model.project == nil && twice[test.name] != nil ? test.project : nil)) {
                    if NSEvent.modifierFlags.contains(.command) { model.picked.formSymmetricDifference([test.id]) } else { model.show(test) }
                }
                .contextMenu { menu(for: test) }
                .id(test.id)
            }
        }
    }

    @ViewBuilder private func menu(for test: History.Test) -> some View {
        // All that are chosen, when it is one of them.
        let tests = model.picked.contains(test.id) ? model.chosen : [test], runs = tests.flatMap(\.runs)
        Button(text("rerun"), systemImage: "arrow.clockwise") { for one in tests { model.retry(one.last) } }
            .disabled(!tests.contains { model.canRetry($0.last) })
        if tests.contains(where: \.isOpen) {
            Button(text("settle"), systemImage: "checkmark.circle") { model.settle(tests.filter(\.isOpen).map(\.last), true) }
        }
        if tests.allSatisfy(\.isKept) {
            Button(text("unkeep"), systemImage: "bookmark.slash") { model.keep(runs.filter(\.about.isKept), false) }
        } else {
            Button(text("keep"), systemImage: "bookmark") { model.keep(tests.map(\.last), true) }
        }
        Divider()
        Button(text("delete"), systemImage: "trash", role: .destructive) { model.remove(runs) }
    }
}

/// Before there is any test: how the first one gets here.
private struct First: View {
    let settings: Settings

    var body: some View {
        VStack(spacing: 30) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112).accessibilityHidden(true)
            Text(verbatim: "peek pnpm test").font(.system(size: 30, weight: .semibold, design: .monospaced)).textSelection(.enabled)
            Form { Works(settings: settings) }
                .formStyle(.grouped)
                .scrollDisabled(true)
                .scrollContentBackground(.hidden)
                .frame(width: 380)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 30)
    }
}

private struct Card: View {
    let test: History.Test
    let picked: Bool
    /// It is run again right now.
    let runs: Bool
    /// Which of those with the same name.
    let from: String?
    let open: () -> Void
    @State private var skim = Skim()
    @State private var hovered = false

    var body: some View {
        let about = test.last.about
        Button(action: open) {
            VStack(alignment: .leading, spacing: 9) {
                picture
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if runs { ProgressView().controlSize(.mini) } else if test.isOpen { Failed() }
                        Text(test.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                        if let from { Text(from).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        if test.isKept { Image(systemName: "bookmark.fill").font(.system(size: 9)).foregroundStyle(.secondary).accessibilityLabel(text("kept")) }
                        Spacer(minLength: 0)
                        Text(when(test.last.start)).font(.callout.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                    }
                    if test.isOpen, let why = about.why {
                        Text(Reason.short(why)).font(.callout).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                    }
                }
                .padding(.horizontal, 3)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel([test.name, test.project, text(test.failed ? "failed" : "passed"), about.why.map(Reason.short), when(test.last.start)].compactMap(\.self).joined(separator: ", "))
    }

    private var picture: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.primary.opacity(hovered ? 0.08 : 0.05))
            if let image = skim.image {
                Image(decorative: image, scale: 2).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 6, style: .continuous)).padding(10)
            } else {
                Cover(record: test.last).padding(10)
            }
        }
        .aspectRatio(1.5, contentMode: .fit)
        .overlay(alignment: .bottomLeading) {
            if let part = skim.part {
                GeometryReader { Capsule().fill(Color.accentColor).frame(width: max($0.size.width * part, 3), height: 3) }.frame(height: 3).padding(.horizontal, 10).padding(.bottom, 4)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if test.last.about.lasted > 0 {
                Text(verbatim: clock(max(test.last.about.lasted, 1))).font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(.black.opacity(0.55), in: .capsule).padding(8)
            }
        }
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(picked ? Color.accentColor : .clear, lineWidth: 3) }
        .overlay {
            // The mouse goes through the run as it goes across the card.
            GeometryReader { area in
                Color.clear.contentShape(.rect).onContinuousHover { phase in
                    switch phase {
                    case .active(let at):
                        hovered = true
                        skim.go(test.last, to: min(max(at.x / area.size.width, 0), 1))
                    case .ended:
                        hovered = false
                        skim.end()
                    }
                }
            }
        }
    }
}

/// A run gone through quickly.
@Observable
final class Skim {
    private(set) var image: CGImage?
    private(set) var part: Double?
    @ObservationIgnored private var clip: Clip?
    @ObservationIgnored private var id = ""
    @ObservationIgnored private var due: Double?
    @ObservationIgnored private var isBusy = false

    func go(_ record: Record, to new: Double) {
        if id != record.id { (id, clip) = (record.id, nil) }
        due = new
        guard !isBusy else { return }
        isBusy = true
        Task {
            // Not each card that is passed by.
            if clip == nil {
                try? await Task.sleep(for: .milliseconds(120))
                if due != nil { clip = await Self.open(record) }
            }
            while let to = due, let clip, clip.frames.count > 1 {
                due = nil
                let made = await Self.read(clip, to)
                if ended { break }
                (image, part) = (made, to)
            }
            isBusy = false
        }
        ended = false
    }

    @ObservationIgnored private var ended = false

    func end() {
        (due, part, image, ended) = (nil, nil, nil, true)
    }

    @concurrent private static func open(_ record: Record) async -> Clip { Clip(record) }

    @concurrent private static func read(_ clip: Clip, _ part: Double) async -> CGImage? {
        clip.image(clip.frame(at: part * clip.length), side: 640)
    }
}

/// How a run ended, small.
struct Cover: View {
    let record: Record
    @State private var image: CGImage?
    /// There is nothing on it: the display slept.
    @State private var isBlank = false
    private static let all = NSCache<NSString, CGImage>()

    var body: some View {
        ZStack {
            if let image = image ?? Self.all.object(forKey: record.id as NSString) {
                Image(decorative: image, scale: 2)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 6, style: .continuous))
                    .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
            } else if isBlank {
                Image(systemName: "eye.slash").font(.system(size: 22)).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: record.id) {
            image = Self.all.object(forKey: record.id as NSString)
            guard image == nil else { return }
            let made = await Self.read(record.folder)
            isBlank = made == nil
            guard let made else { return }
            Self.all.setObject(made, forKey: record.id as NSString)
            image = made
        }
    }

    @concurrent private static func read(_ folder: URL) async -> CGImage? {
        guard let image = Reel.cover(folder), Look(image)?.isBlank != true else { return nil }
        return image
    }
}

// MARK: A test

private struct Page: View {
    let model: History
    let test: History.Test
    @Bindable var replay: ReplayModel
    @State private var wasAsked = false

    var body: some View {
        let about = replay.record.about
        HStack(alignment: .top, spacing: 24) {
            VStack(spacing: 16) {
                ReplayPictures(model: replay)
                if replay.picture != nil { Tools(model: replay) }
                HStack(spacing: 12) {
                    RoundControl(replay.isPlaying ? "pause.fill" : "play.fill", text(replay.isPlaying ? "pause" : "play")) { replay.toggle() }
                    Strip(model: replay)
                    if replay.other != nil {
                        RoundControl("rectangle.split.2x1", text(replay.isRetry ? "compare-before" : "compare"), on: replay.compares) { replay.compare() }
                            .disabled(replay.comparison == nil)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 18) {
                if let review = model.review {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "bubble.left.fill").foregroundStyle(Color.accentColor).accessibilityLabel(text("asks"))
                        Text(review.question ?? text("asks")).font(.title3.weight(.semibold)).textSelection(.enabled)
                    }
                }
                if let why = about.why { Why(why: why).id(replay.record.id) }
                if let line = replay.line { Code(line: line) }
                VStack(spacing: 10) {
                    TextField(text("note"), text: $replay.note, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(3...10)
                        .padding(11)
                        .background(.primary.opacity(0.05), in: .rect(cornerRadius: 12, style: .continuous))
                    Button { if model.review != nil { model.answer() } else { replay.hand() } } label: {
                        let asked = model.review != nil, says = replay.hasRemarks || replay.writing != nil
                        Label(
                            text(replay.handed ? (wasAsked ? "sent" : "exported") : asked ? (says ? "send" : "fine") : "hand"),
                            systemImage: replay.handed || asked && !says ? "checkmark" : asked ? "paperplane.fill" : "doc.on.clipboard")
                            .contentTransition(.symbolEffect(.replace))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.return, modifiers: .command)
                    .onChange(of: model.review != nil, initial: true) { _, now in if now { wasAsked = true } else if !replay.handed { wasAsked = false } }
                    .onChange(of: replay.handed) { _, now in if !now { wasAsked = model.review != nil } }
                }
            }
            .frame(width: 270)
        }
        .padding([.horizontal, .bottom], 22)
        .padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(test.name)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button(text("back-to-all"), systemImage: "chevron.left") { model.close() }.help(text("back-to-all"))
            }
            ToolbarItemGroup { tools }
        }
    }

    @ViewBuilder private var tools: some View {
        let run = replay.record, kept = run.about.isKept
        Menu(when(run.start)) {
            ForEach(test.runs.reversed()) { one in
                Toggle(isOn: Binding(get: { one.id == run.id }, set: { if $0 { model.show(one) } })) {
                    Label("\(when(one.start))   \(clock(one.about.lasted))", systemImage: one.about.passed == true ? "checkmark.circle" : "xmark.circle.fill")
                }
            }
        }
        .labelStyle(.titleOnly)
        .disabled(test.runs.count < 2)
        if model.retries[test.id] != nil {
            ProgressView().controlSize(.small).frame(width: 30)
        } else if model.canRetry(run) {
            Button(text("rerun"), systemImage: "arrow.clockwise") { model.retry(run) }.help(text("rerun"))
        }
        if test.isOpen {
            Button(text("settle"), systemImage: "checkmark.circle") { model.settle([test.last], true) }.help(text("settle"))
        }
        Button(text(kept ? "unkeep" : "keep"), systemImage: kept ? "bookmark.fill" : "bookmark") { model.keep([run], !kept) }
            .help(text(kept ? "unkeep" : "keep"))
        Button { replay.copyFilm() } label: {
            Label(text("export"), systemImage: replay.film == .done ? "checkmark" : "film").contentTransition(.symbolEffect(.replace))
        }
        .help(text("export"))
        Button(text("delete"), systemImage: "trash") { model.remove([run]) }.help(text("delete"))
    }
}

/// The time today, the day as well before that.
private func when(_ date: Date) -> String {
    if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
    let words = DateFormatter()
    (words.dateStyle, words.timeStyle, words.doesRelativeDateFormatting) = (.short, .short, true)
    return Calendar.current.isDateInYesterday(date) ? words.string(from: date) : date.formatted(.dateTime.month().day().hour().minute())
}

/// Why it failed; a click shows all that was said.
private struct Why: View {
    let why: String
    @State private var whole = false

    var body: some View {
        let short = Reason.short(why)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Failed()
                Text(short).font(.title3.weight(.semibold)).textSelection(.enabled)
            }
            if short != why {
                if whole {
                    ScrollView { Text(why).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 180)
                }
                Button { withAnimation(.snappy(duration: 0.2)) { whole.toggle() } } label: {
                    Image(systemName: "ellipsis").padding(.horizontal, 7).padding(.vertical, 5).background(.primary.opacity(0.07), in: .capsule).contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(text("whole"))
                .help(text("whole"))
            }
        }
    }
}

private struct Code: View {
    let line: Line

    var body: some View {
        Button { line.open() } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: "\(line.file.lastPathComponent):\(line.number)").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Text(line.text).font(.system(size: 12, design: .monospaced)).lineLimit(4).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(11)
            .background(.primary.opacity(0.05), in: .rect(cornerRadius: 12, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
    }
}

struct RoundControl: View {
    let symbol: String, label: String
    let on: Bool
    let act: () -> Void

    init(_ symbol: String, _ label: String, on: Bool = false, _ act: @escaping () -> Void) {
        (self.symbol, self.label, self.on, self.act) = (symbol, label, on, act)
    }

    var body: some View {
        Button(action: act) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(width: 34, height: 34)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(on ? .accentColor : nil).interactive(), in: .circle)
        .accessibilityLabel(label)
        .help(label)
    }
}
