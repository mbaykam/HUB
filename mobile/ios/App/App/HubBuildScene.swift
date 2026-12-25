import SwiftUI
import SceneKit
import HubNative

/// The meshes of a build, read once off the main thread.
struct HubBuildModel: Sendable {
    let id = UUID()
    let meshes: [HubGLBMesh]
    let lines: [HubGLBLines]

    static func read(_ data: Data) async throws -> HubBuildModel {
        try await Task.detached(priority: .userInitiated) {
            let drawing = try HubGLB.drawing(data)
            return HubBuildModel(meshes: drawing.meshes, lines: drawing.lines)
        }.value
    }
}

/// Part colours as the app shows them: the same hue, calmer.
enum HubBuildLook {
    static func soft(_ color: UIColor) -> UIColor {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        guard color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else { return color }
        return UIColor(hue: hue, saturation: saturation * 0.6, brightness: brightness * 0.78, alpha: alpha)
    }
}

/// The solid itself: one finger turns it with some swing, two fingers move it,
/// a pinch zooms, a double tap shows all of it again, a tap picks a part.
struct HubBuildScene: UIViewRepresentable {
    let model: HubBuildModel
    let parts: [HubBuildReport.Part]
    /// 0 is assembled, 1 is taken apart.
    let apart: Double
    let showsSizes: Bool
    /// Counts up when the user asks to see everything again.
    let resets: Int
    @Binding var selected: String?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.inertiaEnabled = true
        view.defaultCameraController.minimumVerticalAngle = -89
        view.defaultCameraController.maximumVerticalAngle = 89
        view.isAccessibilityElement = true
        context.coordinator.attach(view)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let coordinator = context.coordinator
        coordinator.picked = { selected = $0 }
        coordinator.show(model)
        coordinator.arrange(parts, apart: apart)
        coordinator.mark(selected)
        coordinator.measure(parts, visible: showsSizes, selected: selected, apart: apart)
        coordinator.reset(resets)
        view.accessibilityLabel = parts.isEmpty ? "3D model" : "3D model with " + parts.map(\.name).joined(separator: ", ")
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var picked: (String?) -> Void = { _ in }
        private weak var view: SCNView?
        private let scene = SCNScene()
        private let content = SCNNode()
        private let sizes = SCNNode()
        private let camera = SCNNode()
        private var shown: UUID?
        private var nodes: [String: SCNNode] = [:]
        private var span: Float = 0
        /// How far from the build the camera has to stand to see all of it.
        private var away: Float = 0
        private var taken = 0.0
        private var resets = 0
        private var measured = ""

