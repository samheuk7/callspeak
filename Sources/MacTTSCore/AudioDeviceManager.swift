import CoreAudio
import Foundation

public final class AudioDeviceManager {
    public var onTopologyChanged: (() -> Void)?

    private var listenerQueue = DispatchQueue(label: "com.tb.mactts.coreaudio.listener")
    private var devicesBlock: AudioObjectPropertyListenerBlock?
    private var defaultOutBlock: AudioObjectPropertyListenerBlock?
    private var defaultInBlock: AudioObjectPropertyListenerBlock?
    private var isListening = false

    public init() {}

    deinit {
        stopMonitoring()
    }

    public func fetchDevices() -> [AudioDeviceInfo] {
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        let defaultOut = defaultDeviceID(selector: kAudioHardwarePropertyDefaultOutputDevice)
        let defaultIn = defaultDeviceID(selector: kAudioHardwarePropertyDefaultInputDevice)

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObject, &address, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return []
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(systemObject, &address, 0, nil, &dataSize, &deviceIDs) == noErr else {
            return []
        }

        var infos: [AudioDeviceInfo] = []
        for devID in deviceIDs {
            guard devID != 0 else { continue }
            let name = stringProperty(deviceID: devID, selector: kAudioObjectPropertyName) ?? "알 수 없는 장치"
            let uid = stringProperty(deviceID: devID, selector: kAudioDevicePropertyDeviceUID) ?? "device-\(devID)"
            let inCh = channelCount(deviceID: devID, scope: kAudioObjectPropertyScopeInput)
            let outCh = channelCount(deviceID: devID, scope: kAudioObjectPropertyScopeOutput)
            guard inCh > 0 || outCh > 0 else { continue }

            let transport = uint32Property(deviceID: devID, selector: kAudioDevicePropertyTransportType) ?? 0
            let isVirtual = detectVirtualDevice(name: name, uid: uid, transportType: transport)

            infos.append(AudioDeviceInfo(
                deviceID: devID,
                uid: uid,
                name: name,
                inputChannels: inCh,
                outputChannels: outCh,
                transportType: transport,
                isVirtual: isVirtual,
                isDefaultOutput: devID == defaultOut,
                isDefaultInput: devID == defaultIn
            ))
        }

        infos.sort { lhs, rhs in
            if lhs.isVirtual != rhs.isVirtual { return !lhs.isVirtual }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        return infos
    }

    public func startMonitoring() {
        guard !isListening else { return }
        isListening = true
        let systemObject = AudioObjectID(kAudioObjectSystemObject)

        let notify: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.onTopologyChanged?()
        }

        var devicesAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var outAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var inAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        devicesBlock = notify
        defaultOutBlock = notify
        defaultInBlock = notify

        AudioObjectAddPropertyListenerBlock(systemObject, &devicesAddr, listenerQueue, notify)
        AudioObjectAddPropertyListenerBlock(systemObject, &outAddr, listenerQueue, notify)
        AudioObjectAddPropertyListenerBlock(systemObject, &inAddr, listenerQueue, notify)
    }

    public func stopMonitoring() {
        guard isListening else { return }
        isListening = false
        let systemObject = AudioObjectID(kAudioObjectSystemObject)

        if let block = devicesBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(systemObject, &addr, listenerQueue, block)
        }
        if let block = defaultOutBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(systemObject, &addr, listenerQueue, block)
        }
        if let block = defaultInBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultInputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(systemObject, &addr, listenerQueue, block)
        }
        devicesBlock = nil
        defaultOutBlock = nil
        defaultInBlock = nil
    }

    public func detectVirtualDevice(name: String, uid: String, transportType: UInt32) -> Bool {
        if transportType == kAudioDeviceTransportTypeVirtual {
            return true
        }
        let lower = (name + " " + uid).lowercased()
        let virtualKeywords = [
            "blackhole",
            "existentialaudio",
            "vb-cable",
            "vbcable",
            "loopback",
            "soundflower",
            "background music",
            "zoomaudiodevice",
            "msteamsaudio",
            "webex",
            "virtual"
        ]
        return virtualKeywords.contains(where: { lower.contains($0) })
    }

    private func defaultDeviceID(selector: AudioObjectPropertySelector) -> AudioDeviceID {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var devID: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devID)
        return status == noErr ? devID : 0
    }

    private func stringProperty(deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var unmanaged: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &unmanaged) { ptr in
            AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, ptr)
        }
        guard status == noErr, let cfStr = unmanaged?.takeRetainedValue() else {
            return nil
        }
        return cfStr as String
    }

    private func uint32Property(deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> UInt32? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private func channelCount(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &addr, 0, nil, &size) == noErr, size > 0 else {
            return 0
        }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, raw) == noErr else {
            return 0
        }
        let abl = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return abl.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}
