import CoreAudio
import Foundation

func audioProperty<T>(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ initial: T) -> T? {
    var a = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var v = initial, size = UInt32(MemoryLayout<T>.size)
    return withUnsafeMutablePointer(to: &v) { AudioObjectGetPropertyData(id, &a, 0, nil, &size, $0) } == noErr ? v : nil
}
func audioString(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
    audioProperty(id, sel, kAudioObjectPropertyScopeGlobal, nil as Unmanaged<CFString>?)??.takeRetainedValue() as String?
}
func audioObjects(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
    var a = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
    var out = [AudioObjectID](repeating: 0, count: Int(size) / 4)
    return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &out) == noErr ? out : []
}
/// Device latency in frames: the device itself plus its stream.
func deviceLatencyFrames(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Double {
    let d = audioProperty(id, kAudioDevicePropertyLatency, scope, UInt32(0)) ?? 0
    let s = audioObjects(id, kAudioDevicePropertyStreams, scope).first.flatMap { audioProperty($0, kAudioStreamPropertyLatency, kAudioObjectPropertyScopeGlobal, UInt32(0)) } ?? 0
    return Double(d + s)
}