        func attach(_ view: SCNView) {
            self.view = view
            scene.rootNode.addChildNode(content)
            scene.rootNode.addChildNode(sizes)
            camera.camera = SCNCamera()
            camera.camera?.fieldOfView = 32
            camera.camera?.automaticallyAdjustsZRange = true
            scene.rootNode.addChildNode(camera)
            // A key light that stays with the eye, a soft fill and some sky.
            for (kind, intensity, position) in [(SCNLight.LightType.directional, CGFloat(720), SCNVector3(-0.5, 0.8, 1)), (.directional, 260, SCNVector3(0.9, -0.3, 0.4)), (.ambient, 330, SCNVector3Zero)] {
                let node = SCNNode()
                node.light = SCNLight()
                node.light?.type = kind
                node.light?.intensity = intensity
                if kind == .directional {
                    node.position = position
                    node.look(at: SCNVector3Zero)
                    camera.addChildNode(node)
                } else {
                    scene.rootNode.addChildNode(node)
                }
            }
            view.scene = scene
            view.pointOfView = camera
            let double = UITapGestureRecognizer(target: self, action: #selector(showAll))
            double.numberOfTapsRequired = 2
            let tap = UITapGestureRecognizer(target: self, action: #selector(pick(_:)))
            tap.require(toFail: double)
            tap.delegate = self
            double.delegate = self
            view.addGestureRecognizer(double)
            view.addGestureRecognizer(tap)
        }

        nonisolated func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        func show(_ model: HubBuildModel) {
            guard shown != model.id else { return }
            let first = shown == nil
            shown = model.id
            measured = ""
            content.childNodes.forEach { $0.removeFromParentNode() }
            nodes = [:]
            for mesh in model.meshes where !mesh.indices.isEmpty {
                let node = part(mesh.name)
                node.addChildNode(SCNNode(geometry: Self.solid(mesh)))
            }
            for line in model.lines where line.positions.count >= 6 {
                let drawn = SCNNode(geometry: Self.edges(line))
                drawn.name = "edges"
                part(line.name).addChildNode(drawn)
            }
            let (low, high) = content.boundingBox
            let size = max(high.x - low.x, high.y - low.y, high.z - low.z)
            // A slider keeps the view where it is, unless the size changed a lot.
            if first || size > span * 1.2 || size < span / 1.5 { fit() }
            taken = 0
        }

        private func part(_ name: String?) -> SCNNode {
            let key = name ?? ""
            if let node = nodes[key] { return node }
            let node = SCNNode()
            node.name = key
            nodes[key] = node
            content.addChildNode(node)
            return node
        }

        func arrange(_ parts: [HubBuildReport.Part], apart: Double) {
            for part in parts {
                let move = HubBuildSpace.offset(part.explode, amount: apart)
                nodes[part.name]?.position = SCNVector3(move[0], move[1], move[2])
            }
            guard taken != apart else { return }
            taken = apart
            keepInView()
        }

        func mark(_ selected: String?) {
            for (name, node) in nodes {
                let faded = selected != nil && selected != name
                node.opacity = faded ? 0.35 : 1
            }
        }

        func reset(_ count: Int) {
            guard resets != count else { return }
            resets = count
            fit()
        }

        @objc private func showAll() { fit() }

        /// The middle of the build and the distance that shows all of it.
        private func reach(_ view: SCNView) -> (center: SCNVector3, distance: Float) {
            let (low, high) = content.boundingBox
            let center = SCNVector3((low.x + high.x) / 2, (low.y + high.y) / 2, (low.z + high.z) / 2)
            let dx = high.x - low.x, dy = high.y - low.y, dz = high.z - low.z
            let radius = max(0.001, (dx * dx + dy * dy + dz * dz).squareRoot() / 2)
            // The narrow side of the view decides how far away the camera stands.
            let half = Float(32 / 2 * Double.pi / 180)
            let shape = view.bounds.height > 0 ? Float(view.bounds.width / view.bounds.height) : 1
            return (center, radius / sin(shape < 1 ? atan(tan(half) * shape) : half) * 1.12)
        }

        /// Parts that move apart stay on screen: the same side of the build and
        /// the same zoom, from as much farther away as they need.
        private func keepInView() {
            guard let view, away > 0 else { return }
            let (center, distance) = reach(view)
            let eye = camera.position, old = view.defaultCameraController.target
            let line = SCNVector3(eye.x - old.x, eye.y - old.y, eye.z - old.z)
            let length = (line.x * line.x + line.y * line.y + line.z * line.z).squareRoot()
            guard length > 0 else { return }
            let step = distance / away
            view.defaultCameraController.stopInertia()
            camera.position = SCNVector3(center.x + line.x * step, center.y + line.y * step, center.z + line.z * step)
            view.defaultCameraController.target = center
            away = distance
        }

        /// The whole build from the front right, a little from above.
        private func fit() {
            guard let view else { return }
            let (low, high) = content.boundingBox
            span = max(high.x - low.x, high.y - low.y, high.z - low.z)
            let (center, distance) = reach(view)
            away = distance
            let side: (Float, Float, Float) = (0.55, 0.45, 0.70)
            camera.position = SCNVector3(center.x + side.0 * distance, center.y + side.1 * distance, center.z + side.2 * distance)
            camera.look(at: center, up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
            view.defaultCameraController.stopInertia()
            view.pointOfView = camera
            view.defaultCameraController.target = center
        }

        @objc private func pick(_ gesture: UITapGestureRecognizer) {
            guard let view else { return }
            let hits = view.hitTest(gesture.location(in: view), options: [.searchMode: SCNHitTestSearchMode.all.rawValue])
            var node = hits.first { $0.node.name != "edges" && $0.node.isDescendant(of: content) }?.node
            while let current = node, nodes[current.name ?? "-"] !== current { node = current.parent }
            let name = node?.name
            picked(name?.isEmpty == false ? name : nil)
        }

        /// Width, depth and height as lines with numbers, for the picked part or all.
        func measure(_ parts: [HubBuildReport.Part], visible: Bool, selected: String?, apart: Double) {
            let one = parts.first { $0.name == selected }
            // Around everything the numbers only hold while it is assembled.
            let shows = visible && (one != nil || apart == 0)
            let key = shows ? (shown?.uuidString ?? "") + (selected ?? "") + "\(one == nil ? 0 : apart)" : ""
            guard key != measured else { return }
            measured = key
            sizes.childNodes.forEach { $0.removeFromParentNode() }
            guard shows, let bounds = one.map({ (low: $0.low, size: $0.size) }) ?? HubBuildSpace.bounds(parts),
                  let box = HubBuildSpace.box(low: bounds.low, size: bounds.size) else { return }
            let move = HubBuildSpace.offset(one?.explode ?? [], amount: apart)
            sizes.position = SCNVector3(move[0], move[1], move[2])
            let gap = span * 0.07
            let (a, b) = (box.min, box.max)
            line(SCNVector3(a[0], a[1], b[2] + gap), SCNVector3(b[0], a[1], b[2] + gap), bounds.size[0])
            line(SCNVector3(b[0] + gap, a[1], b[2]), SCNVector3(b[0] + gap, a[1], a[2]), bounds.size[1])
            line(SCNVector3(a[0] - gap, a[1], b[2]), SCNVector3(a[0] - gap, b[1], b[2]), bounds.size[2])
        }

        private func line(_ from: SCNVector3, _ to: SCNVector3, _ length: Double) {
            let drawn = SCNNode(geometry: Self.edges(HubGLBLines(positions: [from.x, from.y, from.z, to.x, to.y, to.z]), color: HubWorkspacePalette.accentUIColor))
            sizes.addChildNode(drawn)
            let image = Self.label(HubBuildText.number(length) + " mm")
            let height = CGFloat(span) * 0.075
            let plane = SCNPlane(width: height * image.size.width / image.size.height, height: height)
            plane.firstMaterial?.diffuse.contents = image
            plane.firstMaterial?.lightingModel = .constant
            plane.firstMaterial?.readsFromDepthBuffer = false
            plane.firstMaterial?.isDoubleSided = true
            let label = SCNNode(geometry: plane)
            label.position = SCNVector3((from.x + to.x) / 2, (from.y + to.y) / 2, (from.z + to.z) / 2)
            label.constraints = [SCNBillboardConstraint()]
            label.renderingOrder = 10
            sizes.addChildNode(label)
        }

        private static func label(_ text: String) -> UIImage {
            let font = UIFont.monospacedDigitSystemFont(ofSize: 40, weight: .semibold)
            let words = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.white])
            let size = CGSize(width: ceil(words.size().width) + 36, height: ceil(words.size().height) + 16)
            return UIGraphicsImageRenderer(size: size).image { _ in
                UIColor(white: 0.08, alpha: 0.88).setFill()
                UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2).fill()
                words.draw(at: CGPoint(x: 18, y: 8))
            }
        }

