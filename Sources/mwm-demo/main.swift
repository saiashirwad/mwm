import AppKit
import ApplicationServices

enum DemoError: Error, CustomStringConvertible {
    case accessibilityPermissionMissing
    case accessibilityCallFailed(operation: String, error: AXError)
    case unexpectedAttributeType(String)
    case noFocusedApplication
    case noFocusedWindow
    case noScreenForWindow
    case invalidArguments(String)
    case eventTapUnavailable

    var description: String {
        switch self {
        case .accessibilityPermissionMissing:
            "Accessibility permission is missing. Enable this executable in System Settings > Privacy & Security > Accessibility, then run it again."
        case let .accessibilityCallFailed(operation, error):
            "\(operation) failed with AX error \(error.rawValue)."
        case let .unexpectedAttributeType(attribute):
            "The focused window returned an unexpected value for \(attribute)."
        case .noFocusedApplication:
            "macOS did not report a focused application."
        case .noFocusedWindow:
            "The focused application did not report a focused window."
        case .noScreenForWindow:
            "No screen contains the center of the focused window."
        case let .invalidArguments(message):
            message
        case .eventTapUnavailable:
            "Could not create the mouse event tap. Enable Input Monitoring and Accessibility for this executable, then run it again."
        }
    }
}

/// A small Swift wrapper around the C-based Accessibility API.
struct AccessibilityElement {
    let rawValue: AXUIElement

    static func application(processIdentifier: pid_t) -> Self {
        Self(rawValue: AXUIElementCreateApplication(processIdentifier))
    }

    func attribute<T>(_ name: String, as type: T.Type = T.self) throws -> T {
        var rawValue: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(
            self.rawValue,
            name as CFString,
            &rawValue
        )

        guard error == .success else {
            throw DemoError.accessibilityCallFailed(
                operation: "Reading \(name)",
                error: error
            )
        }
        guard let value = rawValue as? T else {
            throw DemoError.unexpectedAttributeType(name)
        }
        return value
    }

    func element(_ attribute: String) throws -> Self {
        Self(rawValue: try self.attribute(attribute))
    }

    func elements(_ attribute: String) throws -> [Self] {
        let elements: [AXUIElement] = try self.attribute(attribute)
        return elements.map(Self.init)
    }

    func isAttributeSettable(_ attribute: String) -> Bool {
        var settable = DarwinBoolean(false)
        let error = AXUIElementIsAttributeSettable(
            rawValue,
            attribute as CFString,
            &settable
        )
        return error == .success && settable.boolValue
    }

    func point(_ attribute: String) throws -> CGPoint {
        let value: AXValue = try self.attribute(attribute)
        var point = CGPoint.zero

        guard
            AXValueGetType(value) == .cgPoint,
            AXValueGetValue(value, .cgPoint, &point)
        else {
            throw DemoError.unexpectedAttributeType(attribute)
        }
        return point
    }

    func size(_ attribute: String) throws -> CGSize {
        let value: AXValue = try self.attribute(attribute)
        var size = CGSize.zero

        guard
            AXValueGetType(value) == .cgSize,
            AXValueGetValue(value, .cgSize, &size)
        else {
            throw DemoError.unexpectedAttributeType(attribute)
        }
        return size
    }

    func frame() throws -> CGRect {
        try CGRect(
            origin: point(kAXPositionAttribute),
            size: size(kAXSizeAttribute)
        )
    }

    func setPosition(_ position: CGPoint) throws -> Duration {
        var position = position
        guard let value = AXValueCreate(.cgPoint, &position) else {
            throw DemoError.unexpectedAttributeType("window position")
        }

        let clock = ContinuousClock()
        let start = clock.now
        try setAttribute(kAXPositionAttribute, to: value)
        return start.duration(to: clock.now)
    }

