import TSProto
import UIKit
import WebRTC
import XCTest

/// The finished app as a person uses it: installed on a simulated iPhone, opened for the first time, and gone through from
/// front to back against a real TeamSpeak 6 server of our own, with someone else on it (Mia). What fails is written down and
/// the walk goes on. The Mac's side (memory, leaks, pulling the network) is scripts/test-agent.sh.
final class WholeAppTests: XCTestCase {
    static let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["WHOLE_DIR"] ?? "/tmp/whole", isDirectory: true)
    let app = XCUIApplication()
    let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let mia = Friend("Mia")
    private var steps = 0, asks = 0
    private var problems = [String]()
    private var adminKey = ""

    override func setUp() { continueAfterFailure = true }

    // MARK: Writing down

    private func note(_ s: String) {
        print("WHOLE \(s)")
        let f = Self.folder.appendingPathComponent("report.txt")
        let old = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
        try? (old + s + "\n").write(to: f, atomically: true, encoding: .utf8)
    }

    private func problem(_ s: String) { problems.append(s); if steps == 0 { note("BAD \(s)") }; XCTFail(s) }
    private func check(_ ok: Bool, _ what: @autoclosure () -> String) { if !ok { problem(what()) } }

    private func shot(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: Self.folder.appendingPathComponent(name + ".png"))
    }

    private func step(_ title: String, _ body: () throws -> Void) {
        steps += 1
        problems = []
        miaBack()
        let from = Date(), label = String(format: "%02d-%@", steps, title.filter { $0.isLetter || $0.isNumber || $0 == " " }.replacingOccurrences(of: " ", with: "-"))
        // Something that isn't there any more when it is touched ends a step, not the walk
        var thrown: Error?
        if let why = TSCareful({ do { try body() } catch { thrown = error } }) { goOn(); problem("cut short: \(why.prefix(300))") }
        if let e = thrown { problem("\(e)") }
        shot(label)
        if !problems.isEmpty { try? app.debugDescription.write(to: Self.folder.appendingPathComponent(label + ".txt"), atomically: true, encoding: .utf8) }
        let gone = app.state != .runningForeground
        note("\(problems.isEmpty && !gone ? "ok " : "BAD") \(label) (\(Int(Date().timeIntervalSince(from))) s)" + (gone ? " THE APP IS GONE (state \(app.state.rawValue))" : "") + problems.map { "\n      - \($0)" }.joined())
        if gone { XCTFail("the app is gone after \(title)"); app.activate(); _ = until(20) { app.state == .runningForeground } }
    }

    /// Mia, should she have lost the server (a test Mac has slow moments): back again before the next step.
    private func miaBack() {
        guard mia.client != nil, !mia.online else { return }
        note("Mia had lost the server: \(mia.losses.last ?? mia.ended ?? "?")")
        for _ in 0..<8 {
            try? mia.connect()
            if until(20, { mia.online && !mia.model.channels.isEmpty }) { note("Mia is back"); pause(1); return }
            note("Mia can't get back: \(mia.ended ?? "no answer")"); pause(20)
        }
    }

    private func robinIsIn(_ channel: String, _ seconds: Double = 6) -> Bool {
        until(seconds) { if let c = mia.channel(channel)?.id, let r = mia.person("Robin")?.channel { return r == c }; return false }
    }

    /// An entry of a menu that opened over the screen (iOS doesn't call those "hittable").
    private func menu(_ label: String) {
        let e = button(label)
        guard e.waitForExistence(timeout: 5) else { return problem("there is no “\(label)” in the menu") }
        pause(0.5); e.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)).tap(); pause(0.7)
    }

    /// A finger over the screen, up or down (parts of its height).
    private func drag(from a: Double, to b: Double) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: a)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: b)))
        pause(0.4)
    }

    /// Asks the Mac for something (memory, leaks, the network) and waits for the answer.
    @discardableResult private func ask(_ what: String, _ seconds: Double = 90) -> String {
        asks += 1
        let q = Self.folder.appendingPathComponent("ask-\(asks)"), a = Self.folder.appendingPathComponent("answer-\(asks)")
        try? what.write(to: q, atomically: true, encoding: .utf8)
        guard until(seconds, { FileManager.default.fileExists(atPath: a.path) }) else { return "no answer" }
        _ = until(0.2) { false }
        return ((try? String(contentsOf: a, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Mia goes to where Robin is.
    private func together() {
        if let c = mia.person("Robin")?.channel, mia.model.ownClient?.channel != c { mia.join(c) }
        check(until(8) { mia.person("Robin") != nil && mia.model.ownClient?.channel == mia.person("Robin")?.channel }, "not in one channel")
    }

    /// XCTest wants to stop after something like that; we don't.
    private func goOn() {
        for key in ["shouldHaltWhenReceivesControl", "shouldSetShouldHaltWhenReceivesControl"] { _ = TSCareful { self.setValue(false, forKey: key) } }
    }

    // MARK: Hands and eyes

    @discardableResult private func until(_ seconds: Double, _ done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if done() { return true }; RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        return done()
    }
    private func pause(_ seconds: Double) { until(seconds) { false } }

    private func button(_ label: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label ==[c] %@", label)).firstMatch }
    private func holding(_ text: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch }
    private func says(_ text: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch }
    private func seen(_ text: String, _ seconds: Double = 8) -> Bool { until(seconds) { says(text).exists || holding(text).exists } }

    /// Taps what is there, scrolling to it when it is further down.
    @discardableResult private func tap(_ e: XCUIElement, _ what: String, _ seconds: Double = 8) -> Bool {
        guard e.waitForExistence(timeout: seconds) else { problem("there is no \(what)"); return false }
        for _ in 0..<8 where !e.isHittable { app.swipeUp(velocity: .slow); pause(0.3) }
        guard e.isHittable else { problem("\(what) can't be tapped"); return false }
        e.tap()
        return true
    }
    @discardableResult private func tap(_ label: String, _ seconds: Double = 8) -> Bool { tap(button(label), "button “\(label)”", seconds) }

    private func write(_ text: String, in field: XCUIElement, _ what: String) {
        guard field.waitForExistence(timeout: 8) else { return problem("there is no field for \(what)") }
        for _ in 0..<6 where !field.isHittable { app.swipeUp(velocity: .slow); pause(0.3) }
        let old = (field.value as? String) ?? ""
        // Typing before the field has the keyboard fails, and a busy Mac can take a while
        for _ in 0..<4 {
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
            pause(0.4)
            if until(3, { field.value(forKey: "hasKeyboardFocus") as? Bool == true }) { break }
        }
        if !old.isEmpty { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count)) }
        field.typeText(text)
    }

    /// iOS's own questions.
    private func allow(_ seconds: Double) -> Int {
        var n = 0
        until(seconds) {
            for label in ["Allow", "OK", "Allow While Using App", "Continue"] {
                let b = board.buttons[label].firstMatch
                if b.exists, b.isHittable { b.tap(); n += 1; pause(1); return false }
            }
            return false
        }
        return n
    }

    private func close() { if button("Close").exists { button("Close").tap() } else if button("Done").exists { button("Done").tap() } else { app.swipeDown(velocity: .fast) }; pause(0.8) }

    /// The share of the screen's middle (or of [e]) whose colour is as [like] says.
    private func share(of e: XCUIElement? = nil, _ like: (Int, Int, Int) -> Bool) -> Double {
        if let e = e, !e.exists || e.frame.isEmpty { return 0 }     // a picture of nothing would end the whole test
        let image = (e?.screenshot() ?? XCUIScreen.main.screenshot()).image
        guard let cg = image.cgImage else { return 0 }
        let w = min(300, cg.width), h = max(1, cg.height * w / cg.width)
        var px = [UInt8](repeating: 0, count: w * h * 4)
        CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
            .draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var n = 0
        for i in 0..<(w * h) where like(Int(px[4 * i]), Int(px[4 * i + 1]), Int(px[4 * i + 2])) { n += 1 }
        return Double(n) / Double(w * h)
    }
    /// The middle of what has this colour, as a part of the screen.
    private func middle(_ like: (Int, Int, Int) -> Bool) -> CGVector? {
        guard let cg = XCUIScreen.main.screenshot().image.cgImage else { return nil }
        let w = 200, h = cg.height * w / cg.width
        var px = [UInt8](repeating: 0, count: w * h * 4)
        CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
            .draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var n = 0, x = 0, y = 0
        for i in 0..<(w * h) where like(Int(px[4 * i]), Int(px[4 * i + 1]), Int(px[4 * i + 2])) { n += 1; x += i % w; y += i / w }
        return n < 50 ? nil : CGVector(dx: Double(x) / Double(n * w), dy: Double(y) / Double(n * h))
    }
    private func redShare() -> Double { share { r, g, b in r > 150 && g < 90 && b < 90 } }
    private func greenShare() -> Double { share { r, g, b in g > 110 && r < 90 && b < 90 } }
    private func talkingBlue(_ e: XCUIElement) -> Double { share(of: e) { r, g, b in r < 110 && g > 150 && b > 200 } }

    private var robin: Int { mia.person("Robin")?.id ?? 0 }
    private func miaRow() -> XCUIElement { holding("Mia") }
    /// What the server calls her: "Mia1" when she came back before it had let go of her old self.
    private var miaName: String { mia.model.ownClient?.nickname ?? "Mia" }

    private func pickPhoto(add: Bool) {
        let grid = app.images.matching(identifier: "PXGGridLayout-Info"), done = app.buttons.matching(NSPredicate(format: "label IN {'Add', 'Done'}")).firstMatch
        guard until(15, { grid.count > 0 }) else { return problem("the photo picker shows no photos") }
        for _ in 0..<4 {
            pause(1.5)
            grid.element(boundBy: 0).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            pause(1)
            if !add || done.isEnabled { break }
        }
        if add { if done.exists, done.isEnabled { done.tap() } else { problem("a photo can't be chosen"); app.buttons["Cancel"].firstMatch.tap() } }
        pause(1.5)
    }

    // MARK: The server, before anyone uses the app

    private func prepareServer() throws {
        try mia.connect()
        guard until(40, { mia.online && !mia.model.channels.isEmpty }) else { throw NSError(domain: "Mia never got on the server: \(mia.ended ?? mia.client.steps)", code: 1) }
        if let key = try? String(contentsOf: Self.folder.appendingPathComponent("key"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            mia.send(Commands.build("tokenuse", ("token", key)))
        }
        pause(2)
        note("groups: " + mia.model.serverGroups.values.map { "\($0.id)=\($0.name)/\($0.type)" }.joined(separator: " "))
        if mia.channel("Gaming") == nil {
            mia.send(Commands.build("serveredit", ("virtualserver_name", "Sheep Meadow"), ("virtualserver_welcomemessage", "Welcome to the meadow")))
            pause(0.5)
            for s in [ChannelEdits.Settings(name: "[cspacer1]Rooms", after: -1), .init(name: "Gaming", description: "Where we play", after: -1), .init(name: "Locked", password: true, newPassword: "sheep", after: -1), .init(name: "Movie night", after: -1)] {
                mia.send(ChannelEdits.create(s).line); pause(0.7)
            }
            if let g = mia.channel("Gaming") { mia.send(ChannelEdits.create(.init(name: "Squad A", parent: g.id, after: -1)).line); pause(0.7) }
        }
        check(until(10) { mia.channel("Squad A") != nil && mia.channel("Locked") != nil }, "Mia couldn't make the channels: \(mia.errors.suffix(5))")
        let start = mia.model.ownClient?.channel ?? 0
        if let c = mia.model.channels[start] { note("default channel: \(c.name)") }
        if let admin = mia.model.serverGroups.values.first(where: { $0.name == "Server Admin" && $0.type == 1 }) {
            mia.send(Commands.build("tokenadd", ("tokentype", 0), ("tokenid1", admin.id), ("tokenid2", 0), ("tokendescription", "for Robin")))
            check(until(8) { mia.got.contains { $0.name == "notifytokenadd" } }, "no privilege key came: \(mia.errors.suffix(3))")
            adminKey = mia.got.last { $0.name == "notifytokenadd" }?["token"] ?? ""
        }
        note("errors for Mia so far: \(mia.errors)")
        // How the server tells about those who were there already
        let sam = Friend("Sam")
        try sam.connect(); until(20) { sam.online && !sam.model.channels.isEmpty }; pause(2)
        note("Sam saw: \(sam.entered)")
        sam.leave(); pause(1)
        note("Mia saw: \(mia.entered.suffix(3))")
    }

    // MARK: The walk

    func test1TheWholeApp() throws {
        try prepareServer()
        let nickname = app.textFields.element(boundBy: 0), address = app.textFields.element(boundBy: 1)

        step("first start") {
            app.launch()
            check(button("Connect").waitForExistence(timeout: 20), "no connect screen")
            check(app.textFields.count == 2 && app.secureTextFields.count == 1, "\(app.textFields.count) fields")
            check(!button("Connect").firstMatch.isSelected, "")
        }
        step("something that is no address") {
            write("Robin", in: nickname, "the nickname")
            write("no server!", in: address, "the address")
            connectButton()
            check(seen("doesn't look like a server address"), "it isn't said that this is no address")
        }
        step("a server that isn't there") {
            write("127.0.0.1:9911", in: address, "the address")
            connectButton()
            check(seen("no answer", 40), "it isn't said that nobody answers")
        }
        step("connecting for the first time") {
            write("127.0.0.1", in: address, "the address")
            connectButton()
            let asked = allow(12)
            note("iOS asked \(asked) questions")
            check(seen("Sheep Meadow", 15), "the server's name isn't there")
            check(seen("Gaming") && seen("Squad A") && seen("Movie night") && seen("Rooms"), "not every channel is there")
            check(until(10) { robin > 0 }, "Mia doesn't see Robin")
            check(miaRow().exists, "Mia isn't in the list")
        }
        step("hearing someone") {
            try mia.talk()
            check(until(6) { talkingBlue(miaRow()) > 0.01 }, "Mia talks and her row doesn't show it")
            shot("talking")
            pause(3)
            mia.hush()
            check(until(4) { talkingBlue(miaRow()) < 0.005 }, "Mia stopped and her row still shows her talking")
        }
        step("holding the talk button") {
            let before = mia.voices(from: robin)
            let talk = app.images["Hold to talk"].exists ? app.images["Hold to talk"] : app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Hold to talk'")).firstMatch
            guard talk.waitForExistence(timeout: 5) else { return problem("no talk button") }
            talk.press(forDuration: 3)
            pause(0.7)
            let heard = mia.voices(from: robin) - before
            note("Mia got \(heard) voice packets")
            check(heard > 60, "Mia got \(heard) voice packets in 3 seconds")
            let after = mia.voices(from: robin); pause(2)
            check(mia.voices(from: robin) - after < 5, "it goes on sending after the button was let go")
        }
        step("microphone and sound off and on") {
            tap("Microphone")
            check(until(5) { mia.person("Robin")?.inputMuted == true }, "Mia doesn't see that the microphone is off")
            tap("Sound")
            check(until(5) { mia.person("Robin")?.outputMuted == true }, "Mia doesn't see that the sound is off")
            shot("muted")
            tap("Sound"); tap("Microphone"); pause(1)
            if mia.person("Robin")?.inputMuted == true { tap("Microphone") }
            check(until(5) { mia.person("Robin")?.outputMuted == false && mia.person("Robin")?.inputMuted == false }, "off stays off")
        }
        step("channel chat") {
            tap("Chat")
            let field = app.textFields.firstMatch
            write("hello from the iPhone\n", in: field, "a message")
            check(until(6) { mia.texts(2).contains("hello from the iPhone") }, "Mia didn't get the message: \(mia.errors.suffix(2))")
            field.tap(); field.typeText("second with ümläuts & [b]marks[/b] \u{1F411}")
            tap("Send")
            check(until(6) { mia.texts(2).contains { $0.contains("ümläuts & [b]marks[/b] \u{1F411}") } }, "special characters didn't arrive: \(mia.texts(2).suffix(2))")
            mia.say("hi Robin, [b]bold[/b] and a link https://example.com/a?b=c \u{1F600}")
            check(seen("hi Robin"), "Mia's message isn't there")
            for i in 1...25 { mia.say("line \(i) of a long talk that goes over more than one line on a narrow phone screen"); pause(0.12) }
            check(seen("line 25 of"), "the newest message isn't in view"); shot("25-lines")
            // Someone who scrolled up to read stays there; at the end again, new lines come into view
            dropKeyboard(); pause(0.5)
            drag(from: 0.5, to: 0.8); drag(from: 0.5, to: 0.8); pause(1.5); shot("scrolled-up")
            mia.say("came while reading"); pause(2)
            check(!says("line 25 of").isHittable && !says("came while reading").isHittable, "a new message pulls the reader away"); shot("reading")
            for _ in 0..<8 where !says("came while reading").isHittable { drag(from: 0.75, to: 0.4) }
            pause(1); mia.say("came at the end"); check(seen("came at the end"), "back at the end, new messages don't come into view")
            if app.keyboards.count > 0 { app.swipeDown() }
        }
        step("private chat") {
            tap("Channels")
            mia.tell(robin, "psst, only for you")
            pause(1.5)
            tap("Chat")
            check(tap(button("Mia"), "tab for Mia's private chat"), "")
            pause(1); shot("private"); check(seen("only for you"), "the private message isn't there")
            write("answer in private\n", in: app.textFields.firstMatch, "a message")
            check(until(6) { mia.texts(1).contains("answer in private") }, "Mia didn't get the private answer: \(mia.errors.suffix(2))")
            tap(holding("# "), "the channel's tab")
            dropKeyboard()
        }
        step("being poked") {
            tap("Channels")
            mia.poke(robin, "wake up")
            check(seen("wake up"), "the poke isn't shown")
            shot("poked")
            tap("OK")
            check(until(4) { !says("wake up").exists }, "the poke stays after OK")
        }
        step("a person's sheet") {
            tap(miaRow(), "Mia's row")
            check(seen("Volume for you"), "the sheet doesn't open")
            check(seen("Ping", 12), "there is no connection info")
            if app.sliders.firstMatch.waitForExistence(timeout: 4) { app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.8) } else { problem("no volume slider") }
            tap("Poke")
            write("poke back", in: app.textFields.firstMatch, "the poke")
            tap("Send")
            check(until(6) { mia.pokes.contains("poke back") }, "Mia wasn't poked: \(mia.errors.suffix(2))")
            dropKeyboard()
            tap("Whisper")
            pause(0.5); close()
        }
        step("whispering") {
            let ear = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Hold to whisper'")).firstMatch
            guard ear.waitForExistence(timeout: 5) else { return problem("no whisper button") }
            let loud = mia.voices(from: robin)
            ear.press(forDuration: 3); pause(0.7)
            let n = mia.whispers(from: robin)
            note("Mia got \(n) whispered packets, \(mia.voices(from: robin) - loud) aloud")
            check(n > 80, "Mia got \(n) whispered packets"); check(mia.voices(from: robin) - loud < 5, "the whisper was heard aloud")
            try mia.talk(whisperTo: [robin])
            check(seen("whispering to you", 5), "it isn't said that Mia whispers")
            mia.hush()
            tap("Stop whispering")
            check(until(4) { !ear.exists }, "the whisper button stays")
        }
        step("changing channels") {
            tap(holding("Movie night"), "the channel")
            check(robinIsIn("Movie night"), "Robin isn't in the channel: \(mia.errors.suffix(2)); Mia sees \(mia.model.clients.values.map { "\($0.nickname)@\($0.channel)" })")
            check(miaRow().exists, "Mia, in another channel, isn't seen any more")
            if let l = mia.channel("Locked") { mia.join(l.id, "sheep"); pause(1.5) }
            check(miaRow().exists, "Mia went to another channel and is gone from the list")
            if let d = mia.model.channels.values.first(where: { $0.isDefault }) { mia.join(d.id); pause(1) }
            // Back to the channels: a message in the chat meanwhile is marked
            tap(holding("Squad A"), "the sub-channel")
            check(robinIsIn("Squad A"), "Robin isn't in the sub-channel")
        }
        step("a channel with a password") {
            tap(holding("Locked"), "the locked channel")
            write("wrong", in: app.secureTextFields.firstMatch, "the password")
            tap("Join"); pause(2)
            check(app.secureTextFields.firstMatch.waitForExistence(timeout: 6), "a wrong password isn't asked for again")
            write("sheep", in: app.secureTextFields.firstMatch, "the password")
            tap("Join")
            check(robinIsIn("Locked"), "the right password doesn't open it")
            tap(holding("Gaming"), "the way out"); pause(1)
            tap(holding("Locked"), "the locked channel again")
            check(robinIsIn("Locked"), "the remembered password isn't used")
        }
        step("search and info") {
            tap("Search")
            write("squad", in: app.textFields.firstMatch, "the search")
            check(until(4) { holding("Squad A").exists && !holding("Movie night").exists }, "the search doesn't narrow the list")
            tap("Close search"); dropKeyboard()
            holding("Gaming").press(forDuration: 1.2)
            menu("Channel info")
            check(seen("Where we play"), "the channel's description isn't there")
            close()
            tap(holding("Sheep Meadow"), "the server's name")
            check(seen("Server info"), "no server info"); close()
        }
        step("a privilege key") {
            openSettings("Advanced")
            write(adminKey, in: app.textFields.matching(NSPredicate(format: "identifier != 'settings.search'")).firstMatch, "the key")
            tap("Use")
            pause(1); shot("key-used"); dropKeyboard(); close()
            check(until(12) { !says("your new rights are on").exists }, "that the key worked is said for good")
            check(until(6) { mia.person("Robin").map { r in r.serverGroups.contains { mia.model.serverGroups[$0]?.name == "Server Admin" } } ?? false }, "Robin has no new rights: \(mia.person("Robin")?.serverGroups ?? [])")
        }
        step("admin: channels") {
            openSettings("UI")
            tap(button("Show admin functions"), "admin functions"); close()
            tap("New channel")
            write("Made on the phone", in: app.textFields.firstMatch, "the channel's name")
            dropKeyboard()
            tap("Save")
            check(until(8) { mia.channel("Made on the phone") != nil }, "the channel wasn't made")
            let made = holding("Made on the phone")
            if made.waitForExistence(timeout: 5) {
                made.press(forDuration: 1.2)
                menu("Edit"); pause(1)
                tap("Delete"); pause(1)
                let yes = app.alerts.buttons["Delete"].firstMatch
                check(yes.waitForExistence(timeout: 4), "it isn't asked whether to delete"); shot("delete-asked")
                pause(3); check(yes.exists, "the question went away by itself")
                if yes.exists { yes.tap() }
                check(until(8) { mia.channel("Made on the phone") == nil }, "the channel wasn't deleted")
            } else { problem("the new channel isn't in the list") }
        }
        step("admin: moving and kicking") {
            tap(holding("Gaming"), "the channel"); pause(1)
            tap(miaRow(), "Mia's row")
            tap("Move to my channel")
            check(until(6) { mia.online && mia.model.ownClient?.channel == mia.channel("Gaming")?.id }, "Mia wasn't moved")
            pause(1); tap(miaRow(), "Mia's row")
            tap(holding("into the default channel"), "kick from the channel")
            check(until(6) { mia.online && mia.model.ownClient?.channel != mia.channel("Gaming")?.id }, "Mia wasn't kicked from the channel")
            pause(1)
        }
        step("a picture in the chat") {
            together()
            func sent() -> Bool { until(40) { mia.texts(2).contains { $0.contains("ts3image://") } || !mia.online } && mia.online }
            tap("Chat"); tap("Send a picture"); pickPhoto(add: true)
            var came = sent()
            // iOS's photo picker keeps this Mac so busy that the test server stands still at times, and Mia is thrown out
            if !came, !mia.online { miaBack(); together(); tap("Send a picture"); pickPhoto(add: true); came = sent() }
            check(came, "no picture came: \(mia.errors.suffix(2))")
            if let m = mia.texts(2).last(where: { $0.contains("ts3image://") }), let p = Pictures.channelPictures(m).pictures.first {
                mia.join(p.cid); pause(1)
                let files = mia.files!, box = Box()
                DispatchQueue.global().async { box.set(Result { try files.download(cid: p.cid, name: p.path, maxBytes: Pictures.pictureMaxBytes) }) }
                check(until(30) { box.value != nil }, "the picture's download hangs")
                if case .success(let b)? = box.value { check(Pictures.kind(b) == .jpg && b.count > 5000, "that is no picture: \(b.count) bytes") } else { problem("the picture can't be loaded: \(String(describing: box.value))") }
            }
            pause(2); shot("picture-sent")
        }
        step("Mia's picture in the chat") {
            together()
            let file = "mia.png", cid = mia.model.ownClient?.channel ?? 0
            let data = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 400)).image { c in UIColor.red.setFill(); c.fill(CGRect(x: 0, y: 0, width: 600, height: 400)) }.pngData()!
            let files = mia.files!, box = Box()
            DispatchQueue.global().async { box.set(Result { try files.upload(cid: cid, name: "/" + file, data: [UInt8](data), overwrite: true); return [] }) }
            check(until(30) { box.value != nil }, "Mia's upload hangs")
            if case .failure(let e)? = box.value { problem("Mia can't upload: \(e)") }
            mia.say(Pictures.pictureMessage(name: file, cid: cid, folder: "/"))
            check(until(20) { redShare() > 0.06 }, "the picture isn't shown (red \(redShare()))")
            if let at = middle({ r, g, b in r > 150 && g < 90 && b < 90 }) { app.coordinate(withNormalizedOffset: at).tap() }
            pause(1.5)
            check(button("Close").exists, "the picture doesn't open"); shot("picture-open"); close()
        }
        step("files") {
            tap("Files"); pause(2)
            check(!says("permission").exists && !says("refused").exists, "there is an error")
            tap("New folder"); write("Trips", in: app.textFields.element(boundBy: app.textFields.count - 1), "the folder's name"); tap("OK")
            check(holding("Trips").waitForExistence(timeout: 10), "the folder isn't there")
            tap(holding("Trips"), "the folder"); check(seen("This folder is empty", 10), "the new folder isn't empty")
            check(!says("database empty").exists, "an empty folder is called an error")
            tap("Upload a photo"); pickPhoto(add: true)
            let file = app.buttons.matching(NSPredicate(format: "label CONTAINS '.jpg'")).firstMatch
            check(file.waitForExistence(timeout: 30), "the photo wasn't uploaded"); shot("files")
            if file.exists {
                file.press(forDuration: 1.2); menu("Rename")
                write("sunset.jpg", in: app.textFields.element(boundBy: app.textFields.count - 1), "the new name"); tap("OK")
                check(holding("sunset.jpg").waitForExistence(timeout: 10), "the file isn't renamed")
                tap(holding("sunset.jpg"), "the file"); pause(4); shot("file-open")
                if button("Close").exists { app.buttons.matching(NSPredicate(format: "label ==[c] 'Close'")).allElementsBoundByIndex.last(where: { $0.isHittable })?.tap() } else { problem("the picture can't be closed") }
                pause(1.5)
                holding("sunset.jpg").press(forDuration: 1.2); menu("Delete"); tap("Delete")
                check(until(10) { !holding("sunset.jpg").exists }, "the file isn't deleted")
            }
            close()
        }
        step("a profile picture") {
            openSettings("General")
            tap("Change"); pickPhoto(add: false)
            check(until(30) { mia.person("Robin")?.avatar.isEmpty == false }, "Mia sees no profile picture: \(mia.errors.suffix(2))")
            close()
        }
        step("watching a stream") {
            tap("Channels"); tap(holding("Gaming"), "the channel"); pause(1)
            if let g = mia.channel("Gaming") { mia.join(g.id) }
            check(until(5) { mia.model.ownClient?.channel == mia.person("Robin")?.channel }, "not in one channel")
            mia.share()
            check(until(15) { mia.streams.shareLive }, "the server doesn't start Mia's stream: \(mia.errors.suffix(3)) \(mia.streams.shareNote ?? "")")
            let row = miaRow()
            check(until(6) { row.label.contains("WATCH") || row.staticTexts["WATCH"].exists }, "there is no WATCH: \(row.label)")
            row.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -52, dy: 0)).tap()
            check(until(25) { redShare() > 0.05 && greenShare() > 0.04 }, "no picture came: red \(redShare()) green \(greenShare()); Mia: \(mia.streams.viewerCount) viewers, \(mia.shown) pictures given")
            note("viewers for Mia: \(mia.streams.viewerCount)")
        }
        step("the stream in full screen") {
            tap("Full screen")
            check(until(12) { redShare() > 0.25 && greenShare() > 0.25 }, "it doesn't fill the screen: red \(redShare()) green \(greenShare())")
            shot("full-screen")
            app.pinch(withScale: 2, velocity: 2); pause(1); shot("full-screen-zoomed")
            if !button("Smaller").exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap(); pause(1) }
            tap("Smaller"); pause(2)
            check(until(10) { redShare() > 0.05 && redShare() < 0.25 }, "it doesn't get smaller again: red \(redShare())")
            tap(holding("Stream sound"), "the stream's sound"); pause(2); tap(holding("Stream sound"), "the stream's sound")
        }
        step("the end of a stream") {
            tap("Stop watching")
            check(until(6) { redShare() < 0.03 }, "the stream stays")
            check(until(8) { mia.streams.viewerCount == 0 }, "Mia still has a viewer")
            tap(miaRow(), "Mia's row"); tap("Watch")
            check(until(25) { redShare() > 0.05 }, "watching from Mia's sheet doesn't work")
            mia.stopSharing()
            check(until(8) { redShare() < 0.03 }, "Mia stopped and the picture stays")
        }
        step("sharing the screen") {
            tap("Share your screen"); pause(1); shot("share-sheet")
            tap("Go live"); pause(3); shot("after-go-live")
            closeSystemSheet()
            let rec = Recording()
            check(until(10) { rec.start() }, "the app doesn't wait for the recording")
            check(until(15) { mia.person("Robin")?.streaming == true }, "Mia doesn't see that Robin streams: \(mia.errors.suffix(2))")
            mia.watch(robin)
            check(until(25) { mia.look().frames > 20 }, "Mia gets no picture: \(mia.streams.status)")
            let p = mia.look()
            note("Mia sees \(p.frames) pictures of \(p.w)x\(p.h), colour \(Int(p.y)) \(Int(p.u)) \(Int(p.v))")
            check(abs(p.u - 230) < 25 && abs(p.v - 110) < 25, "the colours are wrong: \(p)")
            check(p.w < p.h, "the picture lies on its side: \(p.w)x\(p.h)")
            check(seen("1 watching", 6), "it isn't said that one watches")
            shot("sharing"); pause(8)
            let q = mia.look().frames - p.frames
            note("\(q) pictures in the next 8 seconds"); check(q > 60, "only \(q) pictures in 8 seconds")
            mia.stopWatching()
            check(seen("0 watching", 8), "the viewer who left is still counted")
            tap("Share your screen")
            check(until(8) { mia.person("Robin")?.streaming == false }, "the stream goes on for Mia")
            check(until(8) { !rec.going }, "the recording isn't told that the share ended")
            rec.stop()
        }
        step("the camera on a phone without one") {
            tap("Camera"); pause(1); tap("Go live")
            _ = allow(4); pause(2); shot("camera")
            check(says("couldn't start").exists || says("camera").exists, "it isn't said that there is no camera")
            if mia.person("Robin")?.streaming == true || says("Sharing").exists { tap("Camera") }
        }
        step("settings, every tab") { try everySetting() }
        step("held sideways") {
            XCUIDevice.shared.orientation = .landscapeLeft; pause(2)
            check(button("Microphone").isHittable && holding("Gaming").exists, "the screen doesn't fit sideways"); shot("sideways")
            tap("Chat"); pause(1); shot("sideways-chat"); tap("Channels")
            XCUIDevice.shared.orientation = .portrait; pause(2)
            check(button("Microphone").isHittable, "it doesn't turn back")
        }
        step("another app in front") {
            XCUIDevice.shared.press(.home); pause(2)
            try mia.talk(); pause(12); mia.hush()
            mia.tell(robin, "are you still there?")
            let banner = board.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'still there'")).firstMatch
            check(until(12) { banner.exists }, "no notification of a private message"); shot("notification")
            pause(15)
            check(mia.person("Robin") != nil, "Robin left the server while another app was in front")
            app.activate(); pause(2)
            check(seen("Sheep Meadow") && !says("Connection lost").exists, "it isn't connected any more")
            tap("Chat"); tap(button(miaName), "Mia's tab"); check(seen("still there?"), "the message from meanwhile is missing")
            tap(holding("# "), "the channel's tab"); tap("Channels")
        }
        step("the network goes away and comes back") {
            ask("network off")
            check(seen("Connection lost", 40), "it isn't said that the connection is lost"); shot("network-off")
            tap("Chat"); write("typed without a network\n", in: app.textFields.firstMatch, "a message"); pause(1)
            check((app.textFields.firstMatch.value as? String) == "typed without a network", "a message that can't be sent is lost: \(String(describing: app.textFields.firstMatch.value))")
            dropKeyboard(); pause(8)
            ask("network on")
            let came = Date()
            check(until(150) { !says("Connection lost").exists && !says("Reconnecting").exists }, "it doesn't connect again")
            note("connected again \(Int(Date().timeIntervalSince(came))) s after the network came back"); shot("network-back")
            tap("Channels"); check(seen("Gaming"), "no channels after it")
            check(seen("Sheep Meadow"), "the server's name is missing")
            miaBack()
            // The server stood still too: it may still have Robin's old self for a while, and call the new one "Robin1"
            check(until(60) { mia.model.clients.values.filter { $0.nickname.hasPrefix("Robin") }.map { $0.nickname } == ["Robin"] },
                  "Robin isn't there once, by that name: \(mia.model.clients.values.map { $0.nickname })")
            together()
            try mia.talk(); check(until(8) { talkingBlue(miaRow()) > 0.01 }, "Mia isn't heard after it"); mia.hush()
        }
        step("thrown out by an admin") {
            if let g = mia.model.serverGroups.values.first(where: { $0.name == "Server Admin" && $0.type == 1 }) { note("Mia's groups \(mia.model.ownClient?.serverGroups ?? []) admin \(g.id)") }
            mia.send(Commands.build("clientkick", ("clid", robin), ("reasonid", 5), ("reasonmsg", "time for bed")))
            check(seen("time for bed", 10), "the reason isn't shown: \(mia.errors.suffix(2))")
            check(button("Connect").exists, "no connect screen after it")
            pause(3)
            connectButton()
            check(seen("Gaming", 20), "it doesn't connect after a kick")
        }
        step("leaving") {
            tap("Disconnect")
            check(button("Connect").waitForExistence(timeout: 8), "no connect screen")
            check(until(8) { mia.person("Robin") == nil }, "Robin is still on the server")
            check(seen("Favourites") && seen("127.0.0.1"), "the server isn't kept as a favourite")
        }
        step("a favourite") {
            tap("Edit favourite")
            tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Edit: '")).firstMatch, "the pencil"); pause(1); shot("favourite")
            note("favourite's fields: \(app.textFields.allElementsBoundByIndex.map { ($0.placeholderValue ?? "") + "=" + (($0.value as? String) ?? "") })")
            if button("Cancel").exists { tap("Cancel") } else { close() }
            tap(app.buttons.matching(NSPredicate(format: "label ==[c] 'Edit favourite'")).firstMatch, "the end of editing")
        }
        step("a link to the server") {
            ask("url ts3server://127.0.0.1?port=9987&nickname=Robin&channel=Movie%20night")
            let open = board.buttons["Open"].firstMatch
            if open.waitForExistence(timeout: 6) { open.tap() }
            pause(2); shot("link")
            connectButton()
            check(seen("Gaming", 20), "it doesn't connect")
            check(robinIsIn("Movie night", 10), "it isn't in the link's channel")
        }
        step("the channel to join when connecting") {
            /// Out and in again: where the server had Robin first, and whether he was moved then.
            func again() -> (String, Int) {
                tap("Disconnect")
                check(button("Connect").waitForExistence(timeout: 8), "no connect screen")
                check(until(8) { mia.person("Robin") == nil }, "Robin is still on the server")
                let before = mia.got.count
                connectButton()
                guard until(20, { mia.person("Robin") != nil }) else { return ("nowhere", 0) }
                let first = mia.person("Robin").flatMap { mia.model.channels[$0.channel]?.name } ?? "?"
                check(seen("Gaming", 20), "it doesn't connect"); pause(3)
                return (first, mia.got.dropFirst(before).filter { $0.name == "notifyclientmoved" }.count)
            }
            let pin = holding("You join here when connecting")     // the pin is part of its channel's button
            holding("Gaming").press(forDuration: 1.2); pause(0.7); shot("channel-menu")
            menu("Join here when connecting")
            check(pin.waitForExistence(timeout: 5), "the list doesn't mark the channel"); shot("start-channel")
            check(robinIsIn("Movie night"), "choosing it moved Robin")
            var (first, moves) = again()
            check(first == "Gaming" && moves == 0, "Robin came into \(first), and was moved \(moves) times")
            check(pin.waitForExistence(timeout: 5), "the mark is gone after connecting again")
            holding("Gaming").press(forDuration: 1.2)
            menu("Don't join here when connecting")
            check(until(5) { !pin.exists }, "it stays marked")
            // The last channel instead
            openSettings("General")
            tap("Go back to your last channel"); shot("settings-last-channel"); close()
            tap(holding("Movie night"), "the channel")
            check(robinIsIn("Movie night"), "Robin isn't in the channel")
            (first, moves) = again()
            check(first == "Movie night" && moves == 0, "Robin came into \(first), and was moved \(moves) times")
            openSettings("General")
            tap("Go back to your last channel"); close()
            (first, moves) = again()
            check(first == mia.model.channels.values.first { $0.isDefault }?.name, "nothing chosen, and Robin came into \(first)")
            tap(holding("Movie night"), "the channel"); pause(1)
        }
        step("closed and opened again") {
            // Swiped away in the app switcher, as people do
            board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.998)).press(forDuration: 0.05, thenDragTo: board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)), withVelocity: .slow, thenHoldForDuration: 1)
            pause(1.5); shot("app-switcher")
            board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.03, thenDragTo: board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02)), withVelocity: .fast, thenHoldForDuration: 0)
            let away = Date()
            if until(6, { app.state == .notRunning }) {
                check(until(6) { mia.person("Robin") == nil }, "swiped away, and the server keeps Robin")
                note("swiped away: Mia saw Robin leave after \(Int(-away.timeIntervalSinceNow)) s")
            } else { note("the app switcher didn't close it (state \(app.state.rawValue))"); app.activate(); pause(2) }
            board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap(); pause(1)
            app.launch()
            connectButton(); check(seen("Gaming", 25), "it doesn't connect after being swiped away")
            until(5) { mia.person("Robin") != nil }
            // Ended without a word, as by iOS when memory is short
            app.terminate(); let gone = Date()
            check(until(60) { mia.person("Robin") == nil }, "the server keeps Robin after the app was ended")
            note("ended: Mia saw Robin leave after \(Int(-gone.timeIntervalSinceNow)) s")
            app.launch()
            check((nickname.value as? String) == "Robin", "the nickname is forgotten: \(String(describing: nickname.value))")
            connectButton()
            check(seen("Gaming", 25), "it doesn't connect")
            tap("Chat")
            check(seen("line 25 of", 6) || seen("hi Robin", 2), "the chat from before isn't there")
            tap("Channels")
        }
        step("a newer version is told") {
            // GitHub's last answer as the app keeps it, given from outside, and asked only now: it isn't asked again
            let answer = #"{"tag":"v9.0.0","page":"https://github.com/chadillac3006/Teamsheep/releases"}"#
            app.terminate()
            app.launchArguments = ["-updateFound", "<" + answer.utf8.map { String(format: "%02x", $0) }.joined() + ">", "-updateChecked", "\(Int(Date().timeIntervalSince1970))"]
            app.launch()
            let window = app.alerts["Teamsheep v9.0.0 is out"]
            check(window.waitForExistence(timeout: 15), "no window about the newer version")
            pause(1); shot("update-window")
            check(window.buttons["Download"].exists, "no way to the download")
            window.buttons["Not now"].tap(); pause(1)
            check(!window.exists, "the window stays"); check(seen("Teamsheep v9.0.0 is out", 4), "the card on the connect screen is gone too")
            app.terminate(); app.launch()
            check(window.waitForExistence(timeout: 15), "opened anew, and it isn't told again")
            window.buttons["Not now"].tap(); pause(1)
            app.launchArguments = []
            app.terminate(); app.launch(); pause(3)
            check(!window.exists && nickname.exists, "without a newer version there is still a window")
            connectButton(); check(seen("Gaming", 25), "it doesn't connect")
        }
        step("memory after the walk") {
            note("memory: " + ask("memory"))
            leaks("walk")
        }
        note("Mia's errors: \(mia.errors)"); note("Mia's losses: \(mia.losses)")
        mia.leave(); pause(1)
    }

    // MARK: Pieces

    private final class Box {
        private let lock = NSLock()
        private var v: Result<[UInt8], Error>?
        var value: Result<[UInt8], Error>? { lock.lock(); defer { lock.unlock() }; return v }
        func set(_ r: Result<[UInt8], Error>) { lock.lock(); v = r; lock.unlock() }
    }

    /// The big button (its tab has the same name).
    private func connectButton() {
        dropKeyboard()
        let all = app.buttons.matching(NSPredicate(format: "label ==[c] 'Connect'"))
        let big = all.element(boundBy: max(0, all.count - 1))
        for _ in 0..<5 where !big.isHittable { app.swipeUp(velocity: .slow); pause(0.3) }
        if big.isHittable { big.tap() } else { problem("the Connect button can't be reached") }
    }

    private func dropKeyboard() {
        guard app.keyboards.count > 0 else { return }
        for label in ["return", "Return", "done", "Done", "go", "Go"] { let b = app.keyboards.buttons[label]; if b.exists, b.isHittable { b.tap(); break } }
        pause(0.5)
    }

    private func openSettings(_ tab: String) {
        tap("Settings")
        check(app.textFields["settings.search"].waitForExistence(timeout: 6), "the settings don't open")
        if tab == "Advanced" { button("UI").swipeLeft() }
        tap(tab); pause(0.5)
    }

    /// iOS's recording sheet, if it is there.
    private func closeSystemSheet() {
        for a in [app, board] {
            for label in ["Cancel", "Close", "Done", "Dismiss"] { let b = a.buttons[label].firstMatch; if b.exists, b.isHittable { note("closed iOS's sheet with \(label)"); b.tap(); pause(1); return } }
        }
        if !button("Microphone").isHittable { board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap(); pause(1) }
    }

    private func flip(_ title: String) { if tap(button(title), "“\(title)”", 4) { pause(0.3); if button(title).isHittable { button(title).tap() }; pause(0.2) } }

    private func everySetting() throws {
        openSettings("General")
        tap("Away"); check(until(5) { mia.person("Robin")?.away == true }, "Mia doesn't see that Robin is away"); tap("Away")
        check(until(5) { mia.person("Robin")?.away == false }, "Robin stays away")
        for t in ["Mute during phone calls", "Pause streams during calls", "Allow joining spacer channels", "Headset button is push-to-talk", "Check for updates", "Show on the lock screen", "Keep the screen on"] { flip(t) }
        shot("settings-general")
        tap("What's new"); check(seen("Full changelog", 6) || seen("Fixed", 2), "what's new is empty"); shot("whats-new")
        // This version isn't out yet when it's tried here, so the one on GitHub is older
        // (the same button is in the settings below, covered by this window)
        let now = app.buttons.matching(NSPredicate(format: "label ==[c] %@", "Check for updates now")).allElementsBoundByIndex.last { $0.isHittable }
        check(now != nil, "there is no button for updates"); now?.tap()
        // GitHub answers sixty questions an hour from one address, and the cloud's Macs share theirs: then the button says that
        let newest = seen("You have the newest version.", 20)
        note("the button for updates: " + (newest ? "the newest version" : "GitHub didn't answer"))
        check(newest || seen("GitHub didn't answer", 2), "the button for updates says nothing"); shot("whats-new-checked")
        tap("Done"); pause(0.7)
        tap("License"); check(seen("GNU GENERAL PUBLIC LICENSE", 6), "there is no licence"); tap("Done"); pause(0.7)
        tap("Playback"); pause(0.5)
        for t in ["Media", "At your ear", "Phone call"] {
            tap(t); pause(2)
            try mia.talk(); pause(2); mia.hush()
        }
        flip("Use connected headphones"); shot("settings-playback")
        if app.sliders.firstMatch.waitForExistence(timeout: 4) { app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.5) }
        tap("Play a sound"); flip("Sound notifications")
        tap("Capture"); pause(0.5)
        flip("AI noise removal")
        tap("Continuous transmission"); let a = mia.voices(from: robin); pause(3)
        check(mia.voices(from: robin) - a > 80, "always open, and Mia got \(mia.voices(from: robin) - a) packets in 3 seconds")
        tap("Push-to-talk"); pause(1); let b = mia.voices(from: robin); pause(2)
        check(mia.voices(from: robin) - b < 5, "push-to-talk sends without a finger on the button"); shot("settings-capture")
        tap("Voice activation")
        tap("UI"); pause(0.5)
        for t in ["Light", "Automatic", "Dark"] { tap(t); pause(1); shot("theme-\(t)") }
        for t in ["85 %", "125 %", "100 %"] { tap(t); pause(1); shot("size-\(t.prefix(3).trimmingCharacters(in: .whitespaces))") }
        tap("Choose picture"); pickPhoto(add: false)
        if tap("Use this part", 12) { pause(2); shot("own-background") }
        tap("Remove"); pause(1)
        for t in ["At the bottom", "In the header", "Everything at the bottom", "Under the header"] { if button(t).waitForExistence(timeout: 3) { tap(t); pause(0.7) } else { note("no button place called \(t)") } }
        close()
        openSettings("Advanced")
        tap("Identities"); pause(1); shot("identities"); note("identities' buttons: \(app.buttons.allElementsBoundByIndex.map { $0.label })"); tap("Done"); pause(1)
        // What is on the screen behind it doesn't count
        let behind = Set(app.staticTexts.allElementsBoundByIndex.map { $0.label })
        tap("Open the debug log"); pause(1.5); shot("debug-log")
        let log = app.staticTexts.allElementsBoundByIndex.map { $0.label }.filter { !behind.contains($0) }.joined(separator: "\n") + app.textViews.allElementsBoundByIndex.compactMap { $0.value as? String }.joined()
        for secret in ["127.0.0.1", "Mia", "Sheep Meadow", "hello from the iPhone", "Gaming"] { check(!log.contains(secret), "the debug log names \(secret)") }
        try? log.write(to: Self.folder.appendingPathComponent("debug-log.txt"), atomically: true, encoding: .utf8)
        close(); pause(0.5)
        let search = app.textFields["settings.search"]
        for _ in 0..<4 where !search.isHittable { app.swipeDown() }
        write("noise", in: search, "the search"); check(seen("AI noise removal"), "the settings' search finds nothing"); dropKeyboard()
        close()
        check(button("Microphone").waitForExistence(timeout: 5), "the settings don't close")
    }

    // MARK: A long evening

    /// Only the streams, both ways, a few times, with WebRTC's own warnings and a look at what the encoder makes.
    func test3Streams() throws {
        try prepareServer()
        let logger = RTCCallbackLogger(); logger.severity = .warning
        let lock = NSLock(); var lines = [String: Int](), order = [String]()
        logger.start { m in
            // Counted, without the numbers that differ each time
            let k = m.replacingOccurrences(of: #"^\[[^\]]*\]\s*(\[[^\]]*\]\s*)?"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
            lock.lock(); if lines[k] == nil { order.append(k) }; lines[k, default: 0] += 1; lock.unlock()
        }
        for (p, w, h) in [("42e01f", 640, 360), ("640c1f", 640, 360), ("640c34", 640, 360), ("640c34", 720, 1560)] { note("encoder " + EncoderLook.at(p, w, h)) }
        // Where memory was asked for is remembered, so that `leaks` can say who lost it
        app.launchEnvironment["MallocStackLogging"] = "1"
        app.launch()
        if button("Connect").waitForExistence(timeout: 20) {
            write("Robin", in: app.textFields.element(boundBy: 0), "the nickname")
            write("127.0.0.1", in: app.textFields.element(boundBy: 1), "the address")
            connectButton()
        }
        _ = allow(12)
        guard seen("Gaming", 30) else { shot("streams-start"); return problem("it doesn't connect") }
        until(10) { robin > 0 }
        if let g = mia.channel("Gaming") { mia.join(g.id); tap(holding("Gaming"), "the channel") }
        pause(2)
        func formats(_ sdp: String?) -> String { (sdp ?? "none").components(separatedBy: "\r\n").filter { $0.hasPrefix("m=video") || ($0.hasPrefix("a=rtpmap") && $0.contains("/90000")) || $0.hasPrefix("a=fmtp") }.joined(separator: " | ") }
        for i in 0..<4 {
            mia.share(); until(15) { mia.streams.shareLive }
            let row = miaRow(); until(6) { row.exists && row.isHittable }
            row.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -52, dy: 0)).tap()
            let t = Date(); let ok = until(25) { redShare() > 0.04 }
            note("streams: watching \(i + 1): \(ok ? "picture after \(Int(-t.timeIntervalSinceNow)) s" : "nothing")"); check(ok, "watching \(i + 1) shows nothing")
            if i == 0 { note("streams: Mia offered: " + formats(mia.streams.debugOffer)) }
            tap("Stop watching"); until(5) { !button("Stop watching").exists }; mia.stopSharing(); pause(1)
        }
        for i in 0..<4 {
            tap("Share your screen"); tap("Go live"); pause(1.5); closeSystemSheet()
            let rec = Recording()
            check(until(10) { rec.start() }, "share \(i + 1): the app doesn't wait for the recording")
            check(until(12) { mia.person("Robin")?.streaming == true }, "share \(i + 1) doesn't start")
            mia.watch(robin); let t = Date(); let ok = until(25) { mia.look().frames > 10 }
            note("streams: sharing \(i + 1): \(ok ? "picture after \(Int(-t.timeIntervalSinceNow)) s" : "nothing")"); check(ok, "share \(i + 1): no picture")
            if i == 0 { note("streams: Mia answered: " + formats(mia.streams.debugAnswer)) }
            mia.stopWatching(); tap("Share your screen"); until(8) { mia.person("Robin")?.streaming == false }; rec.stop(); pause(1)
        }
        for _ in 0..<3 { tap("Disconnect"); check(button("Connect").waitForExistence(timeout: 8), "no connect screen"); pause(15); connectButton(); check(seen("Gaming", 25), "it doesn't connect"); pause(3) }
        leaks("streams"); note("ours in memory: " + ask("objects streams", 120))
        lock.lock(); let said = order.map { "\(lines[$0]!)× \($0)" }; lock.unlock()
        logger.stop()
        try? said.joined(separator: "\n").write(to: Self.folder.appendingPathComponent("webrtc.txt"), atomically: true, encoding: .utf8)
        mia.leave(); pause(1)
    }

    /// Only the notification of a private message, and where it goes when no banner shows.
    func test4Notice() throws {
        try prepareServer()
        app.launch()
        if button("Connect").waitForExistence(timeout: 20) {
            write("Robin", in: app.textFields.element(boundBy: 0), "the nickname")
            write("127.0.0.1", in: app.textFields.element(boundBy: 1), "the address")
            connectButton()
        }
        for i in 0..<12 where i < 12 {
            let alert = board.alerts.firstMatch
            if alert.waitForExistence(timeout: 1.5) {
                note("iOS asks: \(alert.label) \(alert.buttons.allElementsBoundByIndex.map { $0.label })"); shot("question-\(i)")
                _ = allow(2)
            }
        }
        guard seen("Gaming", 30) else { shot("notice-start"); return problem("it doesn't connect") }
        pause(90)       // a phone just started is busy with itself, and the server stands still beside it
        for i in 1...4 {
            miaBack(); until(30) { robin > 0 && !says("Connection lost").exists }
            let banner = board.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'still there? \(i)'")).firstMatch
            XCUIDevice.shared.press(.home); pause(i == 1 ? 2 : 8)
            mia.tell(robin, "are you still there? \(i)")
            // The server may take its time: what counts is what follows once the app has the message
            let came = until(40) { banner.exists }; shot("notice-\(i)")
            note("notice \(i): banner \(came), app's state \(app.state.rawValue); the app says: \(ask("said otification|The app |heard", 5))")
            if !came {
                board.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.002)).press(forDuration: 0.05, thenDragTo: board.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.8)))
                pause(2); shot("notice-\(i)-list"); note("notice \(i): in the list \(banner.exists)")
                XCUIDevice.shared.press(.home); pause(1)
            }
            check(came, "no notification of a private message (\(i))")
            if i == 4, came { banner.tap(); check(seen("still there? 4", 8), "a tap on the notification doesn't open the chat"); shot("notice-tapped") }
            app.activate(); pause(2)
        }
        mia.leave(); pause(1)
    }

    func test2ALongEvening() throws {
        try prepareServer()
        app.launch()
        if button("Connect").waitForExistence(timeout: 20) {
            write("Robin", in: app.textFields.element(boundBy: 0), "the nickname")
            write("127.0.0.1", in: app.textFields.element(boundBy: 1), "the address")
            connectButton()
        }
        _ = allow(12)
        guard seen("Gaming", 30) else { shot("evening-start"); return problem("it doesn't connect") }
        until(10) { robin > 0 }
        if let g = mia.channel("Gaming") { mia.join(g.id); tap(holding("Gaming"), "the channel") }
        pause(2)
        note("evening: memory at the start: " + ask("memory"))
        func round(_ what: String, _ times: Int, _ body: (Int) throws -> Void) {
            let before = megabytes()
            var marks = [Int]()
            miaBack()
            for i in 0..<times {
                var thrown: Error?
                if let why = TSCareful({ do { try body(i) } catch { thrown = error } }) { goOn(); problem("\(what), \(i + 1): cut short: \(why.prefix(300))") }
                if let e = thrown { problem("\(what), \(i + 1): \(e)") }
                if (i + 1) % max(1, times / 4) == 0 { marks.append(megabytes()) }
            }
            pause(4)
            let after = megabytes()
            note("evening: \(what) ×\(times): \(before) → \(marks) → \(after) MB")
            check(app.state == .runningForeground, "the app is gone after \(what)")
            // What is loaded once stays; what grows with every round doesn't belong
            if marks.count == 4 { check(marks[3] - marks[1] < 25, "\(what): memory keeps growing: \(marks) MB") }
        }
        round("streams watched and closed", 24) { i in
            if i == 0 { mia.share(); until(15) { mia.streams.shareLive } }
            let row = miaRow(); until(6) { row.exists && row.isHittable }
            row.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -52, dy: 0)).tap()
            check(until(20) { redShare() > 0.04 }, "stream \(i + 1) shows nothing")
            tap("Stop watching"); until(5) { !button("Stop watching").exists }
            if i == 23 { mia.stopSharing() }
        }
        round("shares of the screen", 12) { i in
            tap("Share your screen"); tap("Go live"); pause(1.5); closeSystemSheet()
            let rec = Recording()
            check(until(10) { rec.start() }, "share \(i + 1): the app doesn't wait for the recording")
            check(until(12) { mia.person("Robin")?.streaming == true }, "share \(i + 1) doesn't start")
            mia.watch(robin); check(until(20) { mia.look().frames > 10 }, "share \(i + 1): no picture (\(mia.streams.status); \(mia.look().frames) pictures; \(mia.errors.suffix(2)))"); mia.stopWatching()
            tap("Share your screen"); check(until(8) { mia.person("Robin")?.streaming == false }, "share \(i + 1) doesn't end"); rec.stop(); pause(1)
        }
        round("sheets opened and closed", 24) { _ in
            tap(miaRow(), "Mia's row"); pause(0.4); app.swipeDown(velocity: .fast); pause(0.5)
            tap("Settings"); pause(0.4); close()
        }
        round("channels changed", 32) { i in tap(holding(i % 2 == 0 ? "Movie night" : "Gaming"), "the channel"); pause(0.25) }
        round("messages", 400) { i in mia.say("message \(i) with some words in it"); if i % 10 == 9 { pause(0.3) } }
        // The server counts connections (see ServerMannersTests): not more often than it likes
        round("connecting and leaving", 8) { i in
            pause(18)
            tap("Disconnect"); check(button("Connect").waitForExistence(timeout: 8), "round \(i + 1): no connect screen")
            connectButton(); check(seen("Gaming", 25), "round \(i + 1): it doesn't connect")
        }
        round("two people talking for minutes", 4) { _ in
            until(10) { robin > 0 }; together()
            try mia.talk(); pause(45); check(talkingBlue(miaRow()) > 0.005 || !miaRow().exists, "Mia isn't heard any more"); mia.hush(); pause(1)
        }
        leaks("evening"); note("evening: memory at the end: " + ask("memory"))
        // What is still alive though its time is over: one connection, no stream, no video
        note("evening: ours in memory: " + ask("objects evening", 120))
        shot("evening-end")
        mia.leave(); pause(1)
    }

    /// Lost memory. What iOS (or the simulator's graphics) loses by itself is named and left out: see scripts/test-agent.sh.
    private func leaks(_ part: String) {
        let l = ask("leaks \(part)", 240)
        note("leaks: \(l)")
        check(l.contains("ours: 0"), "there are leaks: \(l)")
    }

    private func megabytes() -> Int { Int(ask("memory").split(separator: " ").first.map(String.init) ?? "") ?? -1 }
}
