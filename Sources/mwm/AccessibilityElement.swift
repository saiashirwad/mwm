import ApplicationServices

enum WindowManagerError: Error, CustomStringConvertible {
    case accessibilityPermissionMissing
    case accessibilityCallFailed(operation: String, error: AXError)
    case unexpectedAttributeType(String)
    case eventTapUnavailable

    var description: String {
        switch self {
        case .accessibilityPermissionMissing:
            "Accessibility permission is missing. Enable mwm in System Settings > Privacy & Security > Accessibility, then run it again."
        case let .accessibilityCallFailed(operation, error):
            "\(operation) failed with AX error \(error.rawValue)."
        case let .unexpectedAttributeType(attribute):
            "A window returned an unexpected value for \(attribute)."
        case .eventTapUnavailable:
            "Could not monitor mouse input. Enable Input Monitoring and Accessibility for mwm, then run it again."
        }
    }
}

struct AccessibilityElement {
    let rawValue: AXUIElement

    func attribute<T>(_ name: String) throws -> T {
        var rawValue: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(
            self.rawValue,
            name as CFString,
            &rawValue
        )

        guard error == .success else {
            throw WindowManagerError.accessibilityCallFailed(
                operation: "Reading \(name)",
                error: error
            )
        }
        guard let value = rawValue as? T else {
            throw WindowManagerError.unexpectedAttributeType(name)
        }
        return value
    }

    func element(_ attribute: String) throws -> Self {
        Self(rawValue: try self.attribute(attribute))
    }

    func frame() throws -> CGRect {
        try CGRect(
            origin: point(kAXPositionAttribute),
            size: size(kAXSizeAttribute)
        )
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

    func setPosition(_ position: CGPoint) throws {
        var position = position
        guard let value = AXValueCreate(.cgPoint, &position) else {
            throw WindowManagerError.unexpectedAttributeType("window position")
        }
        try setAttribute(kAXPositionAttribute, to: value)
    }

    func setFrame(_ frame: CGRect) throws {
        var position = frame.origin
        var size = frame.size
        guard
            let positionValue = AXValueCreate(.cgPoint, &position),
            let sizeValue = AXValueCreate(.cgSize, &size)
        else {
            throw WindowManagerError.unexpectedAttributeType("window frame")
        }

        try setAttribute(kAXPositionAttribute, to: positionValue)
        try setAttribute(kAXSizeAttribute, to: sizeValue)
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
        while true {
            let role: String? = try? element.attribute(kAXRoleAttribute)
            if role == kAXWindowRole {
                return element
            }
            guard let parent = try? element.element(kAXParentAttribute) else {
                return nil
            }
            element = parent
        }
    }

    private func point(_ attribute: String) throws -> CGPoint {
        let value: AXValue = try self.attribute(attribute)
        var point = CGPoint.zero
        guard
            AXValueGetType(value) == .cgPoint,
            AXValueGetValue(value, .cgPoint, &point)
        else {
            throw WindowManagerError.unexpectedAttributeType(attribute)
        }
        return point
    }

    private func size(_ attribute: String) throws -> CGSize {
        let value: AXValue = try self.attribute(attribute)
        var size = CGSize.zero
        guard
            AXValueGetType(value) == .cgSize,
            AXValueGetValue(value, .cgSize, &size)
        else {
            throw WindowManagerError.unexpectedAttributeType(attribute)
        }
        return size
    }

    private func setAttribute(_ name: String, to value: CFTypeRef) throws {
        let error = AXUIElementSetAttributeValue(rawValue, name as CFString, value)
        guard error == .success else {
            throw WindowManagerError.accessibilityCallFailed(
                operation: "Setting \(name)",
                error: error
            )
        }
    }
}

func requireAccessibilityPermission() throws {
    let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
    guard AXIsProcessTrustedWithOptions(options) else {
        throw WindowManagerError.accessibilityPermissionMissing
    }
}