    func setFrame(_ frame: CGRect) throws -> Duration {
        var position = frame.origin
        var size = frame.size

        guard
            let positionValue = AXValueCreate(.cgPoint, &position),
            let sizeValue = AXValueCreate(.cgSize, &size)
        else {
            throw DemoError.unexpectedAttributeType("window frame")
        }

        let clock = ContinuousClock()
        let start = clock.now
        try setAttribute(kAXPositionAttribute, to: positionValue)
        try setAttribute(kAXSizeAttribute, to: sizeValue)
        return start.duration(to: clock.now)
    }

    private func setAttribute(_ name: String, to value: CFTypeRef) throws {
        let error = AXUIElementSetAttributeValue(rawValue, name as CFString, value)
        guard error == .success else {
            throw DemoError.accessibilityCallFailed(
                operation: "Setting \(name)",
                error: error
            )
        }
    }

    static func window(at point: CGPoint) -> Self? {
        var rawElement: AXUIElement?
        let error = AXUIElementCopyElementAtPosition(
            AXUIElementCreateSystemWide(),
            Float(point.x),
            Float(point.y),
            &rawElement
        )
        guard error == .success, let rawElement else {
            return nil
        }

        var element = Self(rawValue: rawElement)
        for _ in 0..<20 {
            let role: String? = try? element.attribute(kAXRoleAttribute)
            if role == kAXWindowRole {
                return element
            }
            guard let parent = try? element.element(kAXParentAttribute) else {
                return nil
            }
            element = parent
        }
        return nil
    }
}

struct WindowSnapshot {
    let element: AccessibilityElement
    let pid: pid_t
    let title: String
    let frame: CGRect

    static func focused() throws -> Self {
        guard let frontmostApplication = NSWorkspace.shared.frontmostApplication else {
            throw DemoError.noFocusedApplication
        }
        let application = AccessibilityElement.application(
            processIdentifier: frontmostApplication.processIdentifier
        )

        guard let window = try? application.element(kAXFocusedWindowAttribute) else {
            throw DemoError.noFocusedWindow
        }

        return try snapshot(element: window)
    }

    static func tileableWindows() -> [Self] {
        NSWorkspace.shared.runningApplications
            .filter {
                $0.activationPolicy == .regular
                    && !$0.isTerminated
                    && !$0.isHidden
            }
            .flatMap { application in
                let element = AccessibilityElement.application(
                    processIdentifier: application.processIdentifier
                )
                let windows = (try? element.elements(kAXWindowsAttribute)) ?? []
                return windows.compactMap { try? tileableSnapshot(element: $0) }
            }
    }

    private static func tileableSnapshot(
        element: AccessibilityElement
    ) throws -> Self? {
        let role: String = try element.attribute(kAXRoleAttribute)
        let subrole: String = try element.attribute(kAXSubroleAttribute)
        let minimized: Bool = (try? element.attribute(kAXMinimizedAttribute)) ?? false
        let fullscreen: Bool = (try? element.attribute("AXFullScreen")) ?? false

        guard
            role == kAXWindowRole,
            subrole == kAXStandardWindowSubrole,
            !minimized,
            !fullscreen,
            element.isAttributeSettable(kAXPositionAttribute),
            element.isAttributeSettable(kAXSizeAttribute)
        else {
            return nil
        }

        let snapshot = try snapshot(element: element)
        guard
            snapshot.frame.width.isFinite,
            snapshot.frame.height.isFinite,
            snapshot.frame.width > 0,
            snapshot.frame.height > 0
        else {
            return nil
        }
        return snapshot
    }

    private static func snapshot(element: AccessibilityElement) throws -> Self {
        var pid: pid_t = 0
        let error = AXUIElementGetPid(element.rawValue, &pid)
        guard error == .success else {
            throw DemoError.accessibilityCallFailed(
                operation: "Reading window PID",
                error: error
            )
        }

        return Self(
            element: element,
            pid: pid,
            title: (try? element.attribute(kAXTitleAttribute)) ?? "<untitled>",
            frame: try element.frame()
        )
    }
}

