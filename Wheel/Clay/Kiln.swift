import Metal
import simd

/// Draws clay on the graphics chip, into a view or a picture.
final class Kiln {
  /// Nil where there is no graphics chip to use.
  static let shared = Kiln()

  /// How one frame looks.
  struct Look {
    var glaze = SIMD3<Float>(0.32, 0.31, 0.82)
    var angle: Float = 0, coat: Float = 0, fired: Float = 0
    /// 0 is on the wheel, 1 is lifted off it and enlarged.
    var lifted: Float = 0
    /// 1 in a light room, less in a dark one.
    var room: Float = 1
    var onWheel: Bool { lifted < 0.5 }

    func place(_ pot: Pot) -> (zoom: Float, base: Float) {
      let zoom = 1 + lifted * (min(max(265 / pot.height, 1), 1.25) - 1)
      return (zoom, Stage.base + lifted * (180 + pot.height * Stage.across * zoom / 2 - Stage.base))
    }
  }

  private struct Scene {
    var glaze = SIMD4<Float>(), angle: Float = 0, coat: Float = 0, fired: Float = 0, open: Float = 1
    var zoom: Float = 1, base = Stage.base, foot: Float = 0, kind: Float = 0
    var box = SIMD4<Float>(), tilt = Stage.tilt, across = Stage.across, sides = Float(Kiln.sides), strength: Float = 1, room: Float = 1
  }

  nonisolated static let sides = 144, samples = 4
  let device: any MTLDevice
  private let queue: any MTLCommandQueue
  private var pipeline: (any MTLRenderPipelineState)?
  private let depth: any MTLDepthStencilState
  private let disc: [Pot.Ring] = {
    let edge: [(Float, Float, Float, Float)] = [(150, -16.5, 1, 0), (151, -15.5, 1, 0), (151, -1.2, 1, 0), (150.6, -0.4, 0.7, 0.7), (149.8, 0, 0, 1), (0.01, 0, 0, 1)]
    return edge.map { Pot.Ring(radius: $0.0, height: $0.1, t: 0, inside: 0, out: $0.2, up: $0.3) }
  }()

  private init?() {
    guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
    let look = MTLDepthStencilDescriptor()
    look.depthCompareFunction = .less
    look.isDepthWriteEnabled = true
    guard let depth = device.makeDepthStencilState(descriptor: look) else { return nil }
    self.device = device; self.queue = queue; self.depth = depth
  }

  /// Gets the drawing code ready. It takes a moment the first time, so this waits off the main thread.
  func warmUp() async { if pipeline == nil { pipeline = try? await Self.compile(for: device) } }
  /// The same, for when a picture is needed right now.
  private func ready() -> (any MTLRenderPipelineState)? {
    if pipeline == nil { pipeline = try? Self.build(device.makeLibrary(source: Self.source, options: nil), device) }
    return pipeline
  }

  nonisolated static let source: String = {
    guard let url = Bundle.main.url(forResource: "clay", withExtension: "msl") else { return "" }
    return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
  }()

  @concurrent private nonisolated static func compile(for device: any MTLDevice) async throws -> any MTLRenderPipelineState {
    try await build(device.makeLibrary(source: source, options: nil), device)
  }

  private nonisolated static func build(_ library: any MTLLibrary, _ device: any MTLDevice) throws -> any MTLRenderPipelineState {
    let plan = MTLRenderPipelineDescriptor()
    plan.vertexFunction = library.makeFunction(name: "clayPoint")
    plan.fragmentFunction = library.makeFunction(name: "clayColor")
    plan.rasterSampleCount = samples
    plan.depthAttachmentPixelFormat = .depth32Float
    let color = plan.colorAttachments[0]!
    color.pixelFormat = .bgra8Unorm
    color.isBlendingEnabled = true
    color.sourceRGBBlendFactor = .one; color.sourceAlphaBlendFactor = .one
    color.destinationRGBBlendFactor = .oneMinusSourceAlpha; color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
    return try device.makeRenderPipelineState(descriptor: plan)
  }

