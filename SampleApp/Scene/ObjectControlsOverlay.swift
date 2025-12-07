#if os(iOS) || os(macOS)

import SwiftUI

/// Overlay controls for USDZ object placement and manipulation
/// Displayed in bottom-right corner, opposite to joystick
struct ObjectControlsOverlay: View {
    // Binding to trigger USDZ file picker
    @Binding var isPickingUSDZ: Bool
    // Whether a splat model is loaded (controls button visibility)
    var isSplatLoaded: Bool
    // Whether a USDZ object is currently placed
    var hasPlacedObject: Bool
    // Whether app is in placement mode (waiting for tap to place)
    var isPlacementMode: Bool
    // Action to clear the placed object
    var onClearObject: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            // Show "Add Object" button only when splat is loaded
            if isSplatLoaded {
                // Add Object button - opens file picker
                Button(action: {
                    isPickingUSDZ = true
                }) {
                    Image(systemName: "cube.fill")
                        .font(.title2)
                        .foregroundColor(.white)
                        .frame(width: 50, height: 50)
                        .background(isPlacementMode ? Color.green.opacity(0.8) : Color.blue.opacity(0.8))
                        .clipShape(Circle())
                }
                .help("Add USDZ Object")

                // Show clear button when object is placed
                if hasPlacedObject {
                    Button(action: onClearObject) {
                        Image(systemName: "trash.fill")
                            .font(.title3)
                            .foregroundColor(.white)
                            .frame(width: 44, height: 44)
                            .background(Color.red.opacity(0.8))
                            .clipShape(Circle())
                    }
                    .help("Remove Object")
                }
            }

            // Show placement instruction when in placement mode
            if isPlacementMode {
                Text("Click to place")
                    .font(.caption)
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.6))
                    .cornerRadius(4)
            }
        }
        .padding(20)
    }
}

#endif // os(iOS) || os(macOS)
