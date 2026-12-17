import Foundation
import XCTest
@testable import OpenComputerUseKit

final class WebCDPInputTests: XCTestCase {
    func testDiscoveryOnlyRemembersConfirmedAbsenceForTheCurrentApp() throws {
        guard WebCDPInput.isEnabled else { throw XCTSkip("Page discovery disabled") }
        var discovery = WebCDPInput.Discovery()
        var attempts = 0
        func read(_ pid: pid_t) -> String? {
            attempts += 1
            return attempts == 1 ? nil : "App"
        }
        for pid: pid_t in [11, 11, 11, 22] {
            XCTAssertNil(discovery.resolveEndpoint(pid: pid, windowTitle: nil, read: read))
        }
        XCTAssertEqual(attempts, 3)
    }

    func testPageDragConvertsWindowChromeAndZoomAndRefusesChangedViewport() throws {
        let drag = WebCDPInput.PageDrag(pid: 1, url: "about:blank", frame: CGRect(x: 30, y: 50, width: 400, height: 300),
                                        from: CGPoint(x: 70, y: 110), to: CGPoint(x: 350, y: 330))
        var viewport = ["zoom": 2.0, "scale": 1.0, "clientWidth": 200.0, "clientHeight": 150.0]
        let (a, b) = try drag.viewportPoints(viewport)
        XCTAssertEqual(a, CGPoint(x: 20, y: 30))
        XCTAssertEqual(b, CGPoint(x: 160, y: 140))
        viewport["clientHeight"] = 140
        XCTAssertThrowsError(try drag.viewportPoints(viewport))
        viewport["clientHeight"] = 300
        XCTAssertThrowsError(try drag.viewportPoints(viewport))
    }

    func testInterceptedDropDispatchesOnceAndReleasesWithNoButtonsHeld() throws {
        var events: [String] = []
        var buttons: [Int] = []
        try WebCDPInput.performGesture(from: .zero, to: CGPoint(x: 200, y: 60), validate: {}, send: { _, params in
            events.append(try XCTUnwrap(params["type"] as? String))
            if let held = params["buttons"] as? Int { buttons.append(held) }
            if events.last == "drop" {
                XCTAssertEqual(params["x"] as? CGFloat, 200)
                XCTAssertEqual(params["y"] as? CGFloat, 60)
            }
            return [:]
        }, intercepted: { events.contains("mouseMoved") ? ["items": []] : nil })
        XCTAssertEqual(events.filter { $0 != "dragOver" }, ["mousePressed", "mouseMoved", "dragEnter", "drop", "mouseReleased"])
        XCTAssertTrue(events.contains("dragOver"))
        XCTAssertEqual(buttons, [1, 1, 0])
    }

    func testCancelledInterceptedDragReleasesOnceWithoutDroppingOrContinuing() {
        var events: [String] = []
        XCTAssertThrowsError(try WebCDPInput.performGesture(from: .zero, to: CGPoint(x: 100, y: 100), validate: {
            if events.last == "dragEnter" { throw SDKDomainError("CANCELLED", "cancelled", effect: "possible") }
        }, send: { _, params in
            events.append(try XCTUnwrap(params["type"] as? String))
            return [:]
        }, intercepted: { events.contains("mouseMoved") ? ["items": []] : nil })) { error in
            XCTAssertEqual((error as? SDKDomainError)?.code, "CANCELLED")
        }
        XCTAssertEqual(events, ["mousePressed", "mouseMoved", "dragEnter", "dragCancel", "mouseReleased"])
    }

