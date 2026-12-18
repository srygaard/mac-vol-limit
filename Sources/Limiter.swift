import CoreAudio
import Foundation

/// Bound to a single device ID for its whole life; a reconnect gets a new Limiter.
/// All state is only touched on `queue`.
final class Limiter {
    /// Slack for float readback, so 0.6000001 isn't treated as over the cap.
    static let tolerance: Float32 = 0.005
    static let main = kAudioObjectPropertyElementMain

    let device: AudioObjectID
    let maxPercent: Int
    let maxScalar: Float32
    let queue: DispatchQueue

    /// Set once stop() runs; callbacks already queued see it and do nothing.
    private var stopped = false
    /// Set while listening to the device's volume.
    private var volumeListener: AudioObjectPropertyListenerBlock?
    /// Set while waiting for a settable volume control to appear.
    private var controlsListener: AudioObjectPropertyListenerBlock?

    private var label: String { "\"\(name(of: device) ?? "device")\" (id \(device))" }

    init(device: AudioObjectID, maxPercent: Int, queue: DispatchQueue) {
        self.device = device
        self.maxPercent = maxPercent
        self.maxScalar = Float32(maxPercent) / 100
        self.queue = queue
    }

    /// Call on `queue`.
    func start() {
        attach()
    }

    /// Call on `queue`. Removes all listeners; the Limiter is dead afterwards.
    func stop() {
        stopped = true
        removeControlsListener()
        if let listener = volumeListener {
            var addr = volumeAddress(Self.main)
            AudioObjectRemovePropertyListenerBlock(device, &addr, queue, listener)
            volumeListener = nil
        }
    }

    /// Listen to the volume if possible; otherwise wait for the device's control
    /// list to change and try again. Safe to call repeatedly.
    func attach() {
        guard !stopped, volumeListener == nil else { return }

        if hasSettableVolume(device, Self.main) {
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.clamp() }
            var addr = volumeAddress(Self.main)
            let status = AudioObjectAddPropertyListenerBlock(device, &addr, queue, listener)
            if status == noErr {
                volumeListener = listener
                removeControlsListener()
                log("attached to \(label), max \(maxPercent)%")
                clamp()
                return
            }
            warn("could not watch the volume of \(label) (OSStatus \(status)); will retry when its controls change")
        } else if controlsListener == nil {
            warn("\(label) has no settable output volume yet; waiting for one to appear")
        }
        addControlsListener()
    }

    private func addControlsListener() {
        guard controlsListener == nil else { return }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.attach() }
        var addr = address(kAudioObjectPropertyControlList)
        if AudioObjectAddPropertyListenerBlock(device, &addr, queue, listener) == noErr {
            controlsListener = listener
        }
    }

    private func removeControlsListener() {
        guard let listener = controlsListener else { return }
        var addr = address(kAudioObjectPropertyControlList)
        AudioObjectRemovePropertyListenerBlock(device, &addr, queue, listener)
        controlsListener = nil
    }

    private func clamp() {
        guard !stopped, volumeListener != nil,
              let current = getVolume(device, Self.main),
              current > maxScalar + Self.tolerance else { return }
        // Some hardware rounds volume up past the cap: step down until it fits,
        // stopping at the first failure (e.g. the device is going away).
        var target = maxScalar
        var final: Float32?
        for _ in 0..<20 {
            guard setVolume(device, Self.main, target), let now = getVolume(device, Self.main) else { break }
            final = now
            if now <= maxScalar + Self.tolerance { break }
            target = max(0, target - 0.01)
        }
        let from = Int((current * 100).rounded())
        guard let final else {
            warn("could not lower the volume of \(label) from \(from)%; cap not enforced")
            return
        }
        let to = Int((final * 100).rounded())
        if final > maxScalar + Self.tolerance {
            warn("volume of \(label) is still \(to)% after clamping; cap is \(maxPercent)%")
        } else {
            log("clamped \(from)% -> \(to)%")
        }
    }
}
