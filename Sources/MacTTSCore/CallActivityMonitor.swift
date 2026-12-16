import CoreAudio
import Darwin
import Foundation

/// Pure classifier that determines whether a Core Audio process represents an active voice/phone call.
public enum CallProcessClassifier {
    /// Dedicated macOS telephony / FaceTime / iPhone Continuity daemons & apps.
    /// When any of these has active audio input OR output, a phone/FaceTime call is in progress.
    private static let telephonyIdentifiers: [(match: String, displayName: String)] = [
        ("avconferenced", "iPhone / FaceTime"),
        ("com.apple.facetime", "FaceTime"),
        ("com.apple.phone", "Phone"),
        ("com.apple.telephonyutilities", "Phone"),
        ("callservicesd", "Phone"),
        ("com.apple.callhistory", "Phone")
    ]

    /// Multi-purpose communication apps (chat + voice/video calls).
    /// Require active audio INPUT (microphone) so ordinary chat notification sounds never trigger call mode.
    private static let voipAppIdentifiers: [(match: String, displayName: String)] = [
        ("us.zoom.xos", "Zoom"),
        ("zoom.us", "Zoom"),
        ("com.microsoft.teams", "Teams"),
        ("com.hnc.discord", "Discord"),
        ("com.kakao.kakaotalkmac", "KakaoTalk"),
        ("com.tinyspeck.slackmacgap", "Slack"),
        ("com.cisco.webex", "Webex"),
        ("com.skype.skype", "Skype"),
        ("jp.naver.line.mac", "LINE"),
        ("net.whatsapp.whatsapp", "WhatsApp")
    ]

    public static func classify(
        bundleID: String,
        processName: String,
        pid: pid_t,
        selfPID: pid_t,
        isRunningInput: Bool,
        isRunningOutput: Bool
    ) -> DetectedCallInfo? {
        guard pid != selfPID else { return nil }
        guard isRunningInput || isRunningOutput else { return nil }

        let lowerBundle = bundleID.lowercased()
        let lowerProc = processName.lowercased()

        // 1. Dedicated telephony / FaceTime / iPhone Continuity calls
        for entry in telephonyIdentifiers {
            if lowerBundle.contains(entry.match) || lowerProc.contains(entry.match) {
                return DetectedCallInfo(appName: entry.displayName, bundleID: bundleID, pid: pid)
            }
        }

        // 2. VoIP / Meeting apps: require active audio input (mic) to confirm an actual call
        if isRunningInput {
            for entry in voipAppIdentifiers {
                if lowerBundle.contains(entry.match) || lowerProc.contains(entry.match) {
                    return DetectedCallInfo(appName: entry.displayName, bundleID: bundleID, pid: pid)
                }
            }
        }

        return nil
    }
}

/// Monitors macOS Core Audio active processes (macOS 14.2+) to automatically detect incoming/outgoing
/// iPhone Continuity calls, FaceTime calls, and VoIP meetings in real time.
@MainActor
public final class CallActivityMonitor {
    public var onActiveCallChanged: ((DetectedCallInfo?) -> Void)?

    public private(set) var activeCall: DetectedCallInfo?

    private var pollTimer: Timer?
    private var lastDetectedCallAt: Date = .distantPast
    private let callEndGraceSeconds: TimeInterval = 4.0

    public init() {}

    public func startMonitoring() {
        guard pollTimer == nil else { return }
        pollOnce()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollOnce()
            }
        }
    }

    public func stopMonitoring() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func pollOnce() {
        let detected = Self.scanActiveCallProcess()
        let now = Date()

        if let detected {
            lastDetectedCallAt = now
            if activeCall != detected {
                activeCall = detected
                onActiveCallChanged?(detected)
            }
        } else if activeCall != nil {
            // Grace period so brief audio pauses mid-call never flicker out of call mode.
            if now.timeIntervalSince(lastDetectedCallAt) >= callEndGraceSeconds {
                activeCall = nil
                onActiveCallChanged?(nil)
            }
        }
    }

    // MARK: - Core Audio Process Scanner (macOS 14.2+)

    public static func scanActiveCallProcess() -> DetectedCallInfo? {
        guard #available(macOS 14.2, *) else { return nil }

        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObject, &address, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return nil
        }

        let count = Int(dataSize) / MemoryLayout<AudioObjectID>.size
        var processIDs = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(systemObject, &address, 0, nil, &dataSize, &processIDs) == noErr else {
            return nil
        }

        let selfPID = getpid()

        for objID in processIDs where objID != AudioObjectID(kAudioObjectUnknown) {
            let pid = pidProperty(objectID: objID) ?? 0
            guard pid > 0, pid != selfPID else { continue }

            let isInput = boolProperty(objectID: objID, selector: kAudioProcessPropertyIsRunningInput)
            let isOutput = boolProperty(objectID: objID, selector: kAudioProcessPropertyIsRunningOutput)
            guard isInput || isOutput else { continue }

            let bundleID = stringProperty(objectID: objID, selector: kAudioProcessPropertyBundleID) ?? ""
            let procName = processNameForPID(pid)

            if let match = CallProcessClassifier.classify(
                bundleID: bundleID,
                processName: procName,
                pid: pid,
                selfPID: selfPID,
                isRunningInput: isInput,
                isRunningOutput: isOutput
            ) {
                return match
            }
        }
        return nil
    }

    private static func pidProperty(objectID: AudioObjectID) -> pid_t? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        guard AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, &value) == noErr else {
            return nil
        }
        return value
    }

    private static func boolProperty(objectID: AudioObjectID, selector: AudioObjectPropertySelector) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, &value) == noErr else {
            return false
        }
        return value != 0
    }

    private static func stringProperty(objectID: AudioObjectID, selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var unmanaged: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &unmanaged) { ptr in
            AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, ptr)
        }
        guard status == noErr, let cfStr = unmanaged?.takeRetainedValue() else {
            return nil
        }
        return cfStr as String
    }

    private static func processNameForPID(_ pid: pid_t) -> String {
        var nameBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let len = proc_name(pid, &nameBuf, UInt32(nameBuf.count))
        if len > 0 {
            return String(cString: nameBuf)
        }
        return ""
    }
}
