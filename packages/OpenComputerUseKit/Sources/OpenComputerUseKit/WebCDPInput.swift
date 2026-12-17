import Foundation

/// Page input uses only debug channels exposed by the app at launch. A drag is never retried
/// through a second route once page dispatch begins.
enum WebCDPInput {
    struct Target: Equatable {
        let title: String
        let webSocketURL: String
        var pageURL: String? = nil
    }

    /// A page target resolved while observing a window, so input never has to discover it.
    struct Endpoint: Equatable {
        let webSocketURL: String
        let title: String
        var pageURL: String? = nil
    }

    enum Outcome {
        case delivered
        /// No DevTools endpoint for this window: safe to use Accessibility.
        case unavailable
        /// The page accepted the call but nothing changed. Retrying elsewhere would apply it twice.
        case notDelivered
    }

    struct KeyDescriptor: Equatable {
        let key: String
        let code: String
        let virtualKey: Int
        let text: String?
        let modifiers: Int
    }

    struct CDPFailure: Error {
        let message: String
    }

    static var isEnabled: Bool {
        let value = (ProcessInfo.processInfo.environment["OPEN_COMPUTER_USE_DISABLE_CDP"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return !["1", "true", "yes", "on"].contains(value)
    }

    // MARK: - Input

    /// Only a negative launch-flag check is stable for the lifetime of one running app session.
    struct Discovery {
        private var noFlagsPID: pid_t?

        mutating func resolveEndpoint(pid: pid_t, windowTitle: String?, read: (pid_t) -> String? = commandLine) -> Endpoint? {
            guard isEnabled, noFlagsPID != pid, let line = read(pid) else { return nil }
            guard portFromCommandLine(line) != nil || userDataDir(fromCommandLine: line) != nil else {
                noFlagsPID = pid
                return nil
            }
            guard let port = port(from: line),
                  let target = selectTarget(pageTargets(port: port), windowTitle: windowTitle) else { return nil }
            return Endpoint(webSocketURL: target.webSocketURL, title: target.title, pageURL: target.pageURL)
        }
    }

    struct PageDrag {
        let pid: pid_t
        let url: String
        let frame: CGRect
        let from: CGPoint
        let to: CGPoint

        func viewportPoints(_ viewport: [String: Any]) throws -> (CGPoint, CGPoint) {
            // AX includes the scrollbars. CDP reports the content viewport in CSS pixels.
            guard let zoom = viewport["zoom"] as? Double, zoom.isFinite, zoom > 0,
                  viewport["scale"] as? Double == 1,
                  let width = viewport["clientWidth"] as? Double, let height = viewport["clientHeight"] as? Double,
                  (-1...20).contains(frame.width - width * zoom), (-1...20).contains(frame.height - height * zoom) else {
                throw SDKDomainError("STALE_SNAPSHOT", "Page viewport changed")
            }
            func convert(_ p: CGPoint) throws -> CGPoint {
                let point = CGPoint(x: (p.x - frame.minX) / zoom, y: (p.y - frame.minY) / zoom)
                guard CGRect(x: 0, y: 0, width: width, height: height).contains(point) else {
                    throw SDKDomainError("STALE_SNAPSHOT", "Drag is outside the page viewport")
                }
                return point
            }
            return try (convert(from), convert(to))
        }
    }

    // Only connect to a page channel the application already exposed. Never start a debugger.
    static func drag(_ drag: PageDrag, endpoint: Endpoint) throws -> InputDelivery {
        let stale = SDKDomainError("STALE_SNAPSHOT", "Cannot uniquely bind the page to the observed window")
        try requireUsableComputerUseSession()
        guard isEnabled, endpoint.pageURL == drag.url, let page = URL(string: endpoint.webSocketURL), page.scheme == "ws",
              page.host == "127.0.0.1", let port = page.port, page.path.hasPrefix("/devtools/page/"),
              let version = URL(string: "http://127.0.0.1:\(port)/json/version"),
              let info = try? JSONSerialization.jsonObject(with: fetch(version)) as? [String: Any],
              let address = info["webSocketDebuggerUrl"] as? String,
              address.hasPrefix("ws://127.0.0.1:\(port)/devtools/browser/") else { throw stale }
        let session = try runSync { try await openSession(address) }
        defer { session.task.cancel(with: .normalClosure, reason: nil) }
        let processes = try session.request("SystemInfo.getProcessInfo")["processInfo"] as? [[String: Any]]
        guard processes?.contains(where: { $0["type"] as? String == "browser" && $0["id"] as? pid_t == drag.pid }) == true,
              let targets = try session.request("Target.getTargets")["targetInfos"] as? [[String: Any]] else { throw stale }
        let pages = targets.filter { $0["type"] as? String == "page" }
        guard pages.count == 1, pages[0]["targetId"] as? String == page.lastPathComponent,
              pages[0]["url"] as? String == drag.url,
              let id = try session.request("Target.attachToTarget", ["targetId": page.lastPathComponent, "flatten": true])["sessionId"] as? String else { throw stale }
        session.pageSession = id
        guard let metrics = try session.request("Page.getLayoutMetrics")["cssVisualViewport"] as? [String: Any] else { throw stale }
        let (start, end) = try drag.viewportPoints(metrics)
        try requireUsableComputerUseSession()
        try session.request("Input.setInterceptDrags", ["enabled": true])
        defer { _ = try? session.request("Input.setInterceptDrags", ["enabled": false]) }
        try session.request("Page.enable")
        guard let root = try session.request("Page.getFrameTree")["frameTree"] as? [String: Any],
              let frame = root["frame"] as? [String: Any], frame["url"] as? String == drag.url else { throw stale }
        try performGesture(from: start, to: end, send: session.request, intercepted: { session.dragData })
        return .page
    }

    static func performGesture(from start: CGPoint, to end: CGPoint,
                               validate: () throws -> Void = { try requireUsableComputerUseSession() },
                               send: (String, [String: Any]) throws -> [String: Any],
                               intercepted: () -> [String: Any]?) throws {
        var point = start
        var entered = false
        var pressed = false
        func mouse(_ type: String) throws {
            _ = try send("Input.dispatchMouseEvent", ["type": type, "x": point.x, "y": point.y,
                "button": "left", "buttons": type == "mouseReleased" ? 0 : 1, "clickCount": type == "mouseMoved" ? 0 : 1])
        }
        func dispatch(_ type: String, _ data: [String: Any]) throws {
            if type != "dragCancel" { try validate() }
            _ = try send("Input.dispatchDragEvent", ["type": type, "x": point.x, "y": point.y, "data": data])
        }
        try validate()
        do {
            pressed = true
            try mouse("mousePressed")
            for step in 1...10 {
                Thread.sleep(forTimeInterval: 0.016)
                try validate()
                let t = CGFloat(step) / 10
                point = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
                if let data = intercepted() {
                    if !entered { try dispatch("dragEnter", data); entered = true }
                    try dispatch("dragOver", data)
                } else {
                    try mouse("mouseMoved")
                }
            }
            try validate()
            if let data = intercepted() {
                if !entered { try dispatch("dragEnter", data); try dispatch("dragOver", data) }
                try dispatch("drop", data)
            }
            pressed = false
            try mouse("mouseReleased")
        } catch {
            if pressed {
                if let data = intercepted() { try? dispatch("dragCancel", data) }
                do { try mouse("mouseReleased") } catch {
                    throw SDKDomainError("CLEANUP_FAILED", "Could not confirm the page mouse release", effect: "possible")
                }
            }
            if let error = error as? SDKDomainError { throw error }
            throw SDKDomainError("TARGET_UNAVAILABLE", "Page drag interrupted. Observe before retrying.", effect: "possible")
        }
    }

    static func insertText(_ text: String, endpoint: Endpoint) -> Outcome {
        guard isEnabled, !text.isEmpty else { return .unavailable }
        let focusParams = objectJSON([
            "expression": focusExpression,
            "returnByValue": true,
            "awaitPromise": true,
        ])
        let insertParams = objectJSON(["text": text])
        let valueParams = objectJSON([
            "expression": activeValueExpression,
            "returnByValue": true,
            "awaitPromise": true,
        ])
        do {
            let reply = try runSync { () -> (focus: Data, value: Data) in
                let session = try await openSession(endpoint.webSocketURL)
                defer { session.task.cancel(with: .normalClosure, reason: nil) }
                let focus = try await session.call(method: "Runtime.evaluate", paramsJSON: focusParams)
                _ = try await session.call(method: "Input.insertText", paramsJSON: insertParams)
                let value = try await session.call(method: "Runtime.evaluate", paramsJSON: valueParams)
                return (focus, value)
            }
            guard let before = decodeFocus(reply.focus), before.focused else { return .unavailable }
            guard let after = decodeString(reply.value) else { return .unavailable }
            return after.count > before.value.count ? .delivered : .notDelivered
        } catch {
            return .unavailable
        }
    }

    static func pressKey(_ key: String, endpoint: Endpoint) -> Outcome {
        guard isEnabled, let descriptor = descriptor(forKey: key) else { return .unavailable }
        let down = keyEventJSON(descriptor, type: "keyDown")
        let up = keyEventJSON(descriptor, type: "keyUp")
        do {
            try runSync { () -> Void in
                let session = try await openSession(endpoint.webSocketURL)
                defer { session.task.cancel(with: .normalClosure, reason: nil) }
                _ = try await session.call(method: "Input.dispatchKeyEvent", paramsJSON: down)
                _ = try await session.call(method: "Input.dispatchKeyEvent", paramsJSON: up)
            }
            return .delivered
        } catch {
            return .unavailable
        }
    }

    // MARK: - Discovery

    static func port(forPID pid: pid_t) -> Int? {
        commandLine(pid: pid).flatMap { port(from: $0) }
    }

    private static func port(from line: String) -> Int? {
        if let port = portFromCommandLine(line) {
            return port
        }
        guard let directory = userDataDir(fromCommandLine: line) else { return nil }
        let path = (directory as NSString).appendingPathComponent("DevToolsActivePort")
        return portFromActivePortFile(path)
    }

    static func commandLine(pid: pid_t) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-o", "command=", "-p", String(pid)]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        // Drain stdout before waiting. waitUntilExit polls the caller's run loop even after EOF.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        exited.wait()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func portFromCommandLine(_ line: String) -> Int? {
        let prefix = "--remote-debugging-port="
        guard let range = line.range(of: prefix) else { return nil }
        let rest = line[range.upperBound...]
        let digits = rest.prefix { $0.isNumber }
        guard let port = Int(digits), port > 0, port <= 65535 else { return nil }
        return port
    }

    static func userDataDir(fromCommandLine line: String) -> String? {
        let prefix = "--user-data-dir="
        guard let range = line.range(of: prefix) else { return nil }
        let rest = line[range.upperBound...]
        if rest.hasPrefix("\"") {
            let inner = rest.dropFirst()
            guard let closing = inner.firstIndex(of: "\"") else { return nil }
            let value = String(inner[inner.startIndex..<closing])
            return value.isEmpty ? nil : value
        }
        let value = rest.prefix { $0 != " " && $0 != "\t" }
        return value.isEmpty ? nil : String(value)
    }

    static func portFromActivePortFile(_ path: String) -> Int? {
        guard let content = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let firstLine = content.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).first ?? ""
        guard let port = Int(firstLine.trimmingCharacters(in: .whitespaces)), port > 0, port <= 65535 else { return nil }
        return port
    }

