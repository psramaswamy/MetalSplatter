#if os(iOS) || os(macOS)

import SwiftUI

/// Scale control with step increment/decrement buttons
/// - Minus button: Decrease scale by step
/// - Plus button: Increase scale by step
struct HorizontalSlider: View {
    // Binding to output scale value
    @Binding var scaleValue: Float

    // Step size for each button press
    private let stepSize: Float = 0.05

    // Scale range from Constants
    private var minScale: Float { Constants.usdzMinScale }
    private var maxScale: Float { Constants.usdzMaxScale }

    var body: some View {
        HStack(spacing: 12) {
            // Decrease button
            Button(action: decreaseScale) {
                Image(systemName: "minus.circle.fill")
                    .font(.title2)
                    .foregroundColor(.white.opacity(0.8))
            }
            .buttonStyle(.plain)

            // Current scale value display
            Text(String(format: "%.2fx", scaleValue))
                .font(.caption)
                .foregroundColor(.white)
                .frame(width: 50)

            // Increase button
            Button(action: increaseScale) {
                Image(systemName: "plus.circle.fill")
                    .font(.title2)
                    .foregroundColor(.white.opacity(0.8))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(Color.gray.opacity(0.3))
        )
    }

    // Decrease scale by step, clamped to minimum
    private func decreaseScale() {
        scaleValue = max(minScale, scaleValue - stepSize)
    }

    // Increase scale by step, clamped to maximum
    private func increaseScale() {
        scaleValue = min(maxScale, scaleValue + stepSize)
    }
}

#endif // os(iOS) || os(macOS)
