import AppKit
import Foundation
import Testing

@testable import PeekKit

nonisolated func near(_ a: Double, _ b: Double, _ by: Double = 0.01) -> Bool { abs(a - b) <= by }

@Suite struct SpringTests {
    @Test func comesToRestHoweverLongAFrameTakes() {
        for frame in [1.0 / 120, 1.0 / 60, 0.05] {
            var x = Moving(0)
            x.target = 100
            var steps = 0
            while x.step(frame, .place) { steps += 1 }
            #expect(x.value == 100)
            #expect(Double(steps) * frame < 1.5)
        }
    }

    @Test func aLongFrameIsManyShortOnes() {
        var long = Moving(0), short = Moving(0)
        long.target = 50
        short.target = 50
        _ = long.step(0.05, .place)
        for _ in 0..<10 { _ = short.step(0.005, .place) }
        #expect(near(long.value, short.value, 1e-6))
        #expect(near(long.velocity, short.velocity, 1e-4))
    }

    @Test func keepsItsSpeedWhenItsTargetChanges() {
        var x = Moving(0)
        x.target = 100
        for _ in 0..<8 { _ = x.step(1.0 / 120, .place) }
        let speed = x.velocity
        x.target = 0
        _ = x.step(1.0 / 1000, .place)
        #expect(near(x.velocity, speed, abs(speed) * 0.1))
    }
}

@Suite struct MovingRectTests {
    @Test func theCornerItIsHeldAtStaysAsItIsSized() {
        var rect = MovingRect(CGRect(x: 100, y: 100, width: 180, height: 400))
        rect.hold(CGPoint(x: 1, y: 0))
        rect.target = CGRect(x: -60, y: 100, width: 340, height: 214)
        while rect.step(1.0 / 120, place: .place, size: .size) {
            #expect(near(rect.rect.maxX, 280, 1e-6) && near(rect.rect.minY, 100, 1e-6))
        }
        #expect(rect.rect == CGRect(x: -60, y: 100, width: 340, height: 214))
    }

    @Test func heldElsewhereItGoesOnAsItMoves() {
        var rect = MovingRect(CGRect(x: 0, y: 0, width: 100, height: 100))
        rect.target = CGRect(x: 300, y: 50, width: 200, height: 300)
        for _ in 0..<6 { _ = rect.step(1.0 / 120, place: .place, size: .size) }
        let before = rect.rect
        rect.hold(CGPoint(x: 1, y: 1))
        #expect(near(rect.rect.minX, before.minX, 1e-6) && near(rect.rect.height, before.height, 1e-6))
        #expect(rect.target == CGRect(x: 300, y: 50, width: 200, height: 300))
    }
}

@Suite struct LayoutTests {
    let area = CGRect(x: 0, y: 80, width: 1440, height: 790)

    @Test func aTallWindowTakesTheRoomOfAWideOne() {
        let wide = Layout.picture(aspect: 1.6, size: 300, within: area)
        let tall = Layout.picture(aspect: 0.5, size: 300, within: area)
        #expect(near(wide.width * wide.height, tall.width * tall.height, 1200))
        #expect(Layout.picture(aspect: 0.2, size: 700, within: area).height <= area.height * 0.72 + 1)
    }

