#if os(iOS) || os(macOS)

import SwiftUI
import MetalKit
import simd
import UniformTypeIdentifiers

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
/// - Drag on main area: Rotate camera (yaw/pitch)
/// - Joystick in bottom-left: Move camera forward/backward and strafe left/right
/// - Object controls in bottom-right: Add/remove USDZ objects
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

    // Joystick state for camera movement
    @State private var joystickPosition: CGPoint = .zero
    // Camera position offset in world space (accumulated from joystick input)
    @State private var cameraOffset: SIMD3<Float> = .zero

    // USDZ object state
    // Controls file picker visibility
    @State private var isPickingUSDZ = false
    // URL of loaded USDZ file
    @State private var usdzURL: URL? = nil
    // Whether an object has been placed in the scene
    @State private var hasPlacedObject = false
    // World-space position of the placed object
    @State private var objectPosition: SIMD3<Float> = .zero
    // Y-axis rotation of the placed object (radians)
    @State private var objectRotation: Float = 0
    // Uniform scale of the placed object
    @State private var objectScale: Float = Constants.usdzDefaultScale
    // Starting rotation for gesture delta calculation
    @State private var startObjectRotation: Float = 0
    // Starting scale for gesture delta calculation
    @State private var startObjectScale: Float = Constants.usdzDefaultScale
    // Whether app is waiting for user to tap to place object
    @State private var isPlacementMode = false

    // Object movement joystick state
    @State private var objectJoystickPosition: CGPoint = .zero
    // Vertical slider state for Y-axis movement
    @State private var verticalSliderValue: Float = 0

    var body: some View {
        ZStack {
            // Main Metal view with gesture handling
            MetalKitSceneViewRepresentable(
                modelIdentifier: modelIdentifier,
                yaw: currentYaw,
                pitch: currentPitch,
                cameraOffset: cameraOffset,
                usdzURL: usdzURL,
                hasPlacedObject: hasPlacedObject,
                objectPosition: objectPosition,
                objectRotation: objectRotation,
                objectScale: objectScale,
                isPlacementMode: isPlacementMode,
                onTapToPlace: { position in
                    // Handle tap-to-place callback from coordinator
                    objectPosition = position
                    hasPlacedObject = true
                    isPlacementMode = false
                }
            )
            // Camera rotation drag gesture (always active)
            .gesture(buildCameraGesture())
            // Object manipulation gestures (scale + rotate)
            .gesture(buildObjectManipulationGesture())

            // Joystick overlay in bottom-left corner for camera movement
            VStack {
                Spacer()
                HStack {
                    JoystickView(joystickPosition: $joystickPosition)
                        .padding(30)
                    Spacer()
                }
            }

            // Object movement controls (bottom-right, only when object is placed)
            if hasPlacedObject {
                VStack {
                    Spacer()
                    // Horizontal slider for scale at bottom center
                    HorizontalSlider(scaleValue: $objectScale)
                        .padding(.bottom, 30)
                }

                VStack {
                    Spacer()
                    HStack(alignment: .bottom) {
                        Spacer()
                        // Vertical slider for Y-axis movement
                        VerticalSlider(sliderValue: $verticalSliderValue)
                            .padding(.bottom, 120)
                        // Joystick for X/Z movement
                        JoystickView(joystickPosition: $objectJoystickPosition)
                            .padding(.bottom, 120)
                            .padding(.trailing, 30)
                    }
                }
            }

            // Object controls overlay in bottom-right corner
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    ObjectControlsOverlay(
                        isPickingUSDZ: $isPickingUSDZ,
                        isSplatLoaded: modelIdentifier != nil,
                        hasPlacedObject: hasPlacedObject,
                        isPlacementMode: isPlacementMode,
                        onClearObject: clearObject
                    )
                }
            }
        }
        .onChange(of: joystickPosition) { newValue in
            updateCameraFromJoystick(newValue)
        }
        .onChange(of: objectJoystickPosition) { newValue in
            updateObjectFromJoystick(newValue)
        }
        .onChange(of: verticalSliderValue) { newValue in
            updateObjectVerticalPosition(newValue)
        }
        // File importer for USDZ files
        .fileImporter(
            isPresented: $isPickingUSDZ,
            allowedContentTypes: [UTType.usdz],
            onCompletion: handleUSDZSelection
        )
    }

    // MARK: - Camera Gesture

    /// Builds the drag gesture for camera rotation
    private func buildCameraGesture() -> some Gesture {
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
                case .vertical:
                    // Vertical drag controls pitch (up/down look)
                    let deltaPitch = Float(value.translation.height) * Constants.dragSensitivity
                    currentPitch = startPitch + deltaPitch
                case nil:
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
    }

    // MARK: - Object Manipulation Gesture

    /// Builds simultaneous scale and rotate gestures for object manipulation
    private func buildObjectManipulationGesture() -> some Gesture {
        SimultaneousGesture(
            // Magnification gesture for scaling
            MagnificationGesture()
                .onChanged { scale in
                    guard hasPlacedObject else { return }
                    // Calculate new scale from gesture
                    let newScale = startObjectScale * Float(scale)
                    // Clamp to allowed range
                    objectScale = max(Constants.usdzMinScale,
                                     min(Constants.usdzMaxScale, newScale))
                }
                .onEnded { _ in
                    // Save scale for next gesture
                    startObjectScale = objectScale
                },
            // Rotation gesture for Y-axis rotation
            RotationGesture()
                .onChanged { angle in
                    guard hasPlacedObject else { return }
                    // Add gesture rotation to starting rotation
                    objectRotation = startObjectRotation + Float(angle.radians)
                }
                .onEnded { _ in
                    // Save rotation for next gesture
                    startObjectRotation = objectRotation
                }
        )
    }

    // MARK: - Helper Methods

    /// Updates camera position based on joystick input
    private func updateCameraFromJoystick(_ newValue: CGPoint) {
        // Calculate forward and right vectors based on current yaw angle
        let forward = SIMD3<Float>(sin(currentYaw), 0, cos(currentYaw))
        let right = SIMD3<Float>(cos(currentYaw), 0, -sin(currentYaw))

        // Apply joystick input to camera position
        let moveSpeed = Constants.joystickMoveSpeed
        cameraOffset += forward * Float(-newValue.y) * moveSpeed
        cameraOffset += right * Float(newValue.x) * moveSpeed
    }

    /// Updates object position based on object joystick input
    private func updateObjectFromJoystick(_ newValue: CGPoint) {
        guard hasPlacedObject else { return }

        // Apply joystick input to object position on X/Z plane (world space)
        let moveSpeed = Constants.objectJoystickMoveSpeed
        objectPosition.x += Float(newValue.x) * moveSpeed
        objectPosition.z += Float(newValue.y) * moveSpeed
    }

    /// Updates object Y position based on vertical slider input
    private func updateObjectVerticalPosition(_ newValue: Float) {
        guard hasPlacedObject else { return }

        // Apply slider input to object Y position
        let moveSpeed = Constants.objectVerticalSliderSpeed
        objectPosition.y += newValue * moveSpeed
    }

    /// Handles USDZ file selection from file importer
    private func handleUSDZSelection(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            // Start security-scoped access to the file
            _ = url.startAccessingSecurityScopedResource()
            usdzURL = url
            // Place object at world origin (0, 0, 0)
            // User can move it with the object joystick/slider
            objectPosition = .zero
            hasPlacedObject = true
            isPlacementMode = false
        case .failure(let error):
            print("Error selecting USDZ: \(error)")
        }
    }

    /// Clears the currently placed object
    private func clearObject() {
        // Stop security-scoped access if we have a URL
        usdzURL?.stopAccessingSecurityScopedResource()
        usdzURL = nil
        hasPlacedObject = false
        isPlacementMode = false
        // Reset transform to defaults
        objectPosition = .zero
        objectRotation = 0
        objectScale = Constants.usdzDefaultScale
        startObjectRotation = 0
        startObjectScale = Constants.usdzDefaultScale
    }
}

