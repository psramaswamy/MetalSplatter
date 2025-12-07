#if os(iOS) || os(macOS)

import SwiftUI

/// Vertical slider for object Y-axis movement control
/// Returns normalized value from -1 to 1
/// - Drag up: Positive value (move object up)
/// - Drag down: Negative value (move object down)
struct VerticalSlider: View {
    // Binding to output slider value (normalized -1 to 1)
    @Binding var sliderValue: Float

    // Track thumb offset during drag
    @State private var thumbOffset: CGFloat = 0

    // Slider dimensions
    private let trackHeight: CGFloat = 120
    private let trackWidth: CGFloat = 40
    private let thumbSize: CGFloat = 30

    var body: some View {
        ZStack {
            // Background track - vertical rectangle
            RoundedRectangle(cornerRadius: trackWidth / 2)
                .fill(Color.gray.opacity(0.3))
                .frame(width: trackWidth, height: trackHeight)

            // Thumb circle - the draggable control
            Circle()
                .fill(Color.white.opacity(0.8))
                .frame(width: thumbSize, height: thumbSize)
                .offset(y: thumbOffset)
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            // Maximum distance thumb can travel from center
                            let maxOffset = (trackHeight - thumbSize) / 2

                            // Clamp thumb position to track boundary
                            thumbOffset = max(-maxOffset, min(maxOffset, value.translation.height))

                            // Output normalized value (-1 to 1, inverted so up is positive)
                            sliderValue = Float(-thumbOffset / maxOffset)
                        }
                        .onEnded { _ in
                            // Snap thumb back to center with spring animation
                            withAnimation(.spring()) {
                                thumbOffset = 0
                            }
                            // Reset slider output
                            sliderValue = 0
                        }
                )

            // Up/Down indicators
            VStack {
                Image(systemName: "arrow.up")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.5))
                Spacer()
                Image(systemName: "arrow.down")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.5))
            }
            .frame(height: trackHeight - 20)
        }
        .frame(width: trackWidth, height: trackHeight)
    }
}

#endif // os(iOS) || os(macOS)
