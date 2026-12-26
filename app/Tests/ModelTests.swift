import CoreGraphics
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
