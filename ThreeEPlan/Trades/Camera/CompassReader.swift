import ARKit
import CoreMotion
import simd

/// The phone's compass for lining the camera up with the plan: where north is in an AR session's horizontal axes
/// (x = world x, y = −world z), read from Core Motion's attitude against magnetic north and the AR camera's direction.
/// Magnetic north is enough: the same building gives the same readings, steel and wiring included.
final class CompassReader {
    /// One motion manager for the whole app, as Core Motion asks; it runs while any reader does
    private static let motion = CMMotionManager()
    private static var readers = 0
    private(set) var running = false

    static var isAvailable: Bool {
        CMMotionManager.availableAttitudeReferenceFrames().contains(.xMagneticNorthZVertical)
    }

    func start() {
        let motion = Self.motion
        guard !running, Self.isAvailable, motion.isDeviceMotionAvailable else { return }
        running = true
        Self.readers += 1
        guard !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 30
        motion.startDeviceMotionUpdates(using: .xMagneticNorthZVertical)
    }

    func stop() {
        guard running else { return }
        running = false
        Self.readers = max(0, Self.readers - 1)
        if Self.readers == 0 { Self.motion.stopDeviceMotionUpdates() }
    }

    deinit { stop() }

    /// North in the session's horizontal axes (radians counter-clockwise from +x) and how much to trust this reading;
    /// nil while the phone turns fast, looks straight up or down, or the compass is not calibrated
    func north(camera: simd_float4x4) -> (angle: Double, weight: Double)? {
        guard running, let m = Self.motion.deviceMotion else { return nil }
        let weight: Double
        switch m.magneticField.accuracy {
        case .high: weight = 1
        case .medium: weight = 0.7
        case .low: weight = 0.3
        default: return nil
        }
        let r = m.rotationRate
        guard (r.x * r.x + r.y * r.y + r.z * r.z).squareRoot() < 0.6 else { return nil }
        guard let bearing = Self.backCameraBearing(m) else { return nil }
        // The AR camera looks along its −z, out of the back of the phone, like Core Motion's −z
        let f = -camera.columns.2
        let flat = Vec2(Double(f.x), Double(-f.z))
        guard flat.length > 0.5 else { return nil }
        return (SpatialAlign.northAngle(cameraDirection: flat.normalized, bearing: bearing), weight)
    }

    /// Compass bearing of the back camera, radians clockwise from magnetic north
    private static func backCameraBearing(_ m: CMDeviceMotion) -> Double? {
        let q = m.attitude.quaternion
        let attitude = simd_quatd(ix: q.x, iy: q.y, iz: q.z, r: q.w)
        let g = simd_double3(m.gravity.x, m.gravity.y, m.gravity.z)
        guard simd_length(g) > 0.5 else { return nil }
        // Whichever way the quaternion turns, gravity must come out pointing down (−Z) in the reference frame
        let a = attitude.act(simd_normalize(g))
        let b = attitude.inverse.act(simd_normalize(g))
        let toReference: simd_quatd
        if a.z < -0.9, a.z <= b.z {
            toReference = attitude
        } else if b.z < -0.9 {
            toReference = attitude.inverse
        } else {
            return nil
        }
        // Reference frame: X magnetic north, Y west, Z up
        let back = toReference.act(simd_double3(0, 0, -1))
        guard (back.x * back.x + back.y * back.y).squareRoot() > 0.5 else { return nil }
        return atan2(-back.y, back.x)
    }
}