    static func pageTargets(port: Int) -> [Target] {
        guard let url = URL(string: "http://127.0.0.1:\(port)/json/list") else { return [] }
        guard let data = try? fetch(url),
              let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            guard entry["type"] as? String == "page",
                  let webSocketURL = entry["webSocketDebuggerUrl"] as? String,
                  !webSocketURL.isEmpty else { return nil }
            return Target(title: entry["title"] as? String ?? "", webSocketURL: webSocketURL, pageURL: entry["url"] as? String)
        }
    }

    /// Exact title first, then a prefix match in either direction (browsers append the profile name).
    static func selectTarget(_ targets: [Target], windowTitle: String?) -> Target? {
        guard !targets.isEmpty else { return nil }
        if let windowTitle, !windowTitle.isEmpty {
            if let exact = targets.first(where: { $0.title == windowTitle }) { return exact }
            if let prefix = targets.first(where: {
                !$0.title.isEmpty && (windowTitle.hasPrefix($0.title) || $0.title.hasPrefix(windowTitle))
            }) { return prefix }
        }
        return targets.first
    }

    // MARK: - Key table

    static func descriptor(forKey key: String) -> KeyDescriptor? {
        guard let chord = splitChord(key) else { return nil }
        let main = chord.main
        var descriptor: KeyDescriptor
        if let named = namedKeys[main.lowercased()] {
            descriptor = named
        } else if main.count == 1, let scalar = main.uppercased().unicodeScalars.first {
            descriptor = KeyDescriptor(
                key: main,
                code: "Key" + main.uppercased(),
                virtualKey: Int(scalar.value),
                text: main,
                modifiers: 0
            )
        } else if let index = functionKeyIndex(main) {
            descriptor = KeyDescriptor(key: main, code: main, virtualKey: 0x70 + index - 1, text: nil, modifiers: 0)
        } else {
            return nil
        }
        var modifiers = descriptor.modifiers
        if chord.alt { modifiers |= 1 }
        if chord.control { modifiers |= 2 }
        if chord.meta { modifiers |= 4 }
        if chord.shift { modifiers |= 8 }
        return KeyDescriptor(
            key: descriptor.key,
            code: descriptor.code,
            virtualKey: descriptor.virtualKey,
            text: descriptor.text,
            modifiers: modifiers
        )
    }

    private static let namedKeys: [String: KeyDescriptor] = [
        "return": KeyDescriptor(key: "Enter", code: "Enter", virtualKey: 13, text: "\r", modifiers: 0),
        "enter": KeyDescriptor(key: "Enter", code: "Enter", virtualKey: 13, text: "\r", modifiers: 0),
        "tab": KeyDescriptor(key: "Tab", code: "Tab", virtualKey: 9, text: nil, modifiers: 0),
        "escape": KeyDescriptor(key: "Escape", code: "Escape", virtualKey: 27, text: nil, modifiers: 0),
        "esc": KeyDescriptor(key: "Escape", code: "Escape", virtualKey: 27, text: nil, modifiers: 0),
        "backspace": KeyDescriptor(key: "Backspace", code: "Backspace", virtualKey: 8, text: nil, modifiers: 0),
        "delete": KeyDescriptor(key: "Delete", code: "Delete", virtualKey: 46, text: nil, modifiers: 0),
        "space": KeyDescriptor(key: " ", code: "Space", virtualKey: 32, text: " ", modifiers: 0),
        "left": KeyDescriptor(key: "ArrowLeft", code: "ArrowLeft", virtualKey: 37, text: nil, modifiers: 0),
        "up": KeyDescriptor(key: "ArrowUp", code: "ArrowUp", virtualKey: 38, text: nil, modifiers: 0),
        "right": KeyDescriptor(key: "ArrowRight", code: "ArrowRight", virtualKey: 39, text: nil, modifiers: 0),
        "down": KeyDescriptor(key: "ArrowDown", code: "ArrowDown", virtualKey: 40, text: nil, modifiers: 0),
        "home": KeyDescriptor(key: "Home", code: "Home", virtualKey: 36, text: nil, modifiers: 0),
        "end": KeyDescriptor(key: "End", code: "End", virtualKey: 35, text: nil, modifiers: 0),
        "page_up": KeyDescriptor(key: "PageUp", code: "PageUp", virtualKey: 33, text: nil, modifiers: 0),
        "prior": KeyDescriptor(key: "PageUp", code: "PageUp", virtualKey: 33, text: nil, modifiers: 0),
        "page_down": KeyDescriptor(key: "PageDown", code: "PageDown", virtualKey: 34, text: nil, modifiers: 0),
        "next": KeyDescriptor(key: "PageDown", code: "PageDown", virtualKey: 34, text: nil, modifiers: 0),
        "insert": KeyDescriptor(key: "Insert", code: "Insert", virtualKey: 45, text: nil, modifiers: 0),
    ]

    private struct Chord {
        let main: String
        let shift: Bool
        let control: Bool
        let alt: Bool
        let meta: Bool
    }

    /// Splits "ctrl+shift+s" into its key and modifiers. A trailing '+' is the key itself.
    private static func splitChord(_ key: String) -> Chord? {
        var main = key
        var shift = false
        var control = false
        var alt = false
        var meta = false
        while let index = main.firstIndex(of: "+"), index != main.startIndex, main.index(after: index) != main.endIndex {
            switch main[main.startIndex..<index].lowercased() {
            case "ctrl", "control": control = true
            case "shift": shift = true
            case "alt": alt = true
            case "super", "win", "cmd", "meta": meta = true
            default: return nil
            }
            main = String(main[main.index(after: index)...])
        }
        guard !main.isEmpty else { return nil }
        return Chord(main: main, shift: shift, control: control, alt: alt, meta: meta)
    }

    private static func functionKeyIndex(_ key: String) -> Int? {
        guard key.count >= 2, key.count <= 3, key.lowercased().hasPrefix("f") else { return nil }
        guard let index = Int(key.dropFirst()), index >= 1, index <= 12 else { return nil }
        return index
    }

    // MARK: - Transport

    final class Session: @unchecked Sendable {
        let task: URLSessionWebSocketTask
        private let counter = NSLock()
        private var nextIdentifier = 0
        var pageSession: String?
        private let intercepted = Box<Data>()
        var dragData: [String: Any]? {
            guard let data = intercepted.get() else { return nil }
            return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }

        @discardableResult
        func request(_ method: String, _ params: [String: Any] = [:]) throws -> [String: Any] {
            let json = objectJSON(params)
            let result = try runSync(timeout: 2, onTimeout: { task.cancel(with: .goingAway, reason: nil) }) {
                try await self.call(method: method, paramsJSON: json)
            }
            return try JSONSerialization.jsonObject(with: result) as? [String: Any] ?? [:]
        }

        init(task: URLSessionWebSocketTask) {
            self.task = task
        }

        func call(method: String, paramsJSON: String) async throws -> Data {
            let identifier = counter.withLock {
                nextIdentifier += 1
                return nextIdentifier
            }
            let escapedMethod = objectJSON(method)
            let routing = pageSession.map { "\"sessionId\":\(objectJSON($0))," } ?? ""
            let payload = "{\(routing)\"id\":\(identifier),\"method\":\(escapedMethod),\"params\":\(paramsJSON)}"
            try await task.send(.string(payload))
            while true {
                let message = try await task.receive()
                let data: Data
                switch message {
                case let .string(text):
                    data = Data(text.utf8)
                case let .data(value):
                    data = value
                @unknown default:
                    continue
                }
                guard let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                if let pageSession, envelope["sessionId"] as? String != pageSession { continue }
                if pageSession != nil, let method = envelope["method"] as? String,
                   let params = envelope["params"] as? [String: Any] {
                    if method == "Page.frameNavigated", let frame = params["frame"] as? [String: Any], frame["parentId"] == nil {
                        task.cancel(with: .goingAway, reason: nil)
                        throw CDPFailure(message: "Page changed during drag")
                    }
                    if method == "Input.dragIntercepted", var data = params["data"] as? [String: Any] {
                        data.removeValue(forKey: "files")
                        intercepted.set(try JSONSerialization.data(withJSONObject: data))
                    }
                }
                guard let responseID = envelope["id"] as? Int, responseID == identifier else { continue }
                if let error = envelope["error"] as? [String: Any] {
                    throw CDPFailure(message: error["message"] as? String ?? "DevTools error")
                }
                let result = envelope["result"] ?? [String: Any]()
                return (try? JSONSerialization.data(withJSONObject: result)) ?? Data("{}".utf8)
            }
        }
    }

    private static func openSession(_ webSocketURL: String) async throws -> Session {
        guard let url = URL(string: webSocketURL) else { throw CDPFailure(message: "invalid endpoint") }
        let task = URLSession.shared.webSocketTask(with: url)
        task.resume()
        return Session(task: task)
    }

    private static func fetch(_ url: URL) throws -> Data {
        try runSync {
            let (data, _) = try await URLSession.shared.data(from: url)
            return data
        }
    }

    private final class Box<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Value?

        func set(_ newValue: Value) {
            lock.lock()
            value = newValue
            lock.unlock()
        }

        func get() -> Value? {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    /// The SDK action path is synchronous; bridge to the async transport with a bounded wait.
    private static func runSync<T: Sendable>(timeout: TimeInterval = 15, onTimeout: () -> Void = {}, _ body: @escaping @Sendable () async throws -> T) throws -> T {
        let semaphore = DispatchSemaphore(value: 0)
        let box = Box<Result<T, Error>>()
        Task.detached {
            do {
                box.set(.success(try await body()))
            } catch {
                box.set(.failure(error))
            }
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + timeout) == .success else {
            onTimeout()
            throw CDPFailure(message: "DevTools call timed out")
        }
        guard let result = box.get() else { throw CDPFailure(message: "DevTools call produced no result") }
        return try result.get()
    }

    // MARK: - Payloads

    private static let focusExpression = """
    (function () {
      function editable(element) {
        if (!element) return false;
        if (element.isContentEditable) return true;
        return /^(INPUT|TEXTAREA)$/.test(element.tagName) && !element.disabled && !element.readOnly;
      }
      var active = document.activeElement;
      if (editable(active)) {
        return { focused: true, value: active.value == null ? '' : String(active.value) };
      }
      var selector = 'input:not([type=hidden]):not([type=button]):not([type=submit]):not([type=checkbox]):not([type=radio]),textarea,[contenteditable=true]';
      var candidates = Array.prototype.slice.call(document.querySelectorAll(selector));
      for (var index = 0; index < candidates.length; index++) {
        var element = candidates[index];
        var rect = element.getBoundingClientRect();
        if (rect.width <= 0 || rect.height <= 0) continue;
        element.focus();
        return { focused: true, value: element.value == null ? '' : String(element.value) };
      }
      return { focused: false };
    })()
    """

    private static let activeValueExpression = """
    document.activeElement
      ? String(document.activeElement.value == null ? document.activeElement.textContent : document.activeElement.value)
      : ''
    """

    private static func keyEventJSON(_ descriptor: KeyDescriptor, type: String) -> String {
        var payload: [String: Any] = [
            "type": type,
            "key": descriptor.key,
            "code": descriptor.code,
            "windowsVirtualKeyCode": descriptor.virtualKey,
            "nativeVirtualKeyCode": descriptor.virtualKey,
            "modifiers": descriptor.modifiers,
        ]
        if let text = descriptor.text {
            payload["text"] = text
            payload["unmodifiedText"] = text
        }
        return objectJSON(payload)
    }

    private static func objectJSON(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    private static func decodeFocus(_ data: Data) -> (focused: Bool, value: String)? {
        guard let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = envelope["result"] as? [String: Any],
              let value = result["value"] as? [String: Any] else { return nil }
        return (value["focused"] as? Bool ?? false, value["value"] as? String ?? "")
    }

    private static func decodeString(_ data: Data) -> String? {
        guard let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = envelope["result"] as? [String: Any] else { return nil }
        return result["value"] as? String
    }
}