/// Internal UIViewRepresentable/NSViewRepresentable that wraps MTKView
/// Receives rotation and position values from parent view's gesture handling
private struct MetalKitSceneViewRepresentable: ViewRepresentable {
    var modelIdentifier: ModelIdentifier?
    // Camera rotation angles received from gesture handling
    var yaw: Float
    var pitch: Float
    // Camera position offset received from joystick
    var cameraOffset: SIMD3<Float>

    // USDZ object properties
    // URL of the USDZ file to load
    var usdzURL: URL?
    // Whether an object has been placed
    var hasPlacedObject: Bool
    // World-space position of the object
    var objectPosition: SIMD3<Float>
    // Y-axis rotation of the object
    var objectRotation: Float
    // Uniform scale of the object
    var objectScale: Float
    // Whether in placement mode (waiting for click)
    var isPlacementMode: Bool
    // Callback when user taps to place object
    var onTapToPlace: (SIMD3<Float>) -> Void

    class Coordinator: NSObject {
        var renderer: MetalKitSceneRenderer?
        // Callback for tap-to-place
        var onTapToPlace: ((SIMD3<Float>) -> Void)?
        // Whether placement mode is active
        var isPlacementMode: Bool = false
        // Reference to the view for size calculations
        weak var view: MTKView?

