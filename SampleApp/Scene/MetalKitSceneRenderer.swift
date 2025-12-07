#if os(iOS) || os(macOS)

import Metal
import MetalKit
import MetalSplatter
import os
import SampleBoxRenderer
import simd
import SwiftUI

class MetalKitSceneRenderer: NSObject, MTKViewDelegate {
    private static let log =
        Logger(subsystem: Bundle.main.bundleIdentifier!,
               category: "MetalKitSceneRenderer")

    let metalKitView: MTKView
    let device: MTLDevice
    let commandQueue: MTLCommandQueue

    var model: ModelIdentifier?
    var modelRenderer: (any ModelRenderer)?

    // USDZ renderer for placing 3D objects in the scene
    var usdzRenderer: USDZRenderer?

    let inFlightSemaphore = DispatchSemaphore(value: Constants.maxSimultaneousRenders)

    // Camera rotation angles controlled by touch gestures
    // Yaw rotates around Y-axis (left/right look)
    var yaw: Float = 0
    // Pitch rotates around X-axis (up/down look)
    var pitch: Float = 0

    // Camera position offset from centroid (controlled by joystick)
    var cameraOffset: SIMD3<Float> = .zero

    var drawableSize: CGSize = .zero

    init?(_ metalKitView: MTKView) {
        self.device = metalKitView.device!
        guard let queue = self.device.makeCommandQueue() else { return nil }
        self.commandQueue = queue
        self.metalKitView = metalKitView
        metalKitView.colorPixelFormat = MTLPixelFormat.bgra8Unorm_srgb
        metalKitView.depthStencilPixelFormat = MTLPixelFormat.depth32Float
        metalKitView.sampleCount = 1
        metalKitView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)

        super.init()

