import ARKit
import SceneKit
import UIKit

/// The camera as it was for one picture, so a point chosen on that picture
/// becomes a line into the room even after the phone moved.
struct HubCameraPose {
    let time: TimeInterval
    let transform: simd_float4x4
    let intrinsics: simd_float3x3
    /// The camera's own picture, which lies on its side.
    let resolution: CGSize
    var viewToImage = CGAffineTransform.identity

    var position: simd_float3 { transform.position }
    var forward: simd_float3 { -simd_float3(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z) }

    init(_ frame: ARFrame, viewToImage: CGAffineTransform = .identity) {
        time = frame.timestamp
        transform = frame.camera.transform
        intrinsics = frame.camera.intrinsics
        resolution = frame.camera.imageResolution
        self.viewToImage = viewToImage
    }

    /// The direction from the camera through a point of its own picture, in pixels.
    func direction(_ pixel: CGPoint) -> simd_float3 {
        let k = intrinsics
        let local = simd_float4((Float(pixel.x) - k.columns.2.x) / k.columns.0.x, -(Float(pixel.y) - k.columns.2.y) / k.columns.1.y, -1, 0)
        let world = transform * local
        return simd_normalize(simd_float3(world.x, world.y, world.z))
    }

    /// Where a place in the room is on the camera's own picture, in pixels.
    func pixel(_ world: simd_float3) -> CGPoint? {
        let local = simd_inverse(transform) * simd_float4(world, 1), k = intrinsics
        guard local.z < -0.05 else { return nil }
        return CGPoint(x: CGFloat(k.columns.0.x * local.x / -local.z + k.columns.2.x), y: CGFloat(k.columns.1.y * -local.y / -local.z + k.columns.2.y))
    }

    /// From fractions of what the user saw to pixels of the camera's own picture.
    func pixel(fraction: CGPoint) -> CGPoint {
        let image = fraction.applying(viewToImage)
        return CGPoint(x: image.x * resolution.width, y: image.y * resolution.height)
    }
}

/// Goes between the screen and the room for the live camera.
@MainActor
final class HubCameraRoom {
    weak var view: ARSCNView?

    var frame: ARFrame? { view?.session.currentFrame }
    var size: CGSize { view?.bounds.size ?? .zero }

    /// Now, with the way from the screen to the camera's picture.
    func pose() -> HubCameraPose? {
        guard let view, let frame, view.bounds.width > 0 else { return nil }
        let orientation = view.window?.windowScene?.interfaceOrientation ?? .portrait
        return HubCameraPose(frame, viewToImage: frame.displayTransform(for: orientation, viewportSize: view.bounds.size).inverted())
    }

    /// The surface behind a point of an earlier picture, or that far away.
    func place(_ pose: HubCameraPose, _ fraction: CGPoint, otherwise distance: Float) -> simd_float3 {
        let direction = pose.direction(pose.pixel(fraction: fraction))
        let query = ARRaycastQuery(origin: pose.position, direction: direction, allowing: .estimatedPlane, alignment: .any)
        if let result = view?.session.raycast(query).first { return result.worldTransform.position }
        return pose.position + direction * min(3, max(0.3, distance))
    }

    /// The same, on the plane that faces that camera and goes through `center`.
    func place(_ pose: HubCameraPose, _ fraction: CGPoint, through center: simd_float3) -> simd_float3? {
        let direction = pose.direction(pose.pixel(fraction: fraction))
        let along = simd_dot(direction, pose.forward)
        guard along > 0.01 else { return nil }
        return pose.position + direction * (simd_dot(center - pose.position, pose.forward) / along)
    }

    func place(at point: CGPoint) -> simd_float3? {
        guard let view else { return nil }
        if let query = view.raycastQuery(from: point, allowing: .estimatedPlane, alignment: .any),
           let result = view.session.raycast(query).first { return result.worldTransform.position }
        guard let camera = frame?.camera.transform.position else { return nil }
        let near = simd_float3(view.unprojectPoint(SCNVector3(Float(point.x), Float(point.y), 0)))
        let far = simd_float3(view.unprojectPoint(SCNVector3(Float(point.x), Float(point.y), 1)))
        return camera + simd_normalize(far - near) * 0.8
    }

    /// Where a place in the room is on the screen; nil behind the camera.
    func point(_ world: simd_float3) -> CGPoint? {
        guard let view, let camera = frame?.camera.transform else { return nil }
        let forward = -simd_float3(camera.columns.2.x, camera.columns.2.y, camera.columns.2.z)
        guard simd_dot(world - camera.position, forward) > 0.05 else { return nil }
        let projected = view.projectPoint(SCNVector3(world))
        return CGPoint(x: CGFloat(projected.x), y: CGFloat(projected.y))
    }

    func corners(around world: simd_float3, width: CGFloat, height: CGFloat) -> [simd_float3] {
        guard let view else { return [] }
        let center = view.projectPoint(SCNVector3(world))
        let offsets: [(CGFloat, CGFloat)] = [(-0.5, -0.5), (0.5, -0.5), (0.5, 0.5), (-0.5, 0.5)]
        return offsets.map { dx, dy in
            simd_float3(view.unprojectPoint(SCNVector3(center.x + Float(dx * width), center.y + Float(dy * height), center.z)))
        }
    }

    /// How big something is in the room that covers so many points on screen.
    func radius(at world: simd_float3, points: CGFloat) -> Float {
        guard let view else { return 0.05 }
        let center = view.projectPoint(SCNVector3(world))
        let edge = simd_float3(view.unprojectPoint(SCNVector3(center.x + Float(points), center.y, center.z)))
        return max(0.01, simd_length(edge - world))
    }
}

extension simd_float4x4 {
    var position: simd_float3 { simd_float3(columns.3.x, columns.3.y, columns.3.z) }
}
