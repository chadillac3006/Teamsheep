import XCTest
@testable import TSProto

/// How a TeamSpeak 6 server takes connections that come often, twice or from elsewhere: what the reconnecting is built on.
/// Only against a server of our own (TS_LAB, see scripts/test-server.sh); it prints what it finds.
final class ServerMannersTests: XCTestCase {
    private final class One: TsClientListener {
        private let lock = NSLock()
        private var _up = false, _down = false, _why = "", _refusal = "", _answers = 0, _silences = 0
        func with<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
        var up: Bool { with { _up } }
        var down: Bool { with { _down } }
        var why: String { with { _why } }
        var refusal: String { with { _refusal } }
        var answers: Int { with { _answers } }
        var silences: Int { with { _silences } }
        func onLineDown(_ down: Bool) { with { if down { _silences += 1 } } }
        func onConnected(clientId: Int) { with { _up = true } }
        func onDisconnected(reason: String?) { with { _down = true; _why = reason ?? "left" } }
        func onCommand(_ cmd: Command) {
            with {
                if cmd.name == "error", cmd["id"] != "0" { _refusal = cmd.params.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ") }
                if cmd.name == "error", cmd["return_code"] == "lab" { _answers += 1 }
            }
        }
    }
    private var host = "", port = 0
    private let began = Date()
    private var clock: String { String(format: "%6.1f", Date().timeIntervalSince(began)) }
    private func say(_ s: String) { print("LAB \(clock) \(s)") }
    private func until(_ s: Double, _ f: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(s)
        while Date() < end { if f() { return true }; Thread.sleep(forTimeInterval: 0.05) }
        return f()
    }

    override func setUpWithError() throws {
        guard let t = ProcessInfo.processInfo.environment["TS_LAB"], !t.isEmpty else { throw XCTSkip("TS_LAB isn't set") }
        let p = t.split(separator: ":"); host = String(p[0]); port = Int(p[1]) ?? 9987
    }

    private func join(_ me: Identity, _ name: String = "Lab", patience: Int64 = 10_000) -> (TsClient, One) {
        let l = One(), c = TsClient(listener: l, log: { _ in })
        c.patienceMs = patience
        c.connect(.init(host: host, port: port, identity: me, nickname: name))
        _ = until(20) { l.up || l.down }
        return (c, l)
    }
    private func leave(_ c: TsClient, _ l: One) { c.disconnect(); _ = until(4) { l.down } }
    private func alive(_ c: TsClient, _ l: One, _ seconds: Double = 4) -> Bool {
        let n = l.answers
        c.sendCommand("clientupdate client_away=0 return_code=lab")
        return until(seconds) { l.answers > n }
    }

    func test1ComingAndGoing() throws {
        let me = try Identity.generate(securityLevel: 8)
        for pass in 1...2 {
            say("-- coming and going, pass \(pass)")
            var refused = 0
            for i in 1...14 {
                let (c, l) = join(me)
                say("try \(i): \(l.up ? "in" : "REFUSED \(l.refusal) (\(l.why))")")
                if l.up { Thread.sleep(forTimeInterval: 0.3); leave(c, l); Thread.sleep(forTimeInterval: 1) } else {
                    refused += 1
                    // First pass: go on every 5 seconds; second: one long rest
                    if pass == 2 { Thread.sleep(forTimeInterval: 32) } else { Thread.sleep(forTimeInterval: 5) }
                }
                if refused > 0, l.up { break }
            }
            Thread.sleep(forTimeInterval: 90)
        }
    }

    func test2TheSamePersonTwice() throws {
        let me = try Identity.generate(securityLevel: 8)
        let (a, la) = join(me)
        say("-- the same identity twice; the first is \(la.up ? "in" : "out")")
        for i in 1...4 {
            let (b, lb) = join(me, "Lab again")
            say("second, try \(i): \(lb.up ? "in" : "REFUSED \(lb.refusal)"); the first is \(alive(a, la) ? "still there" : "gone (\(la.why))")")
            if lb.up { leave(b, lb) }
            Thread.sleep(forTimeInterval: 3)
        }
        leave(a, la); Thread.sleep(forTimeInterval: 60)
    }