        #if os(macOS)
        /// Handles click gesture for object placement
        @objc func handleClick(_ gesture: NSClickGestureRecognizer) {
            guard isPlacementMode,
                  let view = view,
                  let renderer = renderer else { return }

            // Get click location in view coordinates
            let location = gesture.location(in: view)
            let viewSize = view.bounds.size

            // Convert to world position
            let worldPosition = renderer.worldPositionForTap(at: location, in: viewSize)

            // Call the placement callback
            onTapToPlace?(worldPosition)
        }
        #endif
    }

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator()
        coordinator.onTapToPlace = onTapToPlace
        coordinator.isPlacementMode = isPlacementMode
        return coordinator
    }

#if os(macOS)
    func makeNSView(context: NSViewRepresentableContext<MetalKitSceneViewRepresentable>) -> MTKView {
        let metalKitView = makeView(context.coordinator)

        // Add click gesture recognizer for object placement
        let clickRecognizer = NSClickGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleClick(_:))
        )
        metalKitView.addGestureRecognizer(clickRecognizer)

        // Store view reference in coordinator for size calculations
        context.coordinator.view = metalKitView

        return metalKitView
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
        updateView(view, context.coordinator)
    }
#elseif os(iOS)
    func updateUIView(_ view: MTKView, context: UIViewRepresentableContext<MetalKitSceneViewRepresentable>) {
        updateView(view, context.coordinator)
    }
#endif

    private func updateView(_ view: MTKView, _ coordinator: Coordinator) {
        guard let renderer = coordinator.renderer else { return }

        // Update camera rotation from gesture input
        renderer.setRotation(yaw: yaw, pitch: pitch)
        // Update camera position from joystick input
        renderer.setCameraOffset(cameraOffset)

        // Update coordinator state for click handling
        coordinator.onTapToPlace = onTapToPlace
        coordinator.isPlacementMode = isPlacementMode
        coordinator.view = view

        // Handle USDZ loading and state
        if let url = usdzURL {
            // Load USDZ if not already loaded
            if renderer.usdzRenderer?.hasObject != true {
                do {
                    try renderer.loadUSDZ(from: url)
                } catch {
                    print("Error loading USDZ: \(error)")
                }
            }

            // Update object transform if placed
            if hasPlacedObject {
                renderer.setUSDZPosition(objectPosition)
                renderer.setUSDZRotation(objectRotation)
                renderer.setUSDZScale(objectScale)
            }
        } else {
            // Clear USDZ if URL was removed
            if renderer.usdzRenderer?.hasObject == true {
                renderer.clearUSDZ()
            }
        }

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