  /// Draws one frame. `finish` gets the buffer before it's sent, to show it or wait for it.
  @discardableResult
  func draw(_ pot: Pot, _ look: Look, into pass: MTLRenderPassDescriptor, wait: Bool = false, finish: (any MTLCommandBuffer) -> Void = { _ in }) -> Bool {
    guard let pipeline = wait ? ready() : pipeline, let buffer = queue.makeCommandBuffer(), let pen = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
    pen.setRenderPipelineState(pipeline)
    pen.setDepthStencilState(depth)
    let (zoom, base) = look.place(pot), foot = pot.radii[0] - 2
    var scene = Scene(glaze: SIMD4(look.glaze, 1), angle: look.angle, coat: look.coat, fired: look.fired, open: pot.open, zoom: zoom, base: base, foot: foot)

    func shadow(_ x: Float, _ y: Float, _ width: Float, _ height: Float, _ strength: Float) {
      var soft = scene
      soft.kind = 2; soft.box = SIMD4(x, y, width, height); soft.strength = strength
      pen.setVertexBytes(&soft, length: MemoryLayout<Scene>.stride, index: 1)
      pen.setFragmentBytes(&soft, length: MemoryLayout<Scene>.stride, index: 1)
      var none = disc[0]
      pen.setVertexBytes(&none, length: MemoryLayout<Pot.Ring>.stride, index: 0)
      pen.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }
    func lathe(_ rings: [Pot.Ring], _ scene: inout Scene) {
      rings.withUnsafeBytes { bytes in
        // Small lists can go along with the command. A pot is too big for that.
        if bytes.count <= 4096 { pen.setVertexBytes(bytes.baseAddress!, length: bytes.count, index: 0) }
        else { pen.setVertexBuffer(device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count), offset: 0, index: 0) }
      }
      pen.setVertexBytes(&scene, length: MemoryLayout<Scene>.stride, index: 1)
      pen.setFragmentBytes(&scene, length: MemoryLayout<Scene>.stride, index: 1)
      pen.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: (Self.sides + 1) * 2, instanceCount: rings.count - 1)
    }

    if look.onWheel {
      shadow(188, 304, 186, 62, 0.42)
      var steel = scene
      steel.kind = 1; steel.zoom = 1; steel.base = Stage.base; steel.strength = 1; steel.room = look.room
      lathe(disc, &steel)
    } else {
      shadow(184, base + 1, (pot.radii[0] + 58) * zoom, 26 * zoom, 0.5)
    }
    lathe(pot.rings(), &scene)
    pen.endEncoding()
    finish(buffer)
    buffer.commit()
    if wait { buffer.waitUntilCompleted() }
    return true
  }

  /// A finished picture with a clear background, as rows of blue, green, red and alpha.
  func pixels(_ pot: Pot, _ look: Look, size: Int) -> [UInt8]? {
    func texture(_ format: MTLPixelFormat, _ samples: Int) -> (any MTLTexture)? {
      let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size, height: size, mipmapped: false)
      plan.usage = .renderTarget
      plan.sampleCount = samples
      if samples > 1 { plan.textureType = .type2DMultisample; plan.storageMode = .private } else { plan.storageMode = .shared }
      return device.makeTexture(descriptor: plan)
    }
    guard let rough = texture(.bgra8Unorm, Self.samples), let far = texture(.depth32Float, Self.samples), let done = texture(.bgra8Unorm, 1) else { return nil }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = rough
    pass.colorAttachments[0].resolveTexture = done
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].storeAction = .multisampleResolve
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
    pass.depthAttachment.texture = far
    pass.depthAttachment.loadAction = .clear
    pass.depthAttachment.clearDepth = 1
    guard draw(pot, look, into: pass, wait: true) else { return nil }
    var bytes = [UInt8](repeating: 0, count: size * size * 4)
    done.getBytes(&bytes, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
    return bytes
  }
}
