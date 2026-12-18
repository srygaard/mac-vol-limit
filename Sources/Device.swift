import CoreAudio

func address(_ selector: AudioObjectPropertySelector,
             _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
             _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
}

func allDeviceIDs() -> [AudioObjectID] {
    var addr = address(kAudioHardwarePropertyDevices)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
    return ids
}

func name(of device: AudioObjectID) -> String? {
    var addr = address(kAudioObjectPropertyName)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    let status = withUnsafeMutablePointer(to: &value) {
        AudioObjectGetPropertyData(device, &addr, 0, nil, &size, $0)
    }
    guard status == noErr, let cf = value?.takeRetainedValue() else { return nil }
    return cf as String
}

func outputChannelCount(of device: AudioObjectID) -> Int {
    var addr = address(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(device, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
    let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
    defer { raw.deallocate() }
    guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, raw) == noErr else { return 0 }
    let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
    return list.reduce(0) { $0 + Int($1.mNumberChannels) }
}

func volumeAddress(_ element: AudioObjectPropertyElement) -> AudioObjectPropertyAddress {
    address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, element)
}

func hasSettableVolume(_ device: AudioObjectID, _ element: AudioObjectPropertyElement) -> Bool {
    var addr = volumeAddress(element)
    guard AudioObjectHasProperty(device, &addr) else { return false }
    var settable: DarwinBoolean = false
    return AudioObjectIsPropertySettable(device, &addr, &settable) == noErr && settable.boolValue
}

func getVolume(_ device: AudioObjectID, _ element: AudioObjectPropertyElement) -> Float32? {
    var addr = volumeAddress(element)
    var value: Float32 = 0
    var size = UInt32(MemoryLayout<Float32>.size)
    return AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr ? value : nil
}

@discardableResult
func setVolume(_ device: AudioObjectID, _ element: AudioObjectPropertyElement, _ value: Float32) -> Bool {
    var addr = volumeAddress(element)
    var v = value
    return AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr
}

/// Every output device whose name contains `wanted`, ignoring case. The exact
/// value "*" selects every output device; it is not a wildcard.
func findDevices(named wanted: String) -> [AudioObjectID] {
    allDeviceIDs().filter { id in
        guard outputChannelCount(of: id) > 0 else { return false }
        return wanted == "*" || (name(of: id)?.localizedCaseInsensitiveContains(wanted) ?? false)
    }
}
