import CoreAudio
import Foundation

/// 默认输出改变后重新识别设备，绝不沿用上一个蓝牙或 USB 设备的确认。
final class MacOutput {
    struct Device: Equatable {
        let uid: String
        let name: String
        let wired: Bool
    }

    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var listeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private(set) var confirmed: Device?

    /// 监听默认输出和设备热插拔，也处理同一内置设备的插孔切换。
    func observe(_ changed: @escaping @MainActor () -> Void) {
        clearListeners()
        listen(system, kAudioHardwarePropertyDefaultOutputDevice, changed: changed)
        listen(system, kAudioHardwarePropertyDevices, changed: changed)
        if let id = number(system, kAudioHardwarePropertyDefaultOutputDevice) {
            listen(id, kAudioDevicePropertyJackIsConnected, scope: kAudioDevicePropertyScopeOutput, changed: changed)
            listen(id, kAudioDevicePropertyDeviceIsAlive, changed: changed)
            listen(id, kAudioDevicePropertyDataSource, scope: kAudioDevicePropertyScopeOutput, changed: changed)
        }
    }

    /// 在主队列切换播放器状态，保留原始回调以便注销。
    private func listen(_ id: AudioObjectID, _ selector: UInt32, scope: UInt32 = kAudioObjectPropertyScopeGlobal,
                        changed: @escaping @MainActor () -> Void) {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        let callback: AudioObjectPropertyListenerBlock = { _, _ in MainActor.assumeIsolated { changed() } }
        if AudioObjectHasProperty(id, &address), AudioObjectAddPropertyListenerBlock(id, &address, .main, callback) == noErr {
            listeners.append((id, address, callback))
        }
    }

    /// 只接受有线耳机插孔或用户可明确确认的蓝牙、USB 设备。
    var current: Device? { device(speaker: false) }

    /// 只在系统报告内置扬声器时开放外放，未知设备保持禁用。
    func device(speaker: Bool) -> Device? {
        guard let id = number(system, kAudioHardwarePropertyDefaultOutputDevice), id != kAudioObjectUnknown,
              number(id, kAudioDevicePropertyDeviceIsAlive) == 1,
              let kind = number(id, kAudioDevicePropertyTransportType),
              let uid = string(id, kAudioDevicePropertyDeviceUID), !uid.isEmpty,
              let name = string(id, kAudioObjectPropertyName), !name.isEmpty else { return nil }
        let wired = kind == kAudioDeviceTransportTypeBuiltIn &&
            number(id, kAudioDevicePropertyJackIsConnected, scope: kAudioDevicePropertyScopeOutput) == 1
        if speaker {
            let source = number(id, kAudioDevicePropertyDataSource, scope: kAudioDevicePropertyScopeOutput)
            guard kind == kAudioDeviceTransportTypeBuiltIn, !wired,
                  source == 0x6973706B || uid == "BuiltInSpeakerDevice" else { return nil }
            return Device(uid: uid, name: name, wired: false)
        }
        guard wired || [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE,
                        kAudioDeviceTransportTypeUSB].contains(kind) else { return nil }
        return Device(uid: uid, name: name, wired: wired)
    }

    var verified: Device? {
        guard let device = current, device.wired || device == confirmed else { return nil }
        return device
    }

    /// 弹窗显示期间若输出已改变则拒绝确认。
    func confirm(_ device: Device?) {
        confirmed = current == device ? device : nil
    }

    /// 读取系统设备编号、传输类型和连接状态。
    private func number(_ id: AudioObjectID, _ selector: UInt32, scope: UInt32 = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: value))
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    /// 读取系统返回的名称和稳定的输出 UID。
    private func string(_ id: AudioObjectID, _ selector: UInt32) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    /// 释放上一条路由的监听，避免重复触发恢复。
    private func clearListeners() {
        for (id, var address, callback) in listeners {
            AudioObjectRemovePropertyListenerBlock(id, &address, .main, callback)
        }
        listeners.removeAll()
    }

    deinit { clearListeners() }
}