enum ScreenGeometry {
    static func accessibilityFrame(for screen: NSScreen) -> CGRect {
        let primaryScreenTop = NSScreen.screens.first?.frame.maxY ?? 0
        let frame = screen.visibleFrame

        return CGRect(
            x: frame.minX,
            y: primaryScreenTop - frame.maxY,
            width: frame.width,
            height: frame.height
        )
    }

    static func screen(containing windowFrame: CGRect) -> NSScreen? {
        NSScreen.screens.first {
            accessibilityFrame(for: $0).contains(windowFrame.center)
        }
    }

    static func leftHalf(of screen: NSScreen) -> CGRect {
        let frame = accessibilityFrame(for: screen)
        return CGRect(
            x: frame.minX,
            y: frame.minY,
            width: frame.width / 2,
            height: frame.height
        ).integral
    }

    static func equalColumns(count: Int, on screen: NSScreen) -> [CGRect] {
        guard count > 0 else {
            return []
        }

        let frame = accessibilityFrame(for: screen)
        return (0..<count).map { index in
            let left = frame.minX
                + frame.width * CGFloat(index) / CGFloat(count)
            let right = frame.minX
                + frame.width * CGFloat(index + 1) / CGFloat(count)

            return CGRect(
                x: left,
                y: frame.minY,
                width: right - left,
                height: frame.height
            ).integral
        }
    }
}

enum Command {
    case inspect
    case probe
    case left
    case tile
    case drag
    case resize(width: CGFloat, height: CGFloat)

    static let usage = """
        Usage:
          mwm-demo inspect              Print the focused window and monitor
          mwm-demo probe                Move a window left, measure AX, then restore it
          mwm-demo left                 Snap the focused window to the left half
          mwm-demo tile                 Tile windows on the focused display in columns
          mwm-demo drag                 Run Left Option mouse move and resize mode
          mwm-demo resize WIDTH HEIGHT  Resize while preserving the top-left position
        """

    init(arguments: ArraySlice<String>) throws {
        guard let name = arguments.first else {
            throw DemoError.invalidArguments(Self.usage)
        }

        switch name {
        case "inspect":
            self = .inspect
        case "probe":
            self = .probe
        case "left":
            self = .left
        case "tile":
            self = .tile
        case "drag":
            self = .drag
        case "resize":
            guard
                arguments.count == 3,
                let width = Double(arguments[arguments.index(after: arguments.startIndex)]),
                let height = Double(arguments[arguments.index(arguments.startIndex, offsetBy: 2)]),
                width.isFinite,
                height.isFinite,
                width > 0,
                height > 0
            else {
                throw DemoError.invalidArguments(
                    "resize requires a positive WIDTH and HEIGHT.\n\n\(Self.usage)"
                )
            }
            self = .resize(width: width, height: height)
        default:
            throw DemoError.invalidArguments(Self.usage)
        }
    }
}

func requireAccessibilityPermission() throws {
    let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
    guard AXIsProcessTrustedWithOptions(options) else {
        throw DemoError.accessibilityPermissionMissing
    }
}

func describe(_ snapshot: WindowSnapshot) {
    let applicationName = NSRunningApplication(processIdentifier: snapshot.pid)?
        .localizedName ?? "unknown"

    print("app:   \(applicationName) (pid \(snapshot.pid))")
    print("title: \(snapshot.title)")
    print("frame: \(snapshot.frame.integral)")
}

func inspect() throws {
    try requireAccessibilityPermission()
    let window = try WindowSnapshot.focused()
    describe(window)

    guard let screen = ScreenGeometry.screen(containing: window.frame) else {
        print("screen: <not found>")
        return
    }

    print("screen: \(screen.localizedName)")
    print(
        "usable AX frame: \(ScreenGeometry.accessibilityFrame(for: screen).integral)"
    )
}

