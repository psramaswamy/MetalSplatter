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
#if !os(visionOS)
    static let fovy = Angle(degrees: 65)
#endif
    // Camera positioning mode:
    // - true: Interior mode - camera positioned at splat centroid (inside rooms)
    // - false: Exterior mode - camera positioned outside looking at model
    static let useInteriorCamera = true

    // Distance from origin for exterior camera mode (only used when useInteriorCamera = false)
    static let modelCenterZ: Float = -8
}