        // Initialize USDZ renderer for 3D object placement
        self.usdzRenderer = USDZRenderer(device: device)
    }

    func load(_ model: ModelIdentifier?) async throws {
        guard model != self.model else { return }
        self.model = model

        modelRenderer = nil
        switch model {
        case .gaussianSplat(let url):
            let splat = try await SplatRenderer(device: device,
                                                colorFormat: metalKitView.colorPixelFormat,
                                                depthFormat: metalKitView.depthStencilPixelFormat,
                                                sampleCount: metalKitView.sampleCount,
                                                maxViewCount: 1,
                                                maxSimultaneousRenders: Constants.maxSimultaneousRenders)
            try await splat.read(from: url)
            modelRenderer = splat
        case .sampleBox:
            modelRenderer = try! await SampleBoxRenderer(device: device,
                                                         colorFormat: metalKitView.colorPixelFormat,
                                                         depthFormat: metalKitView.depthStencilPixelFormat,
                                                         sampleCount: metalKitView.sampleCount,
                                                         maxViewCount: 1,
                                                         maxSimultaneousRenders: Constants.maxSimultaneousRenders)
        case .none:
            break
        }
    }

    private var viewport: ModelRendererViewportDescriptor {
        // Create perspective projection matrix
        let projectionMatrix = matrix_perspective_right_hand(fovyRadians: Float(Constants.fovy.radians),
                                                             aspectRatio: Float(drawableSize.width / drawableSize.height),
                                                             nearZ: 0.1,
                                                             farZ: 100.0)

        // Create rotation matrices from yaw (Y-axis) and pitch (X-axis)
        // Yaw controls horizontal look (left/right) - rotates around world Y-axis
        let yawMatrix = matrix4x4_rotation(radians: yaw, axis: SIMD3<Float>(0, 1, 0))
        // Pitch controls vertical look (up/down) - rotates around camera's local X-axis
        let pitchMatrix = matrix4x4_rotation(radians: pitch, axis: SIMD3<Float>(1, 0, 0))
        // Combine rotations: yaw first (world Y), then pitch (local X)
        // Matrix multiplication is right-to-left, so pitchMatrix * yawMatrix means:
        // 1. First apply yaw (establish horizontal direction, floor stays level)
        // 2. Then apply pitch (tilt up/down relative to that direction)
        // This keeps the floor stable when looking up/down
        let rotationMatrix = pitchMatrix * yawMatrix

        // Determine camera translation based on whether we have centroid data (interior mode)
        let translationMatrix: simd_float4x4
        if Constants.useInteriorCamera, let centroid = modelRenderer?.centroid {
            // Interior mode: Position camera at centroid plus joystick offset
            let cameraPos = centroid + cameraOffset
            translationMatrix = matrix4x4_translation(-cameraPos.x, -cameraPos.y, -cameraPos.z)
        } else {
            // Exterior mode: Position camera outside looking at the model
            translationMatrix = matrix4x4_translation(0.0, 0.0, Constants.modelCenterZ)
        }

        // Turn common 3D GS PLY files rightside-up. This isn't generally meaningful, it just
        // happens to be a useful default for the most common datasets at the moment.
        let commonUpCalibration = matrix4x4_rotation(radians: .pi, axis: SIMD3<Float>(0, 0, 1))

        // Define viewport for Metal rendering
        let viewport = MTLViewport(originX: 0, originY: 0, width: drawableSize.width, height: drawableSize.height, znear: 0, zfar: 1)

        // Combine all transformations into view matrix
        return ModelRendererViewportDescriptor(viewport: viewport,
                                               projectionMatrix: projectionMatrix,
                                               viewMatrix: translationMatrix * rotationMatrix * commonUpCalibration,
                                               screenSize: SIMD2(x: Int(drawableSize.width), y: Int(drawableSize.height)))
    }

    /// Updates camera rotation based on touch drag gesture
    /// - Parameters:
    ///   - newYaw: Horizontal rotation angle in radians (left/right look)
    ///   - newPitch: Vertical rotation angle in radians (up/down look), clamped to maxPitch
    func setRotation(yaw newYaw: Float, pitch newPitch: Float) {
        yaw = newYaw
        // Clamp pitch to prevent camera from flipping over
        pitch = max(-Constants.maxPitch, min(Constants.maxPitch, newPitch))
    }

    /// Updates camera position offset from joystick input
    /// - Parameter offset: Position offset in world space (added to centroid)
    func setCameraOffset(_ offset: SIMD3<Float>) {
        cameraOffset = offset
    }

    func draw(in view: MTKView) {
        guard let modelRenderer else { return }
        guard let drawable = view.currentDrawable else { return }

        _ = inFlightSemaphore.wait(timeout: DispatchTime.distantFuture)

        guard let commandBuffer = commandQueue.makeCommandBuffer() else {
            inFlightSemaphore.signal()
            return
        }

        let semaphore = inFlightSemaphore
        commandBuffer.addCompletedHandler { (_ commandBuffer)-> Swift.Void in
            semaphore.signal()
        }

        // PASS 1: Render splat scene (clears buffers and renders gaussian splats)
        do {
            try modelRenderer.render(viewports: [viewport],
                                     colorTexture: view.multisampleColorTexture ?? drawable.texture,
                                     colorStoreAction: view.multisampleColorTexture == nil ? .store : .multisampleResolve,
                                     depthTexture: view.depthStencilTexture,
                                     rasterizationRateMap: nil,
                                     renderTargetArrayLength: 0,
                                     to: commandBuffer)
        } catch {
            Self.log.error("Unable to render splat scene: \(error.localizedDescription)")
        }

        // PASS 2: Render USDZ object on top (if present)
        // Uses load action to preserve splat rendering, composites on top
        if let usdzRenderer = usdzRenderer, usdzRenderer.hasObject {
            // Calculate camera position (same as splat renderer uses)
            let cameraPosition: SIMD3<Float>
            if Constants.useInteriorCamera, let centroid = modelRenderer.centroid {
                cameraPosition = centroid + cameraOffset
            } else {
                cameraPosition = SIMD3<Float>(0, 0, -Constants.modelCenterZ)
            }

            usdzRenderer.render(
                viewport: viewport,
                colorTexture: view.multisampleColorTexture ?? drawable.texture,
                depthTexture: view.depthStencilTexture,
                cameraPosition: cameraPosition,
                cameraYaw: yaw,
                cameraPitch: pitch,
                to: commandBuffer
            )
        }

        commandBuffer.present(drawable)

        commandBuffer.commit()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        drawableSize = size
    }

    // MARK: - USDZ Object Management

    /// Loads a USDZ file for placement in the scene
    /// - Parameter url: File URL to the USDZ file
    func loadUSDZ(from url: URL) throws {
        try usdzRenderer?.load(from: url)
    }

    /// Clears the currently placed USDZ object
    func clearUSDZ() {
        usdzRenderer?.clear()
    }

    /// Sets the world position of the USDZ object
    /// - Parameter position: World-space position
    func setUSDZPosition(_ position: SIMD3<Float>) {
        usdzRenderer?.position = position
    }

    /// Sets the Y-axis rotation of the USDZ object
    /// - Parameter rotation: Rotation angle in radians
    func setUSDZRotation(_ rotation: Float) {
        usdzRenderer?.rotation = rotation
    }

    /// Sets the uniform scale of the USDZ object
    /// - Parameter scale: Scale factor (clamped to min/max limits)
    func setUSDZScale(_ scale: Float) {
        let clampedScale = max(Constants.usdzMinScale, min(Constants.usdzMaxScale, scale))
        usdzRenderer?.scale = clampedScale
    }

    /// Converts a screen tap location to a world-space position for object placement
    /// Places the object at a fixed distance along the camera ray
    /// - Parameters:
    ///   - point: Screen-space tap location
    ///   - size: View size for coordinate normalization
    /// - Returns: World-space position for object placement
    func worldPositionForTap(at point: CGPoint, in size: CGSize) -> SIMD3<Float> {
        // Calculate normalized device coordinates (-1 to 1)
        let ndcX = Float((2.0 * point.x / size.width) - 1.0)
        let ndcY = Float(1.0 - (2.0 * point.y / size.height))

        // Get camera position from inverse view matrix
        let viewMatrixInverse = viewport.viewMatrix.inverse
        let cameraPos = SIMD3<Float>(
            viewMatrixInverse.columns.3.x,
            viewMatrixInverse.columns.3.y,
            viewMatrixInverse.columns.3.z
        )

        // Calculate inverse view-projection matrix for unprojection
        let viewProjInverse = (viewport.projectionMatrix * viewport.viewMatrix).inverse

        // Unproject point from clip space to world space
        let clipSpace = SIMD4<Float>(ndcX, ndcY, 0.5, 1.0)
        let worldSpace = viewProjInverse * clipSpace
        let worldPoint = SIMD3<Float>(
            worldSpace.x / worldSpace.w,
            worldSpace.y / worldSpace.w,
            worldSpace.z / worldSpace.w
        )

        // Calculate ray direction from camera to unprojected point
        let rayDirection = simd_normalize(worldPoint - cameraPos)

        // Place object at fixed distance along the ray
        return cameraPos + rayDirection * Constants.usdzPlacementDistance
    }
}

#endif // os(iOS) || os(macOS)