        private static func source(_ values: [Float], _ semantic: SCNGeometrySource.Semantic) -> SCNGeometrySource {
            SCNGeometrySource(data: values.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: semantic, vectorCount: values.count / 3,
                              usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: MemoryLayout<Float>.size,
                              dataOffset: 0, dataStride: MemoryLayout<Float>.size * 3)
        }

        private static func solid(_ mesh: HubGLBMesh) -> SCNGeometry {
            let geometry = SCNGeometry(sources: [source(mesh.positions, .vertex), source(mesh.normals, .normal)], elements: [
                SCNGeometryElement(data: mesh.indices.withUnsafeBufferPointer { Data(buffer: $0) }, primitiveType: .triangles,
                                   primitiveCount: mesh.indices.count / 3, bytesPerIndex: MemoryLayout<UInt32>.size)
            ])
            let material = SCNMaterial()
            // The file keeps linear colors, as glTF asks; the screen wants them back.
            let color = (mesh.color ?? [0.27, 0.45, 1, 1]).map { CGFloat(pow(max(0, $0), 1 / 2.2)) }
            material.diffuse.contents = HubBuildLook.soft(color.count == 4 ? UIColor(red: color[0], green: color[1], blue: color[2], alpha: 1) : .systemIndigo)
            material.lightingModel = .physicallyBased
            material.roughness.contents = 0.55
            material.isDoubleSided = true
            geometry.materials = [material]
            return geometry
        }

        private static func edges(_ line: HubGLBLines, color: UIColor = UIColor(white: 0, alpha: 1)) -> SCNGeometry {
            let count = line.positions.count / 3
            let indices = (0..<UInt32(count)).map { $0 }
            let geometry = SCNGeometry(sources: [source(line.positions, .vertex)], elements: [SCNGeometryElement(indices: indices, primitiveType: .line)])
            let material = SCNMaterial()
            material.diffuse.contents = color
            material.lightingModel = .constant
            geometry.materials = [material]
            return geometry
        }
    }
}

private extension SCNNode {
    func isDescendant(of other: SCNNode) -> Bool {
        var node: SCNNode? = self
        while let current = node { if current === other { return true }; node = current.parent }
        return false
    }
}