    func testDiscoveryReadsRunningProcessAndRejectsExitedProcess() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/cat")
        child.arguments = ["-", "--remote-debugging-port=9222"]
        let input = Pipe()
        child.standardInput = input
        child.standardError = FileHandle.nullDevice
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        XCTAssertEqual(WebCDPInput.port(forPID: child.processIdentifier), 9222)
        child.terminate()
        child.waitUntilExit()
        XCTAssertNil(WebCDPInput.port(forPID: child.processIdentifier))
    }

    func testCommandLinePortParsing() {
        XCTAssertEqual(WebCDPInput.portFromCommandLine("Chrome --remote-debugging-port=9222 --user-data-dir=/tmp/x"), 9222)
        XCTAssertEqual(WebCDPInput.portFromCommandLine("\"/Applications/App.app/Contents/MacOS/App\" --remote-debugging-port=9333"), 9333)
        XCTAssertNil(WebCDPInput.portFromCommandLine("App --remote-debugging-pipe"))
        XCTAssertNil(WebCDPInput.portFromCommandLine("App"))
        XCTAssertNil(WebCDPInput.portFromCommandLine("App --remote-debugging-port=0"))
        XCTAssertNil(WebCDPInput.portFromCommandLine("App --remote-debugging-port=99999"))
    }

    func testUserDataDirParsing() {
        XCTAssertEqual(
            WebCDPInput.userDataDir(fromCommandLine: "App --user-data-dir=\"/Users/me/Library/Application Support/App\" --remote-debugging-port=1"),
            "/Users/me/Library/Application Support/App"
        )
        XCTAssertEqual(WebCDPInput.userDataDir(fromCommandLine: "App --user-data-dir=/tmp/profile"), "/tmp/profile")
        XCTAssertNil(WebCDPInput.userDataDir(fromCommandLine: "App"))
    }

    func testActivePortFileParsing() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("DevToolsActivePort")
        try "9223\n/devtools/browser/abc".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(WebCDPInput.portFromActivePortFile(file.path), 9223)
        XCTAssertNil(WebCDPInput.portFromActivePortFile(directory.appendingPathComponent("missing").path))
    }

    func testTargetSelection() {
        let targets = [
            WebCDPInput.Target(title: "Other", webSocketURL: "ws://other"),
            WebCDPInput.Target(title: "Docs", webSocketURL: "ws://docs"),
        ]
        XCTAssertEqual(WebCDPInput.selectTarget(targets, windowTitle: "Docs - Profile 1 - Microsoft Edge")?.webSocketURL, "ws://docs")
        XCTAssertEqual(WebCDPInput.selectTarget(targets, windowTitle: "Docs")?.webSocketURL, "ws://docs")
        XCTAssertEqual(WebCDPInput.selectTarget(targets, windowTitle: "Unknown")?.webSocketURL, "ws://other")
        XCTAssertNil(WebCDPInput.selectTarget([], windowTitle: "Docs"))
    }

    func testKeyDescriptors() {
        XCTAssertEqual(WebCDPInput.descriptor(forKey: "Return")?.key, "Enter")
        XCTAssertEqual(WebCDPInput.descriptor(forKey: "Return")?.virtualKey, 13)
        XCTAssertEqual(WebCDPInput.descriptor(forKey: "return")?.text, "\r")
        XCTAssertEqual(WebCDPInput.descriptor(forKey: "backspace")?.virtualKey, 8)
        XCTAssertEqual(WebCDPInput.descriptor(forKey: "f12")?.virtualKey, 0x7B)

        let plus = WebCDPInput.descriptor(forKey: "+")
        XCTAssertEqual(plus?.key, "+")
        XCTAssertEqual(plus?.text, "+")

        let chord = WebCDPInput.descriptor(forKey: "ctrl+shift+s")
        XCTAssertEqual(chord?.key, "s")
        XCTAssertEqual(chord?.modifiers, 2 | 8)

        XCTAssertEqual(WebCDPInput.descriptor(forKey: "ctrl++")?.key, "+")
        XCTAssertEqual(WebCDPInput.descriptor(forKey: "ctrl++")?.modifiers, 2)
        XCTAssertNil(WebCDPInput.descriptor(forKey: "ctrl+nonsense"))
    }
}
