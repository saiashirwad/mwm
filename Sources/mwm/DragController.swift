import ApplicationServices
import Foundation

private let leftOptionKeyCode = CGKeyCode(58)
private let minimumWindowSize = CGSize(width: 160, height: 100)

private enum DragMode {
    case move
    case resize(horizontal: HorizontalEdge, vertical: VerticalEdge)
}

private enum HorizontalEdge {
    case left
    case right
}

private enum VerticalEdge {
    case top
    case bottom
}

private struct DragSession {
    let mode: DragMode
    let window: AccessibilityElement
    let initialPointer: CGPoint
    let initialFrame: CGRect
}

private struct PendingUpdate {
    let session: DragSession
    let pointer: CGPoint
}

final class DragController: @unchecked Sendable {
    private let worker = DispatchQueue(label: "mwm.drag.ax-worker")
    private let updateLock = NSLock()

    private var eventTap: CFMachPort?
    private var session: DragSession?
    private var pendingUpdate: PendingUpdate?
    private var updateScheduled = false

    func run() throws -> Never {
        try requireAccessibilityPermission()

        if !CGPreflightListenEventAccess() {
            _ = CGRequestListenEventAccess()
        }

        let eventTypes: [CGEventType] = [
            .leftMouseDown,
            .leftMouseDragged,
            .leftMouseUp,
            .rightMouseDown,
            .rightMouseDragged,
            .rightMouseUp
        ]
        let eventMask = eventTypes.reduce(CGEventMask(0)) {
            $0 | (CGEventMask(1) << $1.rawValue)
        }

        guard let eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: eventMask,
            callback: dragEventTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            throw WindowManagerError.eventTapUnavailable
        }

        let source = CFMachPortCreateRunLoopSource(nil, eventTap, 0)
        self.eventTap = eventTap

        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: eventTap, enable: true)

        print("drag mode is running")
        print("Left Option+left-drag: move")
        print("Left Option+right-drag: resize")
        print("Press Control-C to quit")
        CFRunLoopRun()
        fatalError("CFRunLoopRun returned unexpectedly")
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let eventTap {
                CGEvent.tapEnable(tap: eventTap, enable: true)
            }
            return false
        case .leftMouseDown, .rightMouseDown:
            return beginDrag(type: type, event: event)
        case .leftMouseDragged, .rightMouseDragged:
            guard let session else {
                return false
            }
            enqueue(session: session, pointer: event.location)
            return true
        case .leftMouseUp, .rightMouseUp:
            guard let session else {
                return false
            }
            enqueue(session: session, pointer: event.location)
            self.session = nil
            return true
        default:
            return false
        }
    }

    private func beginDrag(type: CGEventType, event: CGEvent) -> Bool {
        guard
            event.flags.contains(.maskAlternate),
            CGEventSource.keyState(.combinedSessionState, key: leftOptionKeyCode)
        else {
            return false
        }

        let pointer = event.location
        guard
            let window = AccessibilityElement.window(at: pointer),
            let frame = try? window.frame()
        else {
            return false
        }

        let mode: DragMode
        if type == .leftMouseDown {
            guard window.isAttributeSettable(kAXPositionAttribute) else {
                return false
            }
            mode = .move
        } else {
            guard
                window.isAttributeSettable(kAXPositionAttribute),
                window.isAttributeSettable(kAXSizeAttribute)
            else {
                return false
            }
            mode = .resize(
                horizontal: pointer.x < frame.midX ? .left : .right,
                vertical: pointer.y < frame.midY ? .top : .bottom
            )
        }

        session = DragSession(
            mode: mode,
            window: window,
            initialPointer: pointer,
            initialFrame: frame
        )
        return true
    }

    private func enqueue(session: DragSession, pointer: CGPoint) {
        updateLock.lock()
        pendingUpdate = PendingUpdate(session: session, pointer: pointer)
        let shouldSchedule = !updateScheduled
        updateScheduled = true
        updateLock.unlock()

        guard shouldSchedule else {
            return
        }
        worker.async { [self] in
            applyPendingUpdates()
        }
    }

    private func applyPendingUpdates() {
        while true {
            updateLock.lock()
            guard let update = pendingUpdate else {
                updateScheduled = false
                updateLock.unlock()
                return
            }
            pendingUpdate = nil
            updateLock.unlock()

            do {
                switch update.session.mode {
                case .move:
                    let delta = update.pointer - update.session.initialPointer
                    try update.session.window.setPosition(
                        update.session.initialFrame.origin + delta
                    )
                case let .resize(horizontal, vertical):
                    let frame = resizedFrame(
                        from: update.session.initialFrame,
                        initialPointer: update.session.initialPointer,
                        toward: update.pointer,
                        horizontal: horizontal,
                        vertical: vertical
                    )
                    try update.session.window.setFrame(frame)
                }
            } catch {
                fputs("drag update failed: \(error)\n", stderr)
            }
        }
    }

    private func resizedFrame(
        from initialFrame: CGRect,
        initialPointer: CGPoint,
        toward pointer: CGPoint,
        horizontal: HorizontalEdge,
        vertical: VerticalEdge
    ) -> CGRect {
        let delta = pointer - initialPointer
        var left = initialFrame.minX
        var right = initialFrame.maxX
        var top = initialFrame.minY
        var bottom = initialFrame.maxY

        switch horizontal {
        case .left:
            left = min(initialFrame.minX + delta.x, right - minimumWindowSize.width)
        case .right:
            right = max(initialFrame.maxX + delta.x, left + minimumWindowSize.width)
        }

        switch vertical {
        case .top:
            top = min(initialFrame.minY + delta.y, bottom - minimumWindowSize.height)
        case .bottom:
            bottom = max(initialFrame.maxY + delta.y, top + minimumWindowSize.height)
        }

        return CGRect(
            x: left,
            y: top,
            width: right - left,
            height: bottom - top
        ).integral
    }
}

private func dragEventTapCallback(
    proxy _: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else {
        return Unmanaged.passUnretained(event)
    }

    let controller = Unmanaged<DragController>
        .fromOpaque(userInfo)
        .takeUnretainedValue()
    return controller.handle(type: type, event: event)
        ? nil
        : Unmanaged.passUnretained(event)
}

private func + (point: CGPoint, delta: CGPoint) -> CGPoint {
    CGPoint(x: point.x + delta.x, y: point.y + delta.y)
}

private func - (lhs: CGPoint, rhs: CGPoint) -> CGPoint {
    CGPoint(x: lhs.x - rhs.x, y: lhs.y - rhs.y)
}
