# MetalSplatter: Comprehensive Technical Documentation

This document explains how MetalSplatter loads and displays `.ply` Gaussian splats, and addresses whether 3D files (like a chair) can be added to scenes.

---

## Table of Contents
1. [Project Overview](#1-project-overview)
2. [PLY File Loading Pipeline](#2-ply-file-loading-pipeline)
3. [Gaussian Splat Data Structure](#3-gaussian-splat-data-structure)
4. [Rendering Pipeline](#4-rendering-pipeline)
5. [SampleApp Architecture](#5-sampleapp-architecture)
6. [Camera Controls & User Interaction](#6-camera-controls--user-interaction)
7. [Can You Add 3D Files (Like a Chair)?](#7-can-you-add-3d-files-like-a-chair)
8. [Key Files Reference](#8-key-files-reference)

---

## 1. Project Overview

MetalSplatter is a Swift/Metal implementation for rendering **3D Gaussian Splatting** - a neural rendering technique that represents 3D scenes as collections of colored, oriented, semi-transparent 3D Gaussians (ellipsoids).

### Project Structure
```
MetalSplatter/
├── MetalSplatter/          # Core rendering library
│   └── Sources/
│       └── SplatRenderer.swift    # Main GPU renderer
├── SplatIO/                # File I/O for splat formats
│   └── Sources/
│       ├── SplatPLYSceneReader.swift
│       ├── DotSplatSceneReader.swift
│       └── SplatScenePoint.swift
├── PLYIO/                  # Generic PLY file parsing
├── SampleBoxRenderer/      # Simple demo geometry
└── SampleApp/              # iOS/macOS/visionOS demo app
```

---

## 2. PLY File Loading Pipeline

### High-Level Flow
```
PLY File (disk)
    ↓
PLYReader (PLYIO library)
    ↓
SplatPLYSceneReader (streaming parser)
    ↓
SplatScenePoint (intermediate representation)
    ↓
Splat GPU structure (Metal buffer)
    ↓
GPU Rendering
```

### Step-by-Step Loading Process

#### Step 1: Entry Point - `SplatRenderer.read(from:)`
**File:** `MetalSplatter/Sources/SplatRenderer.swift:232-236`

```swift
public func read(from url: URL) async throws {
    var newPoints = SplatMemoryBuffer()
    try await newPoints.read(from: try AutodetectSceneReader(url))
    try add(newPoints.points)
}
```

#### Step 2: File Format Detection
**File:** `SplatIO/Sources/AutodetectSceneReader.swift`

```swift
public init(_ url: URL) throws {
    switch SplatFileFormat(for: url) {
    case .ply: reader = try SplatPLYSceneReader(url)
    case .dotSplat: reader = try DotSplatSceneReader(url)
    case .none: throw Error.cannotDetermineFormat
    }
}
```
- `.ply` files → `SplatPLYSceneReader`
- `.splat` files → `DotSplatSceneReader`

#### Step 3: PLY Header Parsing
**File:** `SplatIO/Sources/SplatPLYSceneReader.swift:130-224`

The reader parses the PLY header to find property indices for:
- Position: `x`, `y`, `z` (float32)
- Color: `f_dc_0`, `f_dc_1`, `f_dc_2` (spherical harmonics) OR `red`, `green`, `blue`
- Scale: `scale_0`, `scale_1`, `scale_2` (float32, stored as exponents)
- Opacity: `opacity` (float32, stored as logit)
- Rotation: `rot_0`, `rot_1`, `rot_2`, `rot_3` (quaternion components)

#### Step 4: Streaming Point Extraction
**File:** `SplatIO/Sources/SplatPLYSceneReader.swift:91-109`

Each vertex element is parsed and converted to `SplatScenePoint`:
```swift
func didRead(element: PLYElement, typeIndex: Int, ...) {
    try elementMapping.apply(from: element, to: &reusablePoint)
    delegate?.didRead(points: [reusablePoint])  // Streaming callback
}
```

#### Step 5: Conversion to GPU Format
**File:** `MetalSplatter/Sources/SplatRenderer.swift:665-683`

`SplatScenePoint` → `Splat` (GPU-optimized structure):
- Color: Convert to linear RGB, apply sRGB gamma correction, pack as Float16
- Covariance: Build 3x3 matrix from rotation quaternion × scale, pack as Float16
- Opacity: Apply sigmoid to logit value

---

## 3. Gaussian Splat Data Structure

### Intermediate Format: `SplatScenePoint`
**File:** `SplatIO/Sources/SplatScenePoint.swift`

```swift
public struct SplatScenePoint {
    public var position: SIMD3<Float>     // 3D location
    public var color: Color               // RGB (multiple formats supported)
    public var opacity: Opacity           // Transparency
    public var scale: Scale               // Gaussian size (3 axes)
    public var rotation: simd_quatf       // Orientation quaternion
}
```

### GPU Format: `Splat`
**File:** `MetalSplatter/Sources/SplatRenderer.swift:96-101`

```swift
struct Splat {
    var position: MTLPackedFloat3    // 12 bytes
    var color: PackedRGBHalf4        // 8 bytes (RGBA as Float16)
    var covA: PackedHalf3            // 6 bytes (covariance matrix upper)
    var covB: PackedHalf3            // 6 bytes (covariance matrix lower)
}                                    // Total: 32 bytes per splat
```

### Color Representations Supported
| Format | PLY Properties | Description |
|--------|---------------|-------------|
| Spherical Harmonics | `f_dc_0`, `f_dc_1`, `f_dc_2` + `f_rest_*` | View-dependent color (default) |
| Linear Float | `red`, `green`, `blue` (float32) | Direct RGB values |
| Linear UInt8 | `red`, `green`, `blue` (uint8) | 8-bit RGB |

---

## 4. Rendering Pipeline

### Pipeline Options
MetalSplatter supports two rendering paths:

| Pipeline | Use Case | Features |
|----------|----------|----------|
| **Single-Stage** | Simple rendering, simulators | Fast, less accurate depth |
| **Multi-Stage** | Vision Pro, depth output | Weighted depth blending |

### Rendering Flow (Per Frame)

```
1. Camera State Update
   ↓
2. Splat Sorting (background thread)
   - Sort by depth: back-to-front
   - Non-blocking, uses double-buffering
   ↓
3. Uniform Buffer Update
   - Projection matrix
   - View matrix
   - Screen size
   - Splat count
   ↓
4. Vertex Shader (per splat)
   - Transform position to view space
   - Calculate 2D covariance in screen space
   - Decompose to ellipse axes
   - Generate 4 vertices (quad)
   ↓
5. Fragment Shader (per pixel)
   - Evaluate Gaussian: α = exp(-0.5 * r²) * opacity
   - Alpha blend with previous splats
   ↓
6. Frame Output
```

### Key Shader Functions
**File:** `MetalSplatter/Resources/SplatProcessing.metal`

| Function | Purpose |
|----------|---------|
| `calcCovariance2D()` | Transform 3D covariance to 2D screen space |
| `decomposeCovariance()` | Extract eigenvalues/eigenvectors for ellipse |
| `splatVertex()` | Generate quad vertices from splat data |
| `splatFragmentAlpha()` | Evaluate Gaussian falloff at pixel |

### Gaussian Alpha Formula
```c
half splatFragmentAlpha(half2 relativePosition, half splatAlpha) {
    half r2 = dot(relativePosition, relativePosition);
    return (r2 > 9.0) ? 0 : exp(-0.5 * r2) * splatAlpha;
}
```
- Cutoff at radius 3.0 (r² > 9)
- Gaussian falloff inside radius

---

## 5. SampleApp Architecture

### Entry Points by Platform
| Platform | Entry | Rendering |
|----------|-------|-----------|
| iOS | `SampleApp.swift` → `NavigationStack` | `MetalKitSceneRenderer` + MTKView |
| macOS | `SampleApp.swift` → `WindowGroup` | `MetalKitSceneRenderer` + MTKView |
| visionOS | `SampleApp.swift` → `ImmersiveSpace` | `VisionSceneRenderer` + CompositorLayer |

### Model Loading Flow
```
ContentView
  → File picker (.ply, .splat)
  → ModelIdentifier.gaussianSplat(url)
  → MetalKitSceneView
    → MetalKitSceneRenderer.load()
      → SplatRenderer(device:...)
        → await splat.read(from: url)
        → GPU buffers created
```

### Supported Model Types
**File:** `SampleApp/Model/ModelIdentifier.swift`

```swift
enum ModelIdentifier {
    case gaussianSplat(URL)  // .ply or .splat files
    case sampleBox           // Built-in demo cube
}
```

---

## 6. Camera Controls & User Interaction

### Rotation (Drag Gesture)
**File:** `SampleApp/Scene/MetalKitSceneView.swift:49-91`

- **Horizontal drag** → Yaw (left/right look)
- **Vertical drag** → Pitch (up/down look)
- **Axis-locked**: Locks to single axis per gesture
- **Sensitivity**: 0.005 radians per point

### Movement (Joystick)
**File:** `SampleApp/Scene/JoystickView.swift`

- **Y-axis**: Forward/backward movement
- **X-axis**: Left/right strafe
- **Speed**: 0.05 units per frame

### Camera Modes
| Mode | Description |
|------|-------------|
| **Interior** (default) | Camera at scene centroid + offset (for room-scale captures) |
| **Exterior** | Camera 8 units away looking inward |

---

## 7. Can You Add 3D Files (Like a Chair)?

### Current Status: **NO Built-in Support**

The current implementation **only supports**:
- `.ply` files containing Gaussian splat data
- `.splat` binary format files
- Built-in `SampleBox` demo geometry

**NOT supported**:
- OBJ files
- USDZ files
- GLTF/GLB files
- FBX files
- Any traditional polygon mesh formats

### Why?

Gaussian Splatting is fundamentally different from traditional 3D rendering:

| Traditional 3D | Gaussian Splatting |
|----------------|-------------------|
| Triangle meshes | Point-based ellipsoids |
| Explicit surfaces | Volumetric blending |
| Rasterization | Alpha compositing |
| UV textures | Per-point color/SH |

The shaders are specifically designed for Gaussian evaluation, not triangle rasterization.

### Options to Add 3D Objects

#### Option A: Convert to Gaussian Splats (Recommended)
1. Train a Gaussian Splat model of your chair using:
   - [3D Gaussian Splatting](https://github.com/graphdeco-inria/gaussian-splatting)
   - [Nerfstudio](https://docs.nerf.studio/)
   - [COLMAP](https://colmap.github.io/) + training pipeline
2. Export as `.ply` file with Gaussian splat properties
3. Load normally in MetalSplatter

**Pros**: Uses existing rendering pipeline, seamless integration
**Cons**: Requires photos/videos of the chair, training time

#### Option B: Create a New Mesh Renderer
Implement a new renderer conforming to `ModelRenderer` protocol:

```swift
// New file: ChairRenderer.swift
class ChairRenderer: ModelRenderer {
    var centroid: SIMD3<Float>? { ... }

    func render(viewports: [...],
                colorTexture: MTLTexture,
                ...) throws {
        // Traditional Metal mesh rendering
        // Separate vertex/fragment shaders
        // Triangle rasterization
    }
}
```

**Required work**:
1. Create new Metal shaders for mesh rendering
2. Implement OBJ/USDZ file loading
3. Manage separate render passes
4. Handle depth compositing with Gaussian splats

**File to extend:** `SampleApp/Model/ModelIdentifier.swift`
```swift
enum ModelIdentifier {
    case gaussianSplat(URL)
    case sampleBox
    case meshModel(URL)  // New case for 3D files
}
```

#### Option C: Use RealityKit Overlay (visionOS only)
For visionOS, overlay RealityKit entities on top of the Gaussian splat scene:
- Keep Gaussian splats in CompositorLayer
- Add RealityKit `ModelEntity` for the chair
- Handle depth properly between systems

### Recommendation

**For best results**: Convert your 3D chair model to Gaussian splats using training tools. This maintains visual consistency and uses the optimized rendering pipeline.

**For traditional mesh support**: Significant development work is needed to add a parallel mesh rendering system with proper depth compositing.

---

## 8. Key Files Reference

### Core Library
| File | Purpose |
|------|---------|
| `MetalSplatter/Sources/SplatRenderer.swift` | Main GPU renderer (748 lines) |
| `MetalSplatter/Resources/SplatProcessing.metal` | Shared shader functions |
| `MetalSplatter/Resources/SingleStageRenderPath.metal` | Simple render pipeline |
| `MetalSplatter/Resources/MultiStageRenderPath.metal` | Advanced render pipeline |

### File I/O
| File | Purpose |
|------|---------|
| `SplatIO/Sources/SplatPLYSceneReader.swift` | PLY file parsing |
| `SplatIO/Sources/SplatScenePoint.swift` | Intermediate data structure |
| `SplatIO/Sources/AutodetectSceneReader.swift` | Format detection |
| `PLYIO/Sources/PLYReader.swift` | Generic PLY parsing |

### SampleApp
| File | Purpose |
|------|---------|
| `SampleApp/App/SampleApp.swift` | App entry point |
| `SampleApp/Scene/MetalKitSceneView.swift` | iOS/macOS view + gestures |
| `SampleApp/Scene/MetalKitSceneRenderer.swift` | MTKView rendering |
| `SampleApp/Scene/VisionSceneRenderer.swift` | visionOS rendering |
| `SampleApp/Scene/JoystickView.swift` | Movement control |
| `SampleApp/Model/ModelRenderer.swift` | Rendering protocol |

---

## Summary

MetalSplatter is a specialized renderer for 3D Gaussian Splatting:

1. **Loading**: PLY files are parsed, extracting position, color (spherical harmonics), scale, opacity, and rotation for each Gaussian
2. **Processing**: Data is converted to GPU-optimized format with covariance matrices computed from scale/rotation
3. **Rendering**: Gaussians are sorted back-to-front, projected to 2D ellipses, and alpha-blended
4. **3D Models**: Traditional mesh files cannot be directly loaded; they must be converted to Gaussian splats or a new mesh renderer must be implemented
