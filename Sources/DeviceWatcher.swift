import CoreAudio
import Foundation

/// All state is only touched on `queue`.
final class DeviceWatcher {
    let queue = DispatchQueue(label: "vol-limit")

    /// nil until the first config arrives; nothing is limited before that.
    private var config: Config?
    private var limiters: [AudioObjectID: Limiter] = [:]

    /// Starts watching the device list. Limiting begins with the first apply(_:).
    func start() {
        var addr = address(kAudioHardwarePropertyDevices)
        let status = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, queue) { [unowned self] _, _ in
            self.refresh()
        }
        if status != noErr {
            warn("could not watch the device list (OSStatus \(status))")
            exit(2)
        }
    }

    /// Call on `queue`. A changed device name or cap replaces every Limiter.
    func apply(_ new: Config) {
        guard new != config else { return }
        let old = config
        config = new
        verbose = new.verbose
        guard old?.deviceName != new.deviceName || old?.maxPercent != new.maxPercent else { return }

        log("config: device \"\(new.deviceName)\", max \(new.maxPercent)%")
        for limiter in limiters.values { limiter.stop() }
        limiters = [:]
        if new.maxPercent >= 100 { log("max is 100%; not limiting"); return }
        refresh()
        if limiters.isEmpty { log("waiting for \"\(new.deviceName)\" to appear") }
    }

    /// Stops Limiters for devices that are gone and starts one for each new
    /// match. Does nothing at a 100% cap.
    private func refresh() {
        guard let config, config.maxPercent < 100 else { return }
        let found = Set(findDevices(named: config.deviceName))

        for (id, limiter) in limiters where !found.contains(id) {
            limiter.stop()
            limiters[id] = nil
            log("detached from device id \(id)")
            if limiters.isEmpty && found.isEmpty { log("waiting for \"\(config.deviceName)\" to appear") }
        }
        for id in found.sorted() {
            if let limiter = limiters[id] {
                limiter.attach()   // no-op if already attached; otherwise retries
            } else {
                let limiter = Limiter(device: id, maxPercent: config.maxPercent, queue: queue)
                limiters[id] = limiter
                limiter.start()
            }
        }
    }
}
