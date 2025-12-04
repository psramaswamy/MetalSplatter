import Metal
import SampleBoxRenderer
import simd

extension SampleBoxRenderer: ModelRenderer {
    // SampleBoxRenderer doesn't have splat data, so centroid is nil
    public var centroid: SIMD3<Float>? { nil }

    public func render(viewports: [ModelRendererViewportDescriptor],
                       colorTexture: MTLTexture,
                       colorStoreAction: MTLStoreAction,
                       depthTexture: MTLTexture?,
                       rasterizationRateMap: MTLRasterizationRateMap?,
                       renderTargetArrayLength: Int,
                       to commandBuffer: MTLCommandBuffer) throws {
        let remappedViewports = viewports.map { viewport -> ViewportDescriptor in
            ViewportDescriptor(viewport: viewport.viewport,
                               projectionMatrix: viewport.projectionMatrix,
                               viewMatrix: viewport.viewMatrix,
                               screenSize: viewport.screenSize)
        }
        try render(viewports: remappedViewports,
                   colorTexture: colorTexture,
                   colorStoreAction: colorStoreAction,
                   depthTexture: depthTexture,
                   rasterizationRateMap: rasterizationRateMap,
                   renderTargetArrayLength: renderTargetArrayLength,
                   to: commandBuffer)
    }
}