func snapFocusedWindowLeft() throws {
    try requireAccessibilityPermission()
    let window = try WindowSnapshot.focused()
    guard let screen = ScreenGeometry.screen(containing: window.frame) else {
        throw DemoError.noScreenForWindow
    }

    let targetFrame = ScreenGeometry.leftHalf(of: screen)
    let duration = try window.element.setFrame(targetFrame)

    print("snapped \(window.title) to \(targetFrame)")
    print("AX setters returned in \(duration.milliseconds) ms")
}

func resizeFocusedWindow(width: CGFloat, height: CGFloat) throws {
    try requireAccessibilityPermission()
    let window = try WindowSnapshot.focused()
    var targetFrame = window.frame
    targetFrame.size = CGSize(width: width, height: height)

    let duration = try window.element.setFrame(targetFrame)
    print("resized \(window.title) to \(targetFrame.integral)")
    print("AX setters returned in \(duration.milliseconds) ms")
}

func tileWindowsOnFocusedDisplay() throws {
    try requireAccessibilityPermission()
    let focusedWindow = try WindowSnapshot.focused()
    guard let screen = ScreenGeometry.screen(containing: focusedWindow.frame) else {
        throw DemoError.noScreenForWindow
    }

    let screenFrame = ScreenGeometry.accessibilityFrame(for: screen)
    let windows = WindowSnapshot.tileableWindows()
        .filter { screenFrame.contains($0.frame.center) }
        .sorted {
            if $0.frame.minX != $1.frame.minX {
                return $0.frame.minX < $1.frame.minX
            }
            if $0.frame.minY != $1.frame.minY {
                return $0.frame.minY < $1.frame.minY
            }
            if $0.pid != $1.pid {
                return $0.pid < $1.pid
            }
            return $0.title < $1.title
        }

    let targetFrames = ScreenGeometry.equalColumns(
        count: windows.count,
        on: screen
    )
    var tiledCount = 0

    for (window, targetFrame) in zip(windows, targetFrames) {
        do {
            _ = try window.element.setFrame(targetFrame)
            tiledCount += 1
        } catch {
            fputs("skipped \(window.title): \(error)\n", stderr)
        }
    }

    print("tiled \(tiledCount) of \(windows.count) windows on \(screen.localizedName)")
}

func probe() throws {
    try requireAccessibilityPermission()

    print("Focus the window to test. Probing in 3 seconds...")
    for remaining in stride(from: 3, through: 1, by: -1) {
        print("\(remaining)...")
        Thread.sleep(forTimeInterval: 1)
    }

    let original = try WindowSnapshot.focused()
    guard let screen = ScreenGeometry.screen(containing: original.frame) else {
        throw DemoError.noScreenForWindow
    }

    let leftHalf = ScreenGeometry.leftHalf(of: screen)

    print("target:")
    describe(original)
    print("moving to: \(leftHalf)")

    let moveDuration = try original.element.setFrame(leftHalf)
    Thread.sleep(forTimeInterval: 0.25)
    print("AX setters returned in \(moveDuration.milliseconds) ms")
    print("actual frame: \(try original.element.frame().integral)")

    Thread.sleep(forTimeInterval: 1)
    let restoreDuration = try original.element.setFrame(original.frame)
    Thread.sleep(forTimeInterval: 0.25)
    print("restored in \(restoreDuration.milliseconds) ms")
    print("restored frame: \(try original.element.frame().integral)")
}

extension CGRect {
    var center: CGPoint {
        CGPoint(x: midX, y: midY)
    }
}

extension Duration {
    var milliseconds: String {
        String(format: "%.2f", Double(self / .milliseconds(1)))
    }
}

do {
    let command = try Command(arguments: CommandLine.arguments.dropFirst())
    switch command {
    case .inspect:
        try inspect()
    case .probe:
        try probe()
    case .left:
        try snapFocusedWindowLeft()
    case .tile:
        try tileWindowsOnFocusedDisplay()
    case .drag:
        try DragController().run()
    case let .resize(width, height):
        try resizeFocusedWindow(width: width, height: height)
    }
} catch {
    fputs("mwm-demo: \(error)\n", stderr)
    exit(1)
}
