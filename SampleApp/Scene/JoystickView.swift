#if os(iOS) || os(macOS)

import SwiftUI

/// Virtual joystick for camera movement control
/// Returns normalized X/Y values from -1 to 1
/// - X axis: Left/right strafe
/// - Y axis: Forward/backward movement
struct JoystickView: View {
    // Binding to output joystick position (normalized -1 to 1)
    @Binding var joystickPosition: CGPoint

    // Track thumb offset during drag
    @State private var thumbOffset: CGSize = .zero

    var body: some View {
        ZStack {
            // Background circle - defines the joystick boundary
            Circle()
                .fill(Color.gray.opacity(0.3))
                .frame(width: Constants.joystickBackgroundRadius * 2,
                       height: Constants.joystickBackgroundRadius * 2)

            // Thumb circle - the draggable control
            Circle()
                .fill(Color.white.opacity(0.8))
                .frame(width: Constants.joystickThumbRadius * 2,
                       height: Constants.joystickThumbRadius * 2)
                .offset(thumbOffset)
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            // Calculate distance from center
                            let distance = sqrt(pow(value.translation.width, 2) +
                                              pow(value.translation.height, 2))
                            // Maximum distance thumb can travel
                            let maxDistance = Constants.joystickBackgroundRadius - Constants.joystickThumbRadius

                            // Clamp thumb position to circle boundary
                            if distance <= maxDistance {
                                // Within bounds - use raw translation
                                thumbOffset = value.translation
                            } else {
                                // Outside bounds - normalize to edge of circle
                                let angle = atan2(value.translation.height, value.translation.width)
                                thumbOffset = CGSize(
                                    width: cos(angle) * maxDistance,
                                    height: sin(angle) * maxDistance
                                )
                            }

                            // Output normalized position (-1 to 1)
                            joystickPosition = CGPoint(
                                x: thumbOffset.width / maxDistance,
                                y: thumbOffset.height / maxDistance
                            )
                        }
                        .onEnded { _ in
                            // Snap thumb back to center with spring animation
                            withAnimation(.spring()) {
                                thumbOffset = .zero
                            }
                            // Reset joystick output
                            joystickPosition = .zero
                        }
                )
        }
    }
}

#endif // os(iOS) || os(macOS)
