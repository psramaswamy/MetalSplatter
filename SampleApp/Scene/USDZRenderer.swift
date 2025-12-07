#if os(iOS) || os(macOS)

import Metal
import MetalKit
import SceneKit
import simd

/// Renders USDZ models using SceneKit's SCNRenderer to Metal textures
/// Designed to composite with existing splat rendering using shared depth buffer
class USDZRenderer {
    // SceneKit renderer that outputs to Metal
    private let scnRenderer: SCNRenderer
    // The loaded SceneKit scene containing the USDZ model
    private var scene: SCNScene?
    // Root node for the placed object (allows transform manipulation)
    private var objectNode: SCNNode?
    // Camera node for setting point of view
    private var cameraNode: SCNNode

    // Metal device reference
    let device: MTLDevice

    // Object transform properties - position in world space
    var position: SIMD3<Float> = .zero
    // Y-axis rotation in radians
    var rotation: Float = 0
    // Uniform scale factor
    var scale: Float = Constants.usdzDefaultScale

    /// Computed model matrix combining position, rotation, and scale
    var modelMatrix: simd_float4x4 {
        // Create individual transformation matrices
        let translationMatrix = matrix4x4_translation(position.x, position.y, position.z)
        let rotationMatrix = matrix4x4_rotation(radians: rotation, axis: SIMD3<Float>(0, 1, 0))
        let scaleMatrix = matrix4x4_scale(scale)
        // Combine: first scale, then rotate, then translate
        // No calibration needed - SceneKit handles its own coordinate system
        return translationMatrix * rotationMatrix * scaleMatrix
    }

    init(device: MTLDevice) {
        self.device = device
        // Initialize SCNRenderer with Metal device
        self.scnRenderer = SCNRenderer(device: device, options: nil)
        // Enable default lighting for better object visibility
        self.scnRenderer.autoenablesDefaultLighting = true

        // Create camera node for point of view
        self.cameraNode = SCNNode()
        self.cameraNode.camera = SCNCamera()
        // Configure camera with native properties - don't set projectionTransform manually
        // This lets SceneKit handle OpenGL/Metal coordinate conversion automatically
        self.cameraNode.camera?.fieldOfView = CGFloat(Constants.fovy.degrees)
        self.cameraNode.camera?.zNear = 0.1
        self.cameraNode.camera?.zFar = 100
        self.cameraNode.camera?.usesOrthographicProjection = false
    }

    /// Loads a USDZ file from the given URL
    /// - Parameter url: File URL to the USDZ file
    func load(from url: URL) throws {
        // Load the USDZ scene using SceneKit
        let loadedScene = try SCNScene(url: url, options: [
            .checkConsistency: true
        ])

        // Make background transparent so the splat scene shows through
        // Without this, SceneKit's default background overwrites the splat rendering
        #if os(macOS)
        loadedScene.background.contents = NSColor.clear
        #else
        loadedScene.background.contents = UIColor.clear
        #endif

        // Create a wrapper node for transform manipulation
        // This allows us to transform the entire model as a unit
        let wrapperNode = SCNNode()

        // Move all root children to the wrapper node
        for child in loadedScene.rootNode.childNodes {
            child.removeFromParentNode()
            wrapperNode.addChildNode(child)
        }

        // Add wrapper back to scene root
        loadedScene.rootNode.addChildNode(wrapperNode)

        // Add camera node to scene hierarchy (required for SCNRenderer to work properly)
        loadedScene.rootNode.addChildNode(cameraNode)

        // Store references
        self.scene = loadedScene
        self.objectNode = wrapperNode
        self.scnRenderer.scene = loadedScene
    }

    /// Clears the currently loaded object and resets transform
    func clear() {
        scene = nil
        objectNode = nil
        scnRenderer.scene = nil
        // Reset transform to defaults
        position = .zero
        rotation = 0
        scale = Constants.usdzDefaultScale
    }

    /// Whether an object is currently loaded
    var hasObject: Bool {
        return scene != nil
    }

    /// Renders the USDZ object to the given Metal textures
    /// Should be called AFTER splat rendering to composite on top
    /// - Parameters:
    ///   - viewport: Viewport descriptor with projection and view matrices
    ///   - colorTexture: Color texture to render to
    ///   - depthTexture: Depth texture for depth testing (optional)
    ///   - cameraPosition: World-space camera position
    ///   - cameraYaw: Camera yaw angle in radians (horizontal rotation)
    ///   - cameraPitch: Camera pitch angle in radians (vertical rotation)
    ///   - commandBuffer: Metal command buffer to encode rendering into
    func render(viewport: ModelRendererViewportDescriptor,
                colorTexture: MTLTexture,
                depthTexture: MTLTexture?,
                cameraPosition: SIMD3<Float>,
                cameraYaw: Float,
                cameraPitch: Float,
                to commandBuffer: MTLCommandBuffer) {
        guard let scene = scene, let objectNode = objectNode else { return }

        // Apply the model matrix (position, rotation, scale with calibration)
        objectNode.simdTransform = modelMatrix

        // Create render pass descriptor for SCNRenderer
        let renderPassDescriptor = MTLRenderPassDescriptor()

        // Configure color attachment - use .load to preserve the splat rendering underneath
        // SceneKit will composite on top with alpha blending
        renderPassDescriptor.colorAttachments[0].texture = colorTexture
        renderPassDescriptor.colorAttachments[0].loadAction = .load
        renderPassDescriptor.colorAttachments[0].storeAction = .store

        // Configure depth attachment if available
        // IMPORTANT: Clear depth buffer instead of loading - the splat's depth values
        // would otherwise cull our SceneKit objects (depth test fails)
        if let depthTexture = depthTexture {
            renderPassDescriptor.depthAttachment.texture = depthTexture
            renderPassDescriptor.depthAttachment.loadAction = .clear
            renderPassDescriptor.depthAttachment.clearDepth = 1.0  // Far plane
            renderPassDescriptor.depthAttachment.storeAction = .store
        }

        // Configure camera position and orientation from passed parameters
        // SceneKit uses Y-up, looking down -Z by default
        // We apply yaw (Y-axis rotation) then pitch (X-axis rotation)
        cameraNode.simdPosition = cameraPosition

        // Build rotation from yaw and pitch
        // Note: SceneKit rotation order matters - apply yaw first, then pitch
        let yawRotation = simd_quatf(angle: -cameraYaw, axis: SIMD3<Float>(0, 1, 0))
        let pitchRotation = simd_quatf(angle: -cameraPitch, axis: SIMD3<Float>(1, 0, 0))
        cameraNode.simdOrientation = yawRotation * pitchRotation

        // Set point of view for rendering
        scnRenderer.pointOfView = cameraNode

        // Calculate viewport rectangle
        let viewportRect = CGRect(
            x: viewport.viewport.originX,
            y: viewport.viewport.originY,
            width: viewport.viewport.width,
            height: viewport.viewport.height
        )

        // Render the scene using SceneKit renderer
        scnRenderer.render(
            atTime: CACurrentMediaTime(),
            viewport: viewportRect,
            commandBuffer: commandBuffer,
            passDescriptor: renderPassDescriptor
        )
    }
}

#endif // os(iOS) || os(macOS)
