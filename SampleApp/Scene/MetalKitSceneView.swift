#if os(iOS) || os(macOS)

import SwiftUI
import MetalKit

#if os(macOS)
private typealias ViewRepresentable = NSViewRepresentable
#elseif os(iOS)
private typealias ViewRepresentable = UIViewRepresentable
#endif

/// Represents the locked axis for drag gesture
/// Once locked, only movement on that axis is processed until gesture ends
private enum DragAxis {
    case horizontal  // Yaw only (left/right look)
    case vertical    // Pitch only (up/down look)
}

/// A SwiftUI view that wraps MTKView and provides touch-based camera controls
/// Drag left/right to look horizontally (yaw), drag up/down to look vertically (pitch)
/// Movement is locked to ONE axis per gesture to prevent disorienting diagonal movement
struct MetalKitSceneView: View {
    var modelIdentifier: ModelIdentifier?

    // Track cumulative rotation from drag gestures
    @State private var currentYaw: Float = 0
    @State private var currentPitch: Float = 0
    // Track rotation at start of drag gesture for calculating delta
    @State private var startYaw: Float = 0
    @State private var startPitch: Float = 0
    // Track which axis is locked for current gesture (nil = not yet determined)
    @State private var lockedAxis: DragAxis? = nil

    var body: some View {
        // Wrap the Metal view with gesture overlay for camera controls
        MetalKitSceneViewRepresentable(
            modelIdentifier: modelIdentifier,
            yaw: currentYaw,
            pitch: currentPitch
        )
        .gesture(
            // DragGesture converts touch movement to camera rotation
            // Locks to single axis (horizontal OR vertical) per gesture
            DragGesture()
                .onChanged { value in
                    // Determine axis lock on first significant movement
                    if lockedAxis == nil {
                        let horizontalDistance = abs(value.translation.width)
                        let verticalDistance = abs(value.translation.height)

                        // Only lock after exceeding threshold (prevents accidental lock)
                        if horizontalDistance > Constants.axisLockThreshold ||
                           verticalDistance > Constants.axisLockThreshold {
                            // Lock to axis with greater movement
                            lockedAxis = horizontalDistance > verticalDistance ? .horizontal : .vertical
                        }
                    }

                    // Apply rotation only on the locked axis
                    switch lockedAxis {
                    case .horizontal:
                        // Horizontal drag controls yaw (left/right look)
                        let deltaYaw = Float(value.translation.width) * Constants.dragSensitivity
                        currentYaw = startYaw + deltaYaw
                        // Pitch stays unchanged
                    case .vertical:
                        // Vertical drag controls pitch (up/down look)
                        let deltaPitch = Float(value.translation.height) * Constants.dragSensitivity
                        currentPitch = startPitch + deltaPitch
                        // Yaw stays unchanged
                    case nil:
                        // No movement until axis is determined
                        break
                    }
                }
                .onEnded { _ in
                    // Save final rotation values for next gesture
                    startYaw = currentYaw
                    startPitch = currentPitch
                    // Reset axis lock for next gesture
                    lockedAxis = nil
                }
        )
    }
}

/// Internal UIViewRepresentable/NSViewRepresentable that wraps MTKView
/// Receives rotation values from parent view's gesture handling
private struct MetalKitSceneViewRepresentable: ViewRepresentable {
    var modelIdentifier: ModelIdentifier?
    // Camera rotation angles received from gesture handling
    var yaw: Float
    var pitch: Float

    class Coordinator {
        var renderer: MetalKitSceneRenderer?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

#if os(macOS)
    func makeNSView(context: NSViewRepresentableContext<MetalKitSceneViewRepresentable>) -> MTKView {
        makeView(context.coordinator)
    }
#elseif os(iOS)
    func makeUIView(context: UIViewRepresentableContext<MetalKitSceneViewRepresentable>) -> MTKView {
        makeView(context.coordinator)
    }
#endif

    private func makeView(_ coordinator: Coordinator) -> MTKView {
        let metalKitView = MTKView()

        // Initialize Metal device for GPU rendering
        if let metalDevice = MTLCreateSystemDefaultDevice() {
            metalKitView.device = metalDevice
        }

        // Create renderer and attach to view
        let renderer = MetalKitSceneRenderer(metalKitView)
        coordinator.renderer = renderer
        metalKitView.delegate = renderer

        // Load the model asynchronously
        Task {
            do {
                try await renderer?.load(modelIdentifier)
            } catch {
                print("Error loading model: \(error.localizedDescription)")
            }
        }

        return metalKitView
    }

#if os(macOS)
    func updateNSView(_ view: MTKView, context: NSViewRepresentableContext<MetalKitSceneViewRepresentable>) {
        updateView(context.coordinator)
    }
#elseif os(iOS)
    func updateUIView(_ view: MTKView, context: UIViewRepresentableContext<MetalKitSceneViewRepresentable>) {
        updateView(context.coordinator)
    }
#endif

    private func updateView(_ coordinator: Coordinator) {
        guard let renderer = coordinator.renderer else { return }

        // Update camera rotation from gesture input
        renderer.setRotation(yaw: yaw, pitch: pitch)

        // Reload model if identifier changed
        Task {
            do {
                try await renderer.load(modelIdentifier)
            } catch {
                print("Error loading model: \(error.localizedDescription)")
            }
        }
    }
}

#endif // os(iOS) || os(macOS)
