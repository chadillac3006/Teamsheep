import XCTest
@testable import TSProto

final class LogPrivacyTests: XCTestCase {
    private func server(_ v: Any?) -> String { LogPrivacy.server(v) }
    private func person(_ v: Any?) -> String { LogPrivacy.person(v) }
    private func channel(_ v: Any?) -> String { LogPrivacy.channel(v) }
    private func folder(_ v: Any?) -> String { LogPrivacy.folder(v) }
    private func message(_ v: Any?) -> String { LogPrivacy.message(v) }
    private func text(_ v: Any?) -> String { LogPrivacy.text(v) }

    func testPlainKeepsTheValues() {
        // Test builds' own log: as written
        XCTAssertEqual(LogPrivacy.plain("Connecting to \(server("ts.example.com")):9987"), "Connecting to ts.example.com:9987")
        XCTAssertEqual(LogPrivacy.plain("Admin: kicked \(person("Jamie"))"), "Admin: kicked Jamie")
    }

    func testRunningNumbers() {
        let r = LogPrivacy.Redactor()
        XCTAssertEqual(r.redact("Connecting to \(server("ts.example.com")):9987"), "Connecting to [server 1]:9987")
        // The same one keeps its number (in any case), another gets the next, and each kind counts on its own
        XCTAssertEqual(r.redact("\(server("TS.Example.com")) again"), "[server 1] again")
        XCTAssertEqual(r.redact(server("voice.example.org")), "[server 2]")
        XCTAssertEqual(r.redact("Admin: moved \(person("Jamie")) to \(channel("Games"))"), "Admin: moved [person 1] to [channel 1]")
        XCTAssertEqual(r.redact("\(person("Lee")), \(person("Jamie"))"), "[person 2], [person 1]")
        XCTAssertEqual(r.redact("File list of \(folder("/Holiday photos")) failed"), "File list of [folder 1] failed")
        // A new run starts over
        XCTAssertEqual(LogPrivacy.Redactor().redact(server("voice.example.org")), "[server 1]")
    }

    func testWordsAndTexts() {
        let r = LogPrivacy.Redactor()
        // Someone's own words go altogether
        XCTAssertEqual(
            r.redact("Disconnected (KICKED): \(message("Kicked from the server: bye Jamie"))"),
            "Disconnected (KICKED): [message]"
        )
        XCTAssertEqual(r.redact("Disconnected\(message(""))"), "Disconnected")
        // Other text stays, without its addresses
        XCTAssertEqual(
            r.redact("Network error: \(text("Unable to resolve host \"ts.example.com\": No address associated with hostname"))"),
            "Network error: Unable to resolve host \"[host]\": No address associated with hostname"
        )
        XCTAssertEqual(
            r.redact("Server error 2568: \(text("insufficient client permissions"))"),
            "Server error 2568: insufficient client permissions"
        )
    }

    func testPatternNet() {
        // IP addresses, with and without a port; IPv6 whole, short and in brackets
        XCTAssertEqual(LogPrivacy.scrub("to 203.0.113.7:9987"), "to [address]:9987")
        XCTAssertEqual(LogPrivacy.scrub("2a14:1ec1:1102:0064:: and 2001:db8:85a3:0:0:8a2e:370:7334"), "[address] and [address]")
        XCTAssertEqual(LogPrivacy.scrub("[fe80::1]:10075"), "[[address]]:10075")
        // Host names, links and email addresses
        XCTAssertEqual(LogPrivacy.scrub("host ts.example.com failed"), "host [host] failed")
        XCTAssertEqual(LogPrivacy.scrub("open https://tmspk.gg/MW8RlC1u now"), "open [link] now")
        XCTAssertEqual(LogPrivacy.scrub("ts3server://voice.example.org?port=9988&nickname=Jamie"), "[link]")
        XCTAssertEqual(LogPrivacy.scrub("mail jamie.lee@example.com"), "mail [email]")
        // Keys and identities: a long run of base64 or hex
        XCTAssertEqual(LogPrivacy.scrub("identity MEwDAgcAAgEgAiEA8Kr9rq3UVYVv0b0gwDH9vUKhoIZ6O3n+Bc0J5PX4qoA="), "identity [key]")
        // What looks a little like them but isn't: times, versions, sizes, code
        for s in [
            "Stopped before at 14:30:27.123",
            "Started 1.5.0-debug on samsung SM-A566B, Android 16",
            "video 1080x1920 c2.exynos.h264.encoder, 27 fps",
            "at io.github.korppujauho.pocketts.Session.connect(Session.kt:338)",
            "java.net.UnknownHostException: oh no",
            "at android.os.Handler.dispatchMessage(Handler.java:103)",
            "Opening camera 0 (back, flash) at 1280x720, 10-30 fps",
        ] {
            XCTAssertEqual(LogPrivacy.scrub(s), s, s)
        }
    }

    func testNothingOfTheRealValuesIsLeft() {
        let r = LogPrivacy.Redactor()
        let secrets = ["ts.example.com", "203.0.113.7", "Jamie", "Secret Clan", "/Holiday photos", "bye Jamie", "voice.example.org", "2001:db8::1"]
        let lines = [
            "Connecting to \(server("ts.example.com")):9987 (DNS entry)",
            "Nickname lookup for \(server("myclan")) failed: \(text("connect to 203.0.113.7 timed out"))",
            "Admin: couldn't kick \(person("Jamie")), error 2568: \(text("insufficient client permissions"))",
            "Admin: couldn't edit \(channel("Secret Clan"))",
            "File list of \(folder("/Holiday photos")) in channel 5 failed: \(text("not found"))",
            "Disconnected (KICKED): \(message("Kicked from the server: bye Jamie"))",
            // Unmarked, as a future line might be: the pattern net still takes the addresses
            "Can't reach voice.example.org:9987 or 2001:db8::1",
        ]
        let out = lines.map { r.redact($0) }.joined(separator: "\n")
        for s in secrets { XCTAssertFalse(out.contains(s), "\"\(s)\" is still in:\n\(out)") }
    }
}
