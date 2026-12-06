import AppKit
import ImageIO
import MetalKit
import simd

@MainActor
final class AlpineRenderer: NSObject, MTKViewDelegate {
    private struct CameraUniforms {
        let worldToClip: simd_float4x4
        let clipToWorld: simd_float4x4
        let eye: SIMD4<Float>
        let lightToClip: simd_float4x4
    }

    private struct Buffers {
        let vertices: MTLBuffer
        let indices: MTLBuffer
        let count: Int

        init?(mesh: AlpineMesh, device: MTLDevice) {
            guard let vertices = mesh.vertices.withUnsafeBytes({ bytes in
                bytes.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: bytes.count) }
            }), let indices = mesh.indices.withUnsafeBytes({ bytes in
                bytes.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: bytes.count) }
            }) else { return nil }
            self.vertices = vertices
            self.indices = indices
            count = mesh.indices.count
        }
    }

    static let colorFormat: MTLPixelFormat = .bgra8Unorm_srgb
    static let depthFormat: MTLPixelFormat = .depth32Float

    let device: MTLDevice
    let route = AlpineRoute()
    private let crags: [AlpineCrag]
    private let commands: MTLCommandQueue
    private let shadowPipeline: MTLRenderPipelineState
    private let shadowMap: MTLTexture
    private let massifs: [(center: SIMD3<Float>, radius: Float, buffers: Buffers)]
    private let terrain: MTLRenderPipelineState
    private let sky: MTLRenderPipelineState
    private let depth: MTLDepthStencilState
    private let materials: [MTLTexture]
    private let materialSampler: MTLSamplerState
    private let cliffSampler: MTLSamplerState
    private let loader = DispatchQueue(label: "IntervalRoom.scenic-terrain", qos: .userInitiated)
    private var sections: [Int: Buffers] = [:]
    var onFirstPresentation: (() -> Void)?
    private var presentationScheduled = false
    private var pending: Set<Int> = []
    private weak var surface: MTKView?
    var lookingBack = false
    private var auditFrames = 0
    private var auditTime = 0.0
    private var auditWorst = 0.0
    private var desired: ClosedRange<Int>?
    private var travel = AlpineTravel()
    private var target: Double?
    private var lastFrame = ProcessInfo.processInfo.systemUptime

    init(device: MTLDevice) throws {
        self.device = device
        crags = AlpineCrag.layout(on: route)
        guard let queue = device.makeCommandQueue(),
              let shader = Bundle.module.url(forResource: "AlpineShaders", withExtension: "txt") else {
            throw CocoaError(.featureUnsupported)
        }
        commands = queue
        let library = try device.makeLibrary(source: String(contentsOf: shader, encoding: .utf8), options: nil)
        func pipeline(_ label: String, vertex: String, fragment: String) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = label
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            descriptor.colorAttachments[0].pixelFormat = Self.colorFormat
            descriptor.depthAttachmentPixelFormat = Self.depthFormat
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        terrain = try pipeline("Alpine landscape", vertex: "scenicGroundVertex", fragment: "scenicGround")
        sky = try pipeline("Alpine sky", vertex: "scenicSkyVertex", fragment: "scenicSky")
        let shadowShader = MTLRenderPipelineDescriptor()
        shadowShader.vertexFunction = library.makeFunction(name: "scenicShadowVertex")
        shadowShader.fragmentFunction = library.makeFunction(name: "scenicShadowFragment")
        shadowShader.depthAttachmentPixelFormat = Self.depthFormat
        shadowPipeline = try device.makeRenderPipelineState(descriptor: shadowShader)
        let shadowImage = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.depthFormat, width: 1536, height: 1536, mipmapped: false)
        shadowImage.storageMode = .private
        shadowImage.usage = [.renderTarget, .shaderRead]
        guard let shadow = device.makeTexture(descriptor: shadowImage) else { throw CocoaError(.featureUnsupported) }
        shadowMap = shadow
        let colorMaps = ["AlpineGrass", "AlpineLimestone", "AlpineAsphalt", "AlpineGravel", "AlpineCliffColor"]
        materials = try colorMaps.map { try Self.material(named: $0, format: .rgba8Unorm_srgb, device: device) }
            + [Self.material(named: "AlpineCliffNormal", format: .rgba8Unorm, device: device),
               Self.material(named: "AlpineMassifs", format: .rgba8Unorm_srgb, device: device, ext: "png"),
               Self.material(named: "AlpineBotany", format: .rgba8Unorm_srgb, device: device, ext: "png"),
               Self.material(named: "AlpineSky", format: .rgba8Unorm_srgb, device: device),
               Self.material(named: "AlpineShrubs", format: .rgba8Unorm_srgb, device: device, ext: "png")]
        massifs = try AlpineMassif.range(route: route, atlas: materials[6]).map { peak in
            guard let buffers = Buffers(mesh: peak.mesh, device: device) else { throw CocoaError(.featureUnsupported) }
            return (peak.center, peak.radius, buffers)
        }
        guard let transfer = queue.makeCommandBuffer(), let mipmaps = transfer.makeBlitCommandEncoder() else {
            throw CocoaError(.featureUnsupported)
        }
        for material in materials { mipmaps.generateMipmaps(for: material) }
        mipmaps.endEncoding()
        transfer.commit()
        let sampler = MTLSamplerDescriptor()
        sampler.sAddressMode = .mirrorRepeat
        sampler.tAddressMode = .mirrorRepeat
        sampler.minFilter = .linear
        sampler.magFilter = .linear
        sampler.mipFilter = .linear
        sampler.maxAnisotropy = 8
        guard let samplerState = device.makeSamplerState(descriptor: sampler) else {
            throw CocoaError(.featureUnsupported)
        }
        materialSampler = samplerState
        sampler.sAddressMode = .repeat
        sampler.tAddressMode = .repeat
        guard let rockSampler = device.makeSamplerState(descriptor: sampler) else {
            throw CocoaError(.featureUnsupported)
        }
        cliffSampler = rockSampler
        let depthDescription = MTLDepthStencilDescriptor()
        depthDescription.depthCompareFunction = .less
        depthDescription.isDepthWriteEnabled = true
        guard let state = device.makeDepthStencilState(descriptor: depthDescription) else {
            throw CocoaError(.featureUnsupported)
        }
        depth = state
        super.init()
    }

    private static func material(named name: String, format: MTLPixelFormat, device: MTLDevice, ext: String = "jpg") throws -> MTLTexture {
        guard let url = Bundle.module.url(forResource: name, withExtension: ext),
              let imageSource = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height,
                                      bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                      space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data else { throw CocoaError(.fileReadCorruptFile) }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: image.width,
                                                                   height: image.height, mipmapped: true)
        descriptor.storageMode = device.hasUnifiedMemory ? .shared : .managed
        descriptor.usage = [.shaderRead]
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw CocoaError(.featureUnsupported) }
        texture.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0,
                        withBytes: pixels, bytesPerRow: context.bytesPerRow)
        return texture
    }

    func prepare() {
        let began = ProcessInfo.processInfo.systemUptime
        loadSections(at: 0, synchronously: false, preloadNearby: true)
        RideAudit.shared.write("scenery_prepared", ["ms": (ProcessInfo.processInfo.systemUptime - began) * 1000,
                                                    "sections": sections.count])
    }

    func updateTarget(_ target: Double?, in view: MTKView) {
        if target == nil {
            travel.advance(for: 0, toward: nil)
            view.isPaused = true
        } else if target ?? 0 > 0, view.isPaused {
            lastFrame = ProcessInfo.processInfo.systemUptime
            view.isPaused = false
        }
        self.target = target
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        if view.isPaused { view.draw() }
    }

    func draw(in view: MTKView) {
        surface = view
        let now = ProcessInfo.processInfo.systemUptime
        let interval = now - lastFrame
        if RideAudit.shared.enabled && !view.isPaused {
            auditFrames += 1
            auditTime += interval
            auditWorst = max(auditWorst, interval)
            if auditTime >= 5 {
                RideAudit.shared.write("scenery_frames", ["frames": auditFrames, "window_s": auditTime,
                    "max_interval_ms": auditWorst * 1000, "distance_m": travel.distance, "speed_mps": travel.speed,
                    "sections": sections.count, "pending_sections": pending.count, "rear_view": lookingBack])
                auditFrames = 0; auditTime = 0; auditWorst = 0
            }
        } else { auditFrames = 0; auditTime = 0; auditWorst = 0 }
        travel.advance(for: min(0.2, interval), toward: target)
        lastFrame = now
        loadSections(at: travel.distance, synchronously: false)
        if let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
           let command = commands.makeCommandBuffer() {
            draw(at: travel.distance, size: view.drawableSize, pass: pass, command: command)
            if !presentationScheduled, onFirstPresentation != nil {
                presentationScheduled = true
                drawable.addPresentedHandler { [weak self] _ in
                    DispatchQueue.main.async {
                        self?.onFirstPresentation?()
                        self?.onFirstPresentation = nil
                    }
                }
            }
            command.present(drawable)
            command.commit()
        }
        if travel.speed == 0 && (target == nil || target == 0) {
            view.isPaused = true
        }
    }

    private func loadSections(at distance: Double, synchronously: Bool, preloadNearby: Bool = false) {
        let anchor = Int(floor(route.point(at: AlpineRoute.lapPosition(distance)).z / route.sectionSize))
        let span = lookingBack ? (anchor - 16)...(anchor + 2) : (anchor - 2)...(anchor + 16)
        if span == desired, !synchronously { return }
        desired = span
        let needed = Set(span.map(Self.sectionID))
        sections = sections.filter { needed.contains($0.key) }
        let order = span.sorted { abs($0 - anchor) < abs($1 - anchor) }
        for worldIndex in order {
            let index = Self.sectionID(worldIndex)
            guard sections[index] == nil else { continue }
            let section = AlpineSection(route: route, index: index)
            if synchronously || (preloadNearby && abs(worldIndex - anchor) <= 1) {
                sections[index] = Buffers(mesh: section.mesh(crags: crags), device: device)
            } else if pending.insert(index).inserted {
                let device = self.device
                let crags = self.crags
                loader.async { [weak self] in
                    let buffers = Buffers(mesh: section.mesh(crags: crags), device: device)
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.pending.remove(index)
                        if self.desired?.contains(where: { Self.sectionID($0) == index }) == true {
                            self.sections[index] = buffers
                            if self.surface?.isPaused == true { self.surface?.draw() }
                        }
                    }
                }
            }
        }
    }

    nonisolated private static func sectionID(_ index: Int) -> Int {
        (index % AlpineRoute.sectionCount + AlpineRoute.sectionCount) % AlpineRoute.sectionCount
    }

    private func encode(_ buffers: Buffers, offset: SIMD3<Float>, on encoder: MTLRenderCommandEncoder) {
        var shift = SIMD4(offset, 0)
        encoder.setVertexBytes(&shift, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
        encoder.setVertexBuffer(buffers.vertices, offset: 0, index: 0)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: buffers.count, indexType: .uint32,
                                      indexBuffer: buffers.indices, indexBufferOffset: 0)
    }

    private func draw(at distance: Double, size: CGSize, pass: MTLRenderPassDescriptor, command: MTLCommandBuffer) {
        guard size.height > 0, let span = desired else { return }
        let local = AlpineRoute.lapPosition(distance)
        var camera = camera(at: local, aspect: Float(size.width / size.height))
        let anchor = Int(floor(camera.eye.z / route.sectionSize))
        let uniformSize = MemoryLayout<CameraUniforms>.stride
        func drawSections(_ indices: ClosedRange<Int>, on encoder: MTLRenderCommandEncoder) {
            for index in indices {
                guard let buffers = sections[Self.sectionID(index)] else { continue }
                let lap = floor(Float(index) / Float(AlpineRoute.sectionCount))
                encode(buffers, offset: route.lapOffset * lap, on: encoder)
            }
        }
        let depthPass = MTLRenderPassDescriptor()
        depthPass.depthAttachment.texture = shadowMap
        depthPass.depthAttachment.loadAction = .clear
        depthPass.depthAttachment.storeAction = .store
        if let shadow = command.makeRenderCommandEncoder(descriptor: depthPass) {
            shadow.setRenderPipelineState(shadowPipeline)
            shadow.setDepthStencilState(depth)
            shadow.setVertexBytes(&camera, length: uniformSize, index: 1)
            shadow.setFragmentTexture(materials[7], index: 0)
            shadow.setFragmentTexture(materials[9], index: 1)
            shadow.setDepthBias(0.0001, slopeScale: 1.1, clamp: 0.001)
            drawSections((anchor-1)...(anchor+1), on: shadow)
            shadow.endEncoding()
        }
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setVertexBytes(&camera, length: uniformSize, index: 1)
        encoder.setFragmentBytes(&camera, length: uniformSize, index: 1)
        encoder.setFragmentSamplerState(materialSampler, index: 0)
        encoder.setRenderPipelineState(sky)
        encoder.setFragmentTexture(materials[8], index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.setDepthStencilState(depth)
        encoder.setRenderPipelineState(terrain)
        encoder.setFragmentSamplerState(cliffSampler, index: 1)
        for (index, material) in materials.prefix(8).enumerated() { encoder.setFragmentTexture(material, index: index) }
        encoder.setFragmentTexture(shadowMap, index: 9)
        encoder.setFragmentTexture(materials[9], index: 10)
        drawSections(span, on: encoder)
        for lap in -1...1 {
            let offset = route.lapOffset * Float(lap)
            for peak in massifs {
                let dz = (peak.center.z + offset.z - camera.eye.z) * (lookingBack ? -1 : 1)
                if dz > -peak.radius && dz < 10500 + peak.radius {
                    encode(peak.buffers, offset: offset, on: encoder)
                }
            }
        }
        encoder.endEncoding()
    }

    private func camera(at distance: Double, aspect: Float) -> CameraUniforms {
        let start = route.point(at: distance).position
        let ahead = route.point(at: distance + (lookingBack ? -29 : 29)).position
        let lane = route.direction(at: distance)
        let laneOffset = SIMD3<Float>(-lane.z, 0, lane.x) * 1.15
        let eye = start + laneOffset + SIMD3(0, 1.84, 0)
        let backward = simd_normalize(eye - (ahead + laneOffset + SIMD3(0, 2.32, 0)))
        let right = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), backward))
        let up = simd_cross(backward, right)
        let view = simd_float4x4(columns: (
            SIMD4(right.x, up.x, backward.x, 0),
            SIMD4(right.y, up.y, backward.y, 0),
            SIMD4(right.z, up.z, backward.z, 0),
            SIMD4(-simd_dot(right, eye), -simd_dot(up, eye), -simd_dot(backward, eye), 1)
        ))
        let xScale = 1 / tan(Float.pi * 47 / 180)
        let near: Float = 0.22
        let far: Float = 13000
        let projection = simd_float4x4(columns: (
            SIMD4(xScale, 0, 0, 0), SIMD4(0, xScale * aspect, 0, 0),
            SIMD4(0, 0, far / (near - far), -1), SIMD4(0, 0, near * far / (near - far), 0)
        ))
        let worldToClip = projection * view
        let sun = simd_normalize(SIMD3<Float>(0.68, 0.70, -0.22))
        let horizontal = simd_normalize(simd_cross(SIMD3<Float>(0,1,0), sun))
        let vertical = simd_cross(sun, horizontal)
        let center = start + lane * (lookingBack ? -35 : 35)
        let radius: Float = 87
        let texel = radius * 2 / Float(shadowMap.width)
        let x = horizontal / radius, y = vertical / radius, z = -sun / 420
        let shiftX = -round(simd_dot(horizontal, center) / texel) * texel / radius
        let shiftY = -round(simd_dot(vertical, center) / texel) * texel / radius
        let light = simd_float4x4(rows: [SIMD4(x,shiftX),SIMD4(y,shiftY),SIMD4(z,0.5-simd_dot(z,center)),SIMD4(0,0,0,1)])
        return CameraUniforms(worldToClip: worldToClip, clipToWorld: worldToClip.inverse, eye: SIMD4(eye, Float(distance / AlpineRoute.length * 2 * .pi)), lightToClip: light)
    }

    #if DEBUG
    func snapshot(at distance: Double, width: Int, height: Int) throws -> CGImage {
        loadSections(at: distance, synchronously: true)
        let color = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.colorFormat, width: width, height: height, mipmapped: false)
        color.usage = [.renderTarget]
        color.storageMode = .shared
        let depth = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.depthFormat, width: width, height: height, mipmapped: false)
        depth.usage = [.renderTarget]
        depth.storageMode = .private
        guard let output = device.makeTexture(descriptor: color),
              let depthTexture = device.makeTexture(descriptor: depth),
              let command = commands.makeCommandBuffer() else { throw CocoaError(.fileWriteUnknown) }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = output
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = depthTexture
        pass.depthAttachment.loadAction = .clear
        draw(at: distance, size: CGSize(width: width, height: height), pass: pass, command: command)
        command.commit()
        command.waitUntilCompleted()
        if let error = command.error { throw error }
        var pixels = Data(count: width * height * 4)
        pixels.withUnsafeMutableBytes { bytes in
            if let address = bytes.baseAddress {
                output.getBytes(address, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            }
        }
        guard let provider = CGDataProvider(data: pixels as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: space, bitmapInfo: [.byteOrder32Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue)],
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw CocoaError(.fileWriteUnknown) }
        return image
    }
    #endif
}