    func test3HowLongAnOldConnectionStays() throws {
        for gap in [21.0, 8.0] {
            let me = try Identity.generate(securityLevel: 8)
            let (a, la) = join(me, patience: 1_000_000)
            say("-- the first is \(la.up ? "in" : "out"), and gone into a tunnel; trying again after 12 s, then each \(Int(gap)) s")
            a.debugTunnel(true)
            let from = Date()
            Thread.sleep(forTimeInterval: 12)
            for i in 1...14 {
                let (b, lb) = join(me)
                say(String(format: "%.0f s after it: ", Date().timeIntervalSince(from)) + (lb.up ? "in" : "REFUSED \(lb.refusal)"))
                if lb.up { leave(b, lb); break }
                if i == 14 { break }
                Thread.sleep(forTimeInterval: gap)
            }
            leave(a, la); Thread.sleep(forTimeInterval: 90)
        }
    }

    func test4ATunnelOnTheWay() throws {
        for seconds in [8.0, 15.0, 25.0, 40.0, 60.0] {
            let me = try Identity.generate(securityLevel: 8)
            let (a, la) = join(me, patience: 1_000_000)
            guard la.up else { say("not in: \(la.refusal)"); Thread.sleep(forTimeInterval: 60); continue }
            a.debugTunnel(true); Thread.sleep(forTimeInterval: seconds); a.debugTunnel(false)
            say("-- after \(Int(seconds)) s without a network, the same way: \(alive(a, la, 6) ? "it goes on" : "gone (\(la.why))")")
            leave(a, la); Thread.sleep(forTimeInterval: 21)
        }
    }

    func test5AnotherWayToTheServer() throws {
        for seconds in [0.0, 5.0, 15.0, 25.0, 40.0] {
            let me = try Identity.generate(securityLevel: 8)
            let (a, la) = join(me, patience: 1_000_000)
            guard la.up else { say("not in: \(la.refusal)"); Thread.sleep(forTimeInterval: 60); continue }
            a.debugTunnel(true); Thread.sleep(forTimeInterval: seconds); a.networkChanged(); a.debugTunnel(false)
            say("-- after \(Int(seconds)) s without a network, from another address: \(alive(a, la, 6) ? "it goes on" : "gone (\(la.why))"), then \(alive(a, la, 4))")
            leave(a, la); Thread.sleep(forTimeInterval: 21)
        }
    }

    /// Wi-Fi to mobile data and back: another address altogether (the test server has a second way in, on port 9988).
    func test6AnotherNetwork() throws {
        for seconds in [0.0, 3.0, 15.0] {
            let me = try Identity.generate(securityLevel: 8)
            let (a, la) = join(me, patience: 1_000_000)
            guard la.up else { say("not in: \(la.refusal)"); Thread.sleep(forTimeInterval: 60); continue }
            a.debugTunnel(true); Thread.sleep(forTimeInterval: seconds); a.debugPort = 9988; a.debugTunnel(false); a.networkChanged()
            let from = Date(), there = alive(a, la, 20)
            say(String(format: "-- %.0f s without a network, then another one: %@ after %.1f s", seconds, there ? "it goes on" : "gone (\(la.why))", Date().timeIntervalSince(from)))
            a.debugPort = 9987; a.networkChanged()
            let back = Date(), again = alive(a, la, 20)
            say(String(format: "   and back to the first: %@ after %.1f s", again ? "it goes on" : "gone (\(la.why))", Date().timeIntervalSince(back)))
            leave(a, la); Thread.sleep(forTimeInterval: 21)
        }
    }

    /// The same with the old network still there: nobody notices. The server goes along to a new address only once in ten seconds.
    func test7ToAnotherNetworkWithoutAGap() throws {
        let me = try Identity.generate(securityLevel: 8)
        let (a, la) = join(me)
        guard la.up else { return XCTFail("not in: \(la.refusal)") }
        Thread.sleep(forTimeInterval: 1)
        a.debugPort = 9988; a.networkChanged()
        var slow = [Double]()
        // A few only: the server slows down whoever asks a lot
        for n in 1...6 {
            Thread.sleep(forTimeInterval: 2.5)
            if n == 1 { a.debugPort = 9987; a.networkChanged() }
            let t = Date()
            guard alive(a, la, 15) else { return XCTFail("nothing heard at answer \(n)") }
            let took = Date().timeIntervalSince(t)
            say(String(format: "-- another network and back: answer %d after %.2f s", n, took))
            if took > 1.2 { slow.append(took) }
        }
        say("-- silences: \(la.silences)")
        XCTAssertEqual(la.silences, 0)
        XCTAssertTrue(slow.isEmpty, "\(slow)")
        leave(a, la)
        XCTAssertTrue(la.down)
    }
}
