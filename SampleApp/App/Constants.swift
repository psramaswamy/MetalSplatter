import Foundation
import SwiftUI

enum Constants {
    static let maxSimultaneousRenders = 3

    // Touch-based camera controls
    // Sensitivity for drag gesture - radians per point of drag
    static let dragSensitivity: Float = 0.005
    // Maximum pitch angle (prevents camera from flipping over) - approximately 80 degrees
    static let maxPitch: Float = 1.4
    // Minimum drag distance before locking to an axis (in points)
    // Prevents accidental axis lock on small movements
    static let axisLockThreshold: CGFloat = 10

    // Virtual joystick settings
    // Movement speed - units per frame at maximum joystick deflection
    static let joystickMoveSpeed: Float = 0.05
    // Background circle radius in points
    static let joystickBackgroundRadius: CGFloat = 60
    // Thumb (draggable) circle radius in points
    static let joystickThumbRadius: CGFloat = 25
#if !os(visionOS)
    static let fovy = Angle(degrees: 65)
#endif
    // Camera positioning mode:
    // - true: Interior mode - camera positioned at splat centroid (inside rooms)
    // - false: Exterior mode - camera positioned outside looking at model
    static let useInteriorCamera = true

    // Distance from origin for exterior camera mode (only used when useInteriorCamera = false)
    static let modelCenterZ: Float = -8

    // USDZ Object Placement Settings
    // Distance from camera when placing object (in meters) - about 1 foot
    static let usdzPlacementDistance: Float = 0.3
    // Default scale for placed USDZ objects
    static let usdzDefaultScale: Float = 1.0
    // Minimum scale limit for USDZ objects
    static let usdzMinScale: Float = 0.1
    // Maximum scale limit for USDZ objects
    static let usdzMaxScale: Float = 2.0

    // Object Movement Settings
    // Movement speed for object joystick (units per frame at max deflection)
    static let objectJoystickMoveSpeed: Float = 0.08
    // Movement speed for vertical slider (units per frame at max deflection)
    static let objectVerticalSliderSpeed: Float = 0.25
}

