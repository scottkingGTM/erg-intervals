import AppKit
import MetalKit
import SwiftUI

enum ScenicRoad {
    static let poster = Bundle.module.url(forResource: "AlpinePassPoster", withExtension: "jpg")
        .flatMap(NSImage.init(contentsOf:))
}

struct AlpineDrive: NSViewRepresentable {
    let speed: Double?
    var lookingBack = false

    @MainActor final class Surface: NSView {
        var renderView: MTKView?
        let opening = CALayer()

        override func layout() {
            super.layout()
            opening.frame = bounds
            if renderView?.isPaused == true && window != nil { renderView?.draw() }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    @MainActor final class Coordinator {
        var renderer: AlpineRenderer?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> Surface {
        let surface = Surface(frame: .zero)
        guard let device = MTLCreateSystemDefaultDevice(), let renderer = try? AlpineRenderer(device: device) else {
            return surface
        }
        renderer.lookingBack = lookingBack
        renderer.prepare()
        let view = MTKView(frame: .zero, device: device)
        view.colorPixelFormat = AlpineRenderer.colorFormat
        view.depthStencilPixelFormat = AlpineRenderer.depthFormat
        view.preferredFramesPerSecond = 30
        view.isPaused = true
        view.delegate = renderer
        view.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            view.topAnchor.constraint(equalTo: surface.topAnchor),
            view.bottomAnchor.constraint(equalTo: surface.bottomAnchor)
        ])
        surface.wantsLayer = true
        surface.opening.contents = ScenicRoad.poster
        surface.opening.contentsGravity = .resizeAspectFill
        surface.opening.masksToBounds = true
        surface.opening.zPosition = 1
        surface.layer?.addSublayer(surface.opening)
        renderer.onFirstPresentation = { [weak surface] in surface?.opening.removeFromSuperlayer() }
        context.coordinator.renderer = renderer
        surface.renderView = view
        renderer.updateTarget(speed, in: view)
        return surface
    }

    func updateNSView(_ surface: Surface, context: Context) {
        if let view = surface.renderView {
            let renderer = context.coordinator.renderer
            let changed = renderer?.lookingBack != lookingBack
            renderer?.lookingBack = lookingBack
            renderer?.updateTarget(speed, in: view)
            if changed && view.isPaused { view.draw() }
        }
    }

    static func dismantleNSView(_ surface: Surface, coordinator: Coordinator) {
        surface.renderView?.isPaused = true
        surface.renderView?.delegate = nil
        coordinator.renderer = nil
    }
}