    @Test func restsInACornerWithItsMargin() {
        let size = CGSize(width: 340, height: 214)
        #expect(Layout.main(size, at: .corner(right: true, top: false), in: area)
            == CGRect(x: 1440 - 16 - 340, y: 96, width: 340, height: 214))
        #expect(Layout.main(size, at: .corner(right: false, top: true), in: area)
            == CGRect(x: 16, y: 870 - 16 - 214, width: 340, height: 214))
    }

    @Test func tabsLieAlongTheOuterEdge() {
        #expect(Layout.tabs(2) == 240 && Layout.tabs(9) == 360)
        // Between the picture and the edge it rests at.
        for top in [true, false] {
            let left = Layout.beside(tabs: true, top: top, in: area)
            let picture = Layout.main(CGSize(width: 340, height: 214), at: .corner(right: true, top: top), in: left)
            let edge = top ? area.maxY - picture.maxY : picture.minY - area.minY
            #expect(near(edge, Layout.margin + Layout.tabs + Layout.gap))
        }
        #expect(Layout.beside(tabs: false, top: true, in: area) == area)
    }

    @Test func putSomewhereItsNearestEdgesStayAsItsShapeChanges() {
        let at = CGRect(x: 900, y: 500, width: 340, height: 214)
        let place = Layout.rest(at, velocity: .zero, in: area, free: true) { _ in false }
        let tall = Layout.main(CGSize(width: 180, height: 400), at: place, in: area)
        #expect(near(tall.maxX, at.maxX, 1) && near(tall.maxY, at.maxY, 1))
        #expect(area.contains(Layout.main(CGSize(width: 180, height: 700), at: place, in: area)))
    }

    @Test func tabsSayTheirProjectWhereTheTestAloneIsNotEnough() {
        #expect(Tab.labels(["app · form", "app · list"]) == ["form", "list"])
        #expect(Tab.labels(["app · form", "web · form", "web · list"]) == ["app · form", "web · form", "list"])
        #expect(Tab.labels(["Safari"]) == ["Safari"])
    }

    @Test func letGoItGlidesToTheCornerItIsThrownTo() {
        let at = CGRect(x: 900, y: 200, width: 340, height: 214)
        let rest = { (v: CGVector, free: Bool) in
            Layout.rest(at, velocity: v, in: area, free: free) { _ in true }
        }
        #expect(rest(.zero, false) == .corner(right: true, top: false))
        #expect(rest(CGVector(dx: -5000, dy: 3000), false) == .corner(right: false, top: true))
        guard case .free(let x, let y) = rest(.zero, true) else { return #expect(Bool(false)) }
        let back = Layout.main(at.size, at: .free(x: x, y: y), in: area)
        #expect(near(back.minX, 900, 1) && near(back.minY, 200, 1))
    }

    @Test func pushedOverTheSideItGoesBehindIt() {
        let at = CGRect(x: 1440 - 100, y: 200, width: 340, height: 214)
        let rest = { (tucks: Bool) in Layout.rest(at, velocity: .zero, in: area, free: false) { _ in tucks } }
        guard case .tucked(.right, let y) = rest(true) else { return #expect(Bool(false)) }
        #expect(near(Layout.main(at.size, at: .tucked(.right, y: y), in: area).minX, 1440 - Layout.tab))
        #expect(rest(false) == .corner(right: true, top: false))
    }

    @Test func pastItsLimitsItGivesWayLessAndLess() {
        let limits = 100.0...200.0
        #expect(Layout.rubber(150, limits) == 150)
        let a = Layout.rubber(220, limits), b = Layout.rubber(300, limits)
        #expect(a > 200 && a < 220 && b > a && b < 240)
    }
}

nonisolated let windows = #"{"frame":[100,200,390,844],"parts":[[5,[0,0,390,844]],[6,[10,20.5,100,60]]]}"#
nonisolated let scene = Scene(try? JSONSerialization.jsonObject(with: Data(windows.utf8)))!

@Suite struct SessionTests {
    func run(_ s: inout Sessions, _ run: Int32, _ title: String = "app · form", pid: Int32? = nil) {
        s.hear(.run(run, title: title, folder: "/app"))
        if let pid { s.hear(.app(run: run, pid: pid, title: title, front: false, scene)) }
    }

    @Test func aRunKeepsItsPlaceThroughItsAppsAndItsEnd() {
        var s = Sessions()
        run(&s, 10, pid: 100)
        s.hear(.app(run: 10, pid: 101, title: "", front: false, scene))
        s.ended(100)
        #expect(s.all.count == 1 && s.all[0].pid == 101 && s.all[0].helped)
        s.hear(.end(10, code: 1, why: "expected 3"))
        s.ended(101)
        s.ended(10)
        #expect(s.all[0].phase == .failed("expected 3") && s.all[0].pid == nil)
    }

    @Test func theSameTestAgainTakesTheLastRunsPlace() {
        var s = Sessions()
        run(&s, 10, pid: 100)
        s.hear(.end(10, code: 1, why: nil))
        let id = s.all[0].id
        run(&s, 11)
        #expect(s.all.count == 1 && s.all[0].id == id && s.all[0].phase == .running)
        // Two at once are two.
        run(&s, 12)
        #expect(s.all.count == 2)
    }

    @Test func theOneShownStaysUntilItGoesOrAnotherIsChosen() {
        var s = Sessions()
        run(&s, 10, "a", pid: 100)
        run(&s, 11, "b", pid: 101)
        run(&s, 12, "c", pid: 102)
        #expect(s.main?.title == "a")
        s.choose(s.all[1].id)
        #expect(s.main?.title == "b")
        // Over, it is still looked at.
        s.hear(.end(11, code: 1, why: nil))
        #expect(s.main?.title == "b")
        // Gone, the next that runs is shown.
        s.close(s.all[1].id)
        #expect(s.main?.title == "a")
        s.hear(.front(pid: 102, true))
        #expect(s.main?.title == "c")
    }

    @Test func aTestThatOpensIsShownUnlessOneThatRunsIs() {
        var s = Sessions()
        run(&s, 10, "a", pid: 100)
        s.hear(.end(10, code: 1, why: nil))
        run(&s, 11, "b")
        #expect(s.main?.title == "a")
        s.hear(.app(run: 11, pid: 101, title: "b", front: false, scene))
        #expect(s.main?.title == "b")
        run(&s, 12, "c", pid: 102)
        #expect(s.main?.title == "b")
    }

    @Test func aStoppedRunHasNotFailed() {
        var s = Sessions()
        run(&s, 10, pid: 100)
        s.hear(.end(10, code: 143, why: "error: stopped"))
        #expect(s.all.isEmpty)
    }

    @Test func aClosedRunStaysClosed() {
        var s = Sessions()
        run(&s, 10, pid: 100)
        s.close(s.all[0].id)
        s.hear(.app(run: 10, pid: 101, title: "", front: false, scene))
        #expect(s.all.isEmpty)
        s.hear(.end(10, code: 0, why: nil))
        #expect(s.all.isEmpty)
    }

    @Test func aRunOrAnAppThatIsGoneWithoutAWordGoes() {
        var s = Sessions()
        run(&s, 10, pid: 100)
        s.watch(pid: 200, title: "Editor")
        s.ended(200)
        s.ended(10)
        #expect(s.all.isEmpty)
    }

    @Test func openedLatePeekStillKnowsTheRun() {
        var s = Sessions()
        s.hear(.app(run: 10, pid: 100, title: "app · form", front: true, scene))
        #expect(s.all.count == 1 && s.all[0].title == "app · form" && s.all[0].front)
    }
}

@Suite struct WireTests {
    @Test func readsWhatTheCommandWrites() {
        let read = { (text: String) in Message(Data(text.utf8)) }
        #expect(read(#"{"kind":"run","run":7,"title":"计数","folder":"/x"}"#) == .run(7, title: "计数", folder: "/x"))
        #expect(read(#"{"kind":"end","run":7,"code":1,"why":null}"#) == .end(7, code: 1, why: nil))
        let app = ##"{"kind":"app","run":7,"pid":9,"title":"t","front":false,"scene":\##(windows)}"##
        #expect(read(app) == .app(run: 7, pid: 9, title: "t", front: false, scene))
        #expect(scene.parts.map(\.context) == [5, 6] && scene.parts[1].frame.minX == 10)
        #expect(read(#"{"kind":"front","pid":9,"front":true}"#) == .front(pid: 9, true))
        #expect(read("no") == nil && read(#"{"kind":"end"}"#) == nil)
    }

    @Test func oneListensAndADeadOnesPlaceIsTaken() async throws {
        let folder = URL(filePath: "/tmp/pk-\(getpid())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = Wire(folder: folder), second = Wire(folder: folder)
        #expect(first.listen { _ in })
        #expect(!second.listen { _ in })
        first.stop()
        try await Task.sleep(for: .milliseconds(50))
        #expect(second.listen { _ in })
        second.stop()
        #expect(!second.tell(1, .front))
    }

    @Test func readsAProcesssArguments() {
        var bytes: [UInt8] = [2, 0, 0, 0] + Array("/bin/x".utf8) + [0, 0, 0]
        for word in ["x", "--headless", "PWD=/a/counter", "B=1"] { bytes += Array(word.utf8) + [0] }
        let start = Start(bytes: bytes[...])
        #expect(start.arguments == ["x", "--headless"] && start.environment == ["PWD=/a/counter", "B=1"])
        #expect(!Start(getpid()).arguments.isEmpty)
    }
}

private let phone = Device(id: "A1", name: "Phone"), tablet = Device(id: "B2", name: "Tablet")

extension Sessions {
    /// All that there are are used.
    fileprivate mutating func use(_ devices: [Device], busy: Set<String>) {
        see(devices, used: Set(devices.map(\.id)), busy: busy)
    }
}

@Suite struct DeviceTests {
    @Test func aDeviceInUseHasASessionUntilItIsLeft() {
        var s = Sessions()
        s.use([phone], busy: [])
        #expect(s.main?.device == "A1" && s.main?.title == "Phone" && s.all[0].run == 0)
        s.use([phone], busy: ["A1"])
        #expect(s.all.count == 1)
        s.setFront(s.all[0].id, true)
        s.use([], busy: [])
        #expect(s.all.count == 1, "not out of the person's hands")
        s.setFront(s.all[0].id, false)
        s.use([], busy: [])
        #expect(s.all.isEmpty)
    }

    @Test func aRunTakesTheDeviceItNamesAsItIs() {
        var s = Sessions()
        s.use([phone, tablet], busy: [])
        let id = s.all[1].id
        s.hear(.run(9, title: "app · buy", folder: "/app", device: "tablet"))
        s.use([phone, tablet], busy: ["A1"])
        #expect(s.all.count == 2 && s.all[1].id == id && s.all[1].run == 9 && s.all[1].title == "app · buy")
        s.hear(.end(9, code: 1, why: "no such element"))
        #expect(s.all[1].phase == .failed("no such element") && s.all[1].device == "B2")
        // Used again, it has a picture of its own beside how the run left it.
        s.use([phone, tablet], busy: [])
        #expect(s.all.count == 3)
    }

    @Test func aRunThatNamesNoneTakesTheOnlyBusyOne() {
        var s = Sessions()
        s.hear(.run(9, title: "app · buy", folder: "/app", device: ""))
        s.use([phone, tablet], busy: ["A1", "B2"])
        #expect(s.all.first { $0.run == 9 }?.source == nil, "it could be either")
        s.use([phone, tablet], busy: ["B2"])
        #expect(s.all.first { $0.run == 9 }?.device == "B2" && s.all.count == 2)
        // One that drives no device takes none.
        s.hear(.run(10, title: "app · form", folder: "/app"))
        s.use([phone, tablet], busy: ["A1"])
        #expect(s.all.first { $0.run == 10 }?.source == nil)
    }

    @Test func aRunHasWhatItStarted() {
        var s = Sessions()
        s.hear(.run(9, title: "app · shop", folder: "/app"))
        let page = { (id: String) in Device(id: id, name: "Chromium", kind: .page, run: 9) }
        s.see([phone, page("p1"), page("p2")], used: [], busy: [])
        #expect(s.all.count == 1 && s.all[0].device == "p1" && s.all[0].others.map(\.source) == [.device("p2")])
        // The next takes its place when it goes; the last leaves the run.
        s.see([page("p2")], used: [], busy: [])
        #expect(s.all[0].device == "p2" && s.all[0].others.isEmpty)
        s.see([], used: [], busy: [])
        #expect(s.all[0].source == nil && s.all[0].phase == .running)
    }

    @Test func aRunSaysLaterWhichItDrives() {
        var s = Sessions()
        s.hear(.run(9, title: "app · shop", folder: "/app"))
        s.see([phone, tablet], used: [], busy: [])
        #expect(s.all[0].source == nil)
        s.hear(.drives(9, device: "B2"))
        s.see([phone, tablet], used: [], busy: [])
        #expect(s.all.count == 1 && s.all[0].device == "B2")
        var emulator = phone
        emulator.kind = .android
        s.hear(.run(10, title: "app · pay", folder: "/app", device: "android"))
        s.see([emulator, tablet], used: [], busy: [])
        #expect(s.all.last?.device == "A1", "the only one of its kind")
    }

    @Test func aRunHasOneAppAfterAnother() {
        var s = Sessions()
        s.hear(.run(9, title: "app · all", folder: "/app"))
        for pid: Int32 in [21, 22, 23] { s.hear(.app(run: 9, pid: pid, title: "App", front: false, scene)) }
        #expect(s.all.count == 1 && s.all[0].pid == 21 && s.all[0].others.count == 2)
        s.ended(22)
        s.ended(21)
        #expect(s.all[0].pid == 23 && s.all[0].helped && s.all[0].others.isEmpty)
        s.hear(.end(9, code: 0, why: nil))
        #expect(s.all[0].phase == .passed)
    }

    @Test func aFilmIsTakenApartWhereverItIsCut() {
        let units = [Data([0x67, 1, 2]), Data([0x68, 0, 0, 3]), Data([0x65, 9, 0, 7]), Data([0x41, 5])]
        let film = units.reduce(Data()) { $0 + [0, 0, 0, 1] + $1 }
        for size in 1...film.count {
            var all = Units(), found: [Data] = []
            for from in stride(from: 0, to: film.count, by: size) { found += all.add(film[from..<min(from + size, film.count)]) }
            #expect(found + all.rest() == units, "in pieces of \(size)")
            #expect(all.rest().isEmpty && all.add(Data([0, 0, 0, 1])).isEmpty, "each once")
        }
        // Cut short by a pause, it comes whole after all.
        var all = Units()
        #expect(all.add(Data([0, 0, 1, 0x65, 9])).isEmpty && all.rest() == [Data([0x65, 9])])
        #expect(all.add(Data([8, 0, 0, 1])) == [Data([0x65, 9, 8])])
    }

    @Test func androidSaysWhatItHas() {
        #expect(Android.serials("emulator-5554\tdevice\nR5CT\toffline\nR6\tdevice\n") == ["emulator-5554", "R6"])
        #expect(AndroidScreen.size("cur=1080x2400\n") == CGSize(width: 1080, height: 2400) && AndroidScreen.size("") == nil)
        #expect(AndroidScreen.film(CGSize(width: 1080, height: 2400)) == CGSize(width: 720, height: 1600))
        #expect(Android.serial(["/sdk/emulator/qemu-system-aarch64", "-avd", "A", "-port", "5560"]) == "emulator-5560")
        #expect(Android.serial(["node", "-port", "5560"]) == nil)
    }

    @Test func aBrowserIsKnownByHowItWasStarted() {
        #expect(Pages.port(["chrome", "--headless", "--remote-debugging-port=9222"]) == .number(9222))
        #expect(Pages.port(["chrome", "--headless=new", "--remote-debugging-port=0", "--user-data-dir=/t/a b"]) == .file("/t/a b/DevToolsActivePort"))
        #expect(Pages.port(["chrome", "--remote-debugging-port=9222"]) == nil, "it has a window")
        #expect(Pages.port(["chrome", "--headless", "--type=renderer", "--remote-debugging-port=9222"]) == nil)
        let page = { (url: String, socket: String) in ["type": "page", "url": url, "webSocketDebuggerUrl": socket] }
        let list = { try! JSONSerialization.data(withJSONObject: $0) }
        #expect(PageScreen.page(list([page("about:blank", "ws://127.0.0.1:1/a"), page("http://x/", "ws://127.0.0.1:1/b")]))?.path() == "/b")
        #expect(PageScreen.page(list([page("http://x/", "ws://elsewhere.com/a")])) == nil, "only this Mac")
    }

    @Test func egoSaysWhatItsAgentsHave() {
        let word = { (text: String) in EgoLine.word(Data(text.utf8)) { _ in Decoder() } }
        guard case .spaces(let all) = word("""
            {"spaces": [{"id": 0, "name": "Mine", "ownership": "user"}, {"id": 3, "name": "trip", "ownership": "agent", "recentTabTitles": ["Flights"]},
            {"id": 4, "name": "", "ownership": "agentDelegatedToUser"}]}
            """) else { return #expect(Bool(false)) }
        #expect(all == [.init(id: 3, name: "trip", isYours: false, titles: ["Flights"]), .init(id: 4, name: "ego", isYours: true, titles: [])])
        guard case .tabs(3, "b") = word(#"{"space": 3, "tabs": [{"targetId": "a", "active": false}, {"targetId": "b", "active": true}]}"#),
            case .tabs(3, nil) = word(#"{"space": 3, "tabs": null}"#),
            case .answer(101, "s") = word(#"{"id": 101, "result": {"sessionId": "s"}}"#),
            case .left("s") = word(#"{"method": "Target.detachedFromTarget", "params": {"sessionId": "s"}}"#),
            word("{") == nil, word(#"{"method": "Page.screencastVisibilityChanged", "sessionId": "s"}"#) == nil
        else { return #expect(Bool(false)) }
    }

    @Test func anAgentsSpaceIsNoRuns() {
        var sessions = Sessions()
        var space = Device(id: "ego-3", name: "trip", kind: .space)
        sessions.hear(.run(7, title: "a", folder: "/p", device: ""))
        sessions.hear(.run(8, title: "b", folder: "/p", device: "trip"))
        sessions.see([space], used: ["ego-3"], busy: ["ego-3"])
        #expect(sessions.all.first { $0.device == "ego-3" }?.run == 0)
        space.isYours = true
        sessions.see([space], used: ["ego-3"], busy: ["ego-3"])
        #expect(sessions.all.first { $0.device == "ego-3" }?.isYours == true)
    }

    @Test func aDeviceIsShownWhileItIsUsed() {
        var uses = Uses()
        let start = Date(timeIntervalSince1970: 1000)
        let ids = { (last: Double, now: Double, busy: Bool) in
            uses.shown([.init(id: "A1", last: start + last, busy: busy)], at: start + now).map(\.id)
        }
        #expect(ids(0, 10, false) == ["A1"])
        #expect(ids(0, 1000, false) == [])
        #expect(ids(0, 1000, true) == ["A1"])
        uses.close("A1")
        #expect(uses.shown([.init(id: "A1", last: start + 5, busy: true)], at: start + 6).isEmpty)
        // Left alone, then used again.
        #expect(uses.shown([.init(id: "A1", last: start + 5, busy: false)], at: start + 500).isEmpty)
        #expect(uses.shown([.init(id: "A1", last: start + 600, busy: false)], at: start + 601).count == 1)
        // What a run did last is not a new use; what comes after it is.
        uses.end("A1", at: start + 700)
        #expect(uses.shown([.init(id: "A1", last: start + 700.5, busy: false)], at: start + 702).isEmpty)
        #expect(uses.shown([.init(id: "A1", last: start + 705, busy: false)], at: start + 706).count == 1)
        uses.keep("A1")
        #expect(uses.shown([.init(id: "A1", last: start, busy: false)], at: start + 9999).count == 1)
    }

    @Test func argentSaysWhatItHas() {
        let uses = Argent.uses(["devices": [
            ["id": "A1", "platform": "ios", "lastUsedAt": 5000.0, "busy": true],
            ["id": "macos-app-x", "platform": "macos", "lastUsedAt": 5000.0, "busy": false],
        ]])
        #expect(uses == [.init(id: "A1", last: Date(timeIntervalSince1970: 5), busy: true)])
        #expect(Argent.open(["services": [
            "SimulatorServer:A1": ["state": "RUNNING"], "SimulatorServer:B2": ["state": "ERROR"],
            "AXService:C3": ["state": "RUNNING"], "ChromiumCdp:chromium-cdp-9222": ["state": "RUNNING"],
        ]]) == ["a1", "chromium-cdp-9222"])
        let m: [String: Any] = [
            "udid": "FEF31C32-6777-426A-AD98-F0F31F263155", "streamUrl": "http://127.0.0.1:5/stream.mjpeg?screen=3",
            "wsUrl": "ws://127.0.0.1:5/ws", "foldable": true, "activeScreen": 3,
        ]
        #expect(Argent.link(m) != nil)
        #expect(Argent.link(m.merging(["wsUrl": "ws://elsewhere.com/ws"]) { $1 }) == nil, "only this Mac")
    }

    @Test func aTurnedScreenIsTouchedWhereItShows() {
        // The upper left corner as it is read.
        let corner = CGPoint(x: 0, y: 0)
        #expect(Turn.none.onScreen(corner) == corner)
        #expect(Turn.right.onScreen(corner) == CGPoint(x: 0, y: 1) && Turn.right.lowerEdge == "right")
        #expect(Turn.left.onScreen(corner) == CGPoint(x: 1, y: 0) && Turn.left.lowerEdge == "left")
        #expect(Turn(interface: 1) == .none && Turn(interface: 2) == .half && Turn(interface: 3) == .right && Turn(interface: 4) == .left)
    }

    @Test func keysAreNamedAsDevicesDo() {
        #expect(Key(code: 0, characters: "a").usage == 4 && Key(code: 6).usage == 29)
        #expect(Key(code: 29).usage == 39 && Key(code: 36).usage == 40 && Key(code: 82).usage == 98)
        #expect(Key(code: 0, characters: "a").text == "a" && Key(code: 51, characters: "\u{7f}").name == "Backspace")
        #expect(Key(code: 122, characters: "\u{F704}").name == nil)
    }
}

@Suite struct HoldTests {
    @Test func onlyWhatGivesTheOrdersIsHeld() {
        // peek 10 → sh 11 → test 12 → app 20; test 12 → server 13.
        let parents: [Int32: Int32] = [10: 1, 11: 10, 12: 11, 13: 12, 20: 12, 21: 20, 30: 1]
        #expect(Holds.runners(10, apps: [20], parents: parents) { _ in "" } == [11, 12])
        #expect(Holds.runners(10, apps: [], parents: parents) { $0 == 13 ? "adb" : "node" } == [11, 12, 20, 21], "all, for a device")
    }

    @Test @MainActor func anAppInFrontIsHeldUntilItGoesBack() {
        var told: [String] = []
        let holds = Holds(runners: { _ in [12] }, tell: { told.append($1); return true })
        holds.front(10, true)
        holds.front(10, true)
        #expect(told == ["touched", "hold 12"] && holds.held == [10])
        holds.front(10, false)
        #expect(told.last == "go" && holds.held.isEmpty && holds.touched == [10])
        // Let go by hand in front, it stays so; held by hand, too.
        holds.front(10, true)
        holds.toggle(10)
        #expect(holds.held.isEmpty)
        holds.front(10, false)
        holds.toggle(10)
        holds.front(10, true)
        holds.front(10, false)
        #expect(holds.held == [10])
    }
}

@Suite struct ReplayTests {
    @Test func aClipLeavesOutWhatIsNotTheTest() {
        let frames = Clip.cut([0, 100, 5100, 7000, 9000], end: 10000, holds: [6000...8000])
        // The one while it was held is not there, nor is that time.
        #expect(frames.map(\.picture) == [0, 1, 2, 4])
        #expect(frames.map(\.lasted) == [0.1, 5, 1.9, 1])
        #expect(frames.map(\.shown) == [0.1, 0.6, 0.6, 1.6])
        #expect(abs(frames[3].start - 1.3) < 1e-9)
        #expect(Clip.cut([], end: 0, holds: []).isEmpty)
    }

    /// A picture with a word at a place.
    func look(_ word: Int, clock: UInt8 = 0) -> Look {
        var cells = [UInt8](repeating: 200, count: 20 * 40 * 3)
        cells[0] = clock
        for x in 5..<9 { cells[(20 * 20 + x) * 3] = UInt8(word * 40) }
        return Look(width: 20, height: 40, cells: cells)
    }

    @Test func twoRunsPartWhereOneLooksOtherwise() {
        let stays = { (look: Look) in (look: look, lasted: 1.0) }
        let then = [look(0), look(1), look(2), look(3)]
        let same = Comparison(then.map(stays), then, failed: false)
        #expect(same.differences.isEmpty && same.beside == [0, 1, 2, 3])
        // Slower, with something that flies by, and then another word.
        let now: [(look: Look, lasted: Double)] = [stays(look(0)), (look(5), 0.1), stays(look(1)), stays(look(4)), stays(look(3))]
        let one = Comparison(now, then, failed: true)
        #expect(one.differences == [3] && one.beside[3] == 2 && one.beside[4] == 3)
        #expect(now[3].look.places(now[3].look.changed(from: then[2])) == [CGRect(x: 0.25, y: 0.5, width: 0.2, height: 0.025)])
        #expect(Comparison([look(6), look(1), look(2)].map(stays), [look(1), look(2)], failed: false).differences.isEmpty, "seen late")
        // It stops where the other went on.
        let short = Comparison([look(0), look(1)].map(stays), then, failed: true)
        #expect(short.differences == [1] && short.beside[1] == 2)
        // A phone's clock is another each time.
        #expect(Comparison([stays(look(0, clock: 255))], [look(0)], top: 2, failed: false).differences.isEmpty)
        #expect(Comparison([], then, failed: true).differences.isEmpty)
        #expect(look(1).isLike(look(1), top: 0) && !look(1).isLike(look(2), top: 0) && look(1).distance(from: look(2)) == look(1).changed(from: look(2)).count)
        #expect(look(0, clock: 255).isLike(look(0), top: 2) && !look(0, clock: 255).isLike(look(0), top: 0))
    }

    @Test func onlyTheLastRunsAreKept() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "peek-records-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let records = Records(folder: folder), now = Date.now, ms = now.timeIntervalSince1970 * 1000
        func add(_ ago: Double, _ passed: Bool?, key: String = "a", touched: Bool = false) -> Record {
            var about = Record.About(title: key, key: key, start: ms - ago * 1000)
            about.passed = passed
            about.touched = touched
            return records.begin(about, run: 1)!
        }
        _ = add(50, true); let first = add(40, true); _ = add(35, false); let second = add(30, true, touched: true)
        let last = add(20, false), live = add(1, nil)
        _ = add(100, nil); _ = add(20 * 86400, true, key: "old")
        await records.tidy(begun: now - 10, limits: .init(runs: 2), now: now)
        #expect(records.all().map(\.about.start) == [last, second, first].map(\.about.start))
        #expect(FileManager.default.fileExists(atPath: live.folder.path), "one that runs")
        #expect(records.passed(before: last)?.about.start == first.about.start, "not one the person had a hand in")
    }

    /// Pictures of a word that moves, some taller, in a run's folder.
    func record(_ records: Records, _ key: String, start: Double, count: Int, passed: Bool = true) throws -> Record {
        var about = Record.About(title: "toy · \(key)", key: key, start: start)
        about.end = start + Double(count) * 200
        about.passed = passed
        let record = try #require(records.begin(about, run: 1))
        for i in 0..<count {
            let size = CGSize(width: 300, height: i % 7 == 3 ? 500 : 201)
            let context = try #require(CGContext(
                data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(CGColor(srgbRed: 0.9, green: 0.9, blue: 1, alpha: 1))
            context.fill(CGRect(origin: .zero, size: size))
            context.setFillColor(CGColor(srgbRed: 0.2, green: 0.2, blue: 0.3, alpha: 1))
            context.fill(CGRect(x: Double(i * 5 % 250), y: 40, width: 40, height: 40))
            let rep = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
            try rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])?
                .write(to: record.folder.appending(path: "\(Int(start) + i * 200).jpg"))
        }
        return record
    }

    @Test func picturesAreTheSameFromTheVideo() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "peek-reel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let one = try record(Records(folder: folder), "a", start: Recording.now - 60000, count: 70)
        let open = Reel(one.folder), pictures = open.times.indices.map { open.image($0) }, was = one.bytes
        try await Reel.wind(one.folder)
        #expect(Reel.files(one.folder).isEmpty && one.bytes < was / 4)
        let reel = Reel(one.folder)
        #expect(reel.times == open.times)
        for i in [0, 1, 3, 40, 69, 69, 31, 30, 10] {
            for image in [reel.image(i), open.image(i)] {
                let now = try #require(image), then = try #require(pictures[i])
                #expect(now.width == then.width && now.height == then.height)
                #expect(try #require(Look(now)).changed(from: try #require(Look(then))).isEmpty, "\(i)")
            }
        }
        #expect(Reel.cover(one.folder)?.height == 201)
        try await Reel.wind(one.folder)
        #expect(Reel(one.folder).times.count == 70, "once is enough")
    }

    @Test func whatIsKeptStaysAndWhatIsRemovedComesBack() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "peek-kept-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let records = Records(folder: folder), now = Recording.now
        let old = try record(records, "a", start: now - 40 * 86_400_000, count: 1), other = try record(records, "b", start: now - 39 * 86_400_000, count: 1)
        let new = try record(records, "a", start: now, count: 1)
        records.change(old) { $0.kept = true }
        await records.tidy(begun: .now)
        #expect(records.all().map(\.id) == [new.id, old.id] && !FileManager.default.fileExists(atPath: other.folder.path))
        await records.tidy(begun: .now, limits: .init(bytes: 0))
        #expect(records.all().map(\.id) == [old.id])
        let moved = records.putAway([old])
        #expect(records.all().isEmpty)
        await records.tidy(begun: .now)
        records.bringBack(moved)
        #expect(records.all().first?.about.isKept == true)
        #expect(old.about.project == "toy" && old.about.name == "a")
    }

    @Test func keyPicturesAreWhereSomethingChanged() {
        let frame = { (n: Int, lasted: Double) in (look: self.look(n), lasted: lasted) }
        let blank = (look: Look(width: 20, height: 40, cells: [UInt8](repeating: 255, count: 2400)), lasted: 1.0)
        #expect(Moments.pick([blank, frame(1, 1), frame(2, 0.05), frame(3, 0.5), frame(3, 2), frame(4, 0.1)]) == [1, 3, 5])
        #expect(Moments.pick([frame(1, 1), frame(1, 1)]) == [1], "one, and that how it ended")
        #expect(Moments.pick([blank]) == [0] && Moments.pick([]).isEmpty)
        let many = Moments.pick((0..<200).map { frame($0 % 2, 3) })
        #expect(many.count == 24 && many.first == 0 && many.last == 199 && many == many.sorted())
    }

    @Test func whatIsDrawnIsAsLargeOnAnyPicture() {
        let words = Drawing(shape: .words(CGPoint(x: 0.95, y: 0.98), "too far to the right, and down"))
        for size in [CGSize(width: 900, height: 600), CGSize(width: 370, height: 800)] {
            let r = words.bounds(size)
            #expect(CGRect(origin: .zero, size: size).contains(r), "\(r) of \(size)")
        }
        let size = CGSize(width: 400, height: 200), box = Drawing(shape: .box(CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)))
        #expect(box.isAt(CGPoint(x: 100, y: 100), size) && !box.isAt(CGPoint(x: 200, y: 100), size), "by its edge")
        #expect(box.moved(0.1, 0).bounds(size).minX == 140)
        #expect(clock(5.6) == "0:06" && clock(61) == "1:01" && clock(3661) == "1:01:01")
        var about = Record.About(title: "a", key: "a", start: 1000)
        (about.end, about.holds) = (11000, [3000...7000])
        #expect(about.lasted == 6 && about.passed(at: 5000) == 2)
    }

    @Test func theTestAnAgentMeans() {
        let one = { (title: String, start: Double, copy: String?, passed: Bool) -> Record in
            var about = Record.About(title: title, key: title + (copy ?? ""), start: start)
            (about.passed, about.repo) = (passed, Repo(name: String(title.prefix { $0 != " " }), copy: copy))
            return Record(folder: URL(filePath: "/x/\(start)"), about: about)
        }
        let here = URL(filePath: #filePath).deletingLastPathComponent().path, repo = Repo.of(here)!
        let all = [one("shop · form", 5, nil, true), one("\(repo.name) · form", 4, "elsewhere", false), one("\(repo.name) · form", 3, repo.copy, true), one("\(repo.name) · find", 2, repo.copy, false)]
        #expect(Report.pick(all, "FORM", in: here)?.about.start == 3, "of this checkout")
        #expect(Report.pick(all, nil, in: here)?.about.start == 3)
        #expect(Report.pick(all, "fin", in: here)?.about.start == 2, "a part of its name")
        #expect(Report.pick([all[0]], "form", in: here)?.about.start == 5 && Report.pick([all[0]], nil, in: here) == nil)
        let list = Report.list(all, in: here).split(separator: "\n")
        #expect(list.count == 3 && list[0].hasPrefix("failed") && list[0].contains("[elsewhere]") && list[2].hasPrefix("passed"))
        #expect(Report.list(all, in: "/nowhere").hasPrefix("!"))
        #expect(Message(Data(#"{"kind":"ask","from":7,"what":"review","name":"form","folder":"/x","question":"ok?"}"#.utf8))
            == .ask(Ask(from: 7, what: .review, name: "form", folder: "/x", question: "ok?")))
    }

    @Test func whyInFewWords() {
        words = Bundle(path: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../Resources/en.lproj").path) ?? .main
        defer { words = .main }
        #expect(Reason.short("`text:2/3` showing never happened in 5000 ms; on screen: [\"Mac\"]") == "text:2/3 never appeared")
        #expect(Reason.short("id:tsx-panel (true) never happened: [\"a\",\"b\"]") == "id:tsx-panel never appeared")
        #expect(Reason.short("no pressable view matches `id:pane-1`; on screen: [\"Mac\"]") == "id:pane-1 not found")
        #expect(Reason.short("`text:web` matches 2 pressable views: say which (`text:web >> nth=0`)") == "text:web matches 2")
        #expect(Reason.short("expected 0 to be 1") == "Expected 1, got 0")
        #expect(Reason.short("not a function") == "not a function")
    }

    @Test func copiesOfAProjectAreOneProject() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "peek-repo-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = FileManager.default
        try files.createDirectory(at: folder.appending(path: "shop/.git/worktrees/x"), withIntermediateDirectories: true)
        try files.createDirectory(at: folder.appending(path: "shop-fix/desktop"), withIntermediateDirectories: true)
        try "gitdir: \(folder.path)/shop/.git/worktrees/x\n".write(to: folder.appending(path: "shop-fix/.git"), atomically: true, encoding: .utf8)
        #expect(Repo.of(folder.appending(path: "shop").path) == Repo(name: "shop"))
        #expect(Repo.of(folder.appending(path: "shop-fix/desktop").path) == Repo(name: "shop", copy: "shop-fix"))

        // The line it failed at.
        try "a\n  await press('Pay')\n".write(to: folder.appending(path: "shop-fix/desktop/buy.test.ts"), atomically: true, encoding: .utf8)
        var about = Record.About(title: "shop-fix · buy", key: folder.path + "/shop-fix/desktop\nshop-fix · buy", start: 0)
        about.at = "buy.test.ts:2"
        #expect(Line(about)?.text == "await press('Pay')")
        about.at = "buy.test.ts:9"
        #expect(Line(about) == nil)

        // Failed in one copy, and passed in another since: nothing to do.
        let records = Records(folder: folder.appending(path: "records"))
        for (copy, start, passed) in [("shop-fix/desktop", 1000.0, false), ("shop", 2000, true)] {
            var about = Record.About(title: "\(copy) · buy", key: folder.path + "/\(copy)\n· buy", start: start)
            about.passed = passed
            _ = records.begin(about, run: 1)
        }
        let history = History(records, films: folder)
        history.reload()
        #expect(history.projects == [.init(id: "shop", open: 0)] && history.tests.count == 2)
    }
}
