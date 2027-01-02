import AppKit
import CoreAudio
import MediaPlayer

// Bluetooth headset buttons → Wispr Flow hands-free dictation, with no dongle.
//
//   Standby:    Play/Pause button → start dictation
//   Dictating:  volume button     → put the volume back, stop dictation
//
// Why two buttons: once the headset microphone opens, the headset switches from
// the music profile (A2DP) to the call profile (HFP), and its Play/Pause button
// no longer reaches macOS. Volume changes still do, so a volume change while
// dictating is read as "stop".
//
// Play/Pause arrives through MPRemoteCommandCenter, which only delivers to the
// "Now Playing" app — this process claims that role. Wispr Flow is driven by
// its URL scheme, so no keystrokes are sent and no privacy permission is needed.

let settleSeconds = 2.0    // after the mic opens, the profile switch moves the volume: ignore it
let giveUpSeconds = 10.0   // no mic within this time: dictation did not start
let micLostSeconds = 2.0   // the mic looks closed for a moment during the profile switch
let restoreSeconds = 1.5   // after a stop, keep putting the volume back for this long
let headsetLostSeconds = 1.0  // the headset must be gone this long before dictation is cancelled
let dryRun = ProcessInfo.processInfo.environment["DRY"] != nil

/// `action` is `start-hands-free` or `stop-hands-free`.
func tellFlow(_ action: String) {
    if dryRun { return }
    guard let url = URL(string: "wispr-flow://" + action) else { return }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = false   // the app being typed into stays in front
    NSWorkspace.shared.open(url, configuration: configuration, completionHandler: nil)
}

func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioDeviceID? {
    var address = AudioObjectPropertyAddress(mSelector: selector,
                                             mScope: kAudioObjectPropertyScopeGlobal,
                                             mElement: kAudioObjectPropertyElementMain)
    var device = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
    return status == noErr && device != 0 ? device : nil
}

/// Whether any app has the default input device open.
func micRunning() -> Bool {
    guard let device = defaultDevice(kAudioHardwarePropertyDefaultInputDevice) else { return false }
    var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                             mScope: kAudioObjectPropertyScopeGlobal,
                                             mElement: kAudioObjectPropertyElementMain)
    var running = UInt32(0)
    var size = UInt32(MemoryLayout<UInt32>.size)
    return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr && running != 0
}

func isBluetooth(_ device: AudioDeviceID?) -> Bool {
    guard let device = device else { return false }
    var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                             mScope: kAudioObjectPropertyScopeGlobal,
                                             mElement: kAudioObjectPropertyElementMain)
    var transport = UInt32(0)
    var size = UInt32(MemoryLayout<UInt32>.size)
    guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport) == noErr else { return false }
    return transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
}

/// Whether sound goes to, or comes from, a Bluetooth device. When the headset
/// powers off, macOS falls back to the built-in devices and this turns false.
func headsetConnected() -> Bool {
    isBluetooth(defaultDevice(kAudioHardwarePropertyDefaultOutputDevice))
        || isBluetooth(defaultDevice(kAudioHardwarePropertyDefaultInputDevice))
}

// 'vmvc' is the value the system volume slider shows; devices without it fall
// back to the plain volume scalar.
let volumeSelectors: [AudioObjectPropertySelector] = [0x766D_7663, kAudioDevicePropertyVolumeScalar]

func volumeAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector,
                               mScope: kAudioObjectPropertyScopeOutput,
                               mElement: kAudioObjectPropertyElementMain)
}

func outputVolume() -> Float32? {
    guard let device = defaultDevice(kAudioHardwarePropertyDefaultOutputDevice) else { return nil }
    for selector in volumeSelectors {
        var address = volumeAddress(selector)
        var volume = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume) == noErr { return volume }
    }
    return nil
}

func setOutputVolume(_ volume: Float32) {
    guard let device = defaultDevice(kAudioHardwarePropertyDefaultOutputDevice) else { return }
    for selector in volumeSelectors {
        var address = volumeAddress(selector)
        var value = volume
        let size = UInt32(MemoryLayout<Float32>.size)
        if AudioObjectSetPropertyData(device, &address, 0, nil, size, &value) == noErr { return }
    }
}

func now() -> Double { Date().timeIntervalSinceReferenceDate }
func log(_ message: String) { print("\(Date()) \(message)") }
func show(_ volume: Float32) -> String { String(format: "%.2f", volume) }

var dictatingSince: Double?   // nil = standby
var micSince: Double?         // when the mic opened after the start
var micLostSince: Double?     // when the mic began to look closed
var headsetLostSince: Double? // when the headset began to look disconnected
var baseline: Float32?        // the volume to compare against while dictating
var restoreTo: Float32?       // the volume to keep after a stop
var restoreUntil = 0.0

func toStandby() {
    dictatingSince = nil
    micSince = nil
    micLostSince = nil
    headsetLostSince = nil
    baseline = nil
}

func buttonPressed() {
    if dictatingSince == nil {
        // A keyboard's Play/Pause key lands here too; it is not the headset button.
        guard headsetConnected() else {
            log("[SKIP] Play/Pause with no Bluetooth headset")
            return
        }
        log("[START] Play/Pause button")
        dictatingSince = now()
        tellFlow("start-hands-free")
    } else {
        // The button still arrives while dictating when the headset stayed on the
        // music profile, i.e. another microphone is in use.
        log("[STOP] Play/Pause button")
        toStandby()
        tellFlow("stop-hands-free")
    }
}

/// The headset can report its own volume shortly after the first restore and
/// undo it, so the volume is watched for a while after a stop.
func keepRestoring() {
    guard let target = restoreTo else { return }
    if now() > restoreUntil || !micRunning() {
        restoreTo = nil
        return
    }
    if let volume = outputVolume(), abs(volume - target) > 0.005 {
        setOutputVolume(target)
        log("[RESTORE] volume put back again (\(show(volume)) → \(show(target)))")
    }
}

func tick() {
    keepRestoring()
    guard let since = dictatingSince else { return }
    // Powering the headset off sends a last Play/Pause, which starts dictation.
    // That start cannot be told from a button press when it arrives, so it is
    // undone here once the headset is gone.
    if headsetConnected() {
        headsetLostSince = nil
    } else {
        let lost = headsetLostSince ?? now()
        headsetLostSince = lost
        if now() - lost >= headsetLostSeconds {
            log("[CANCEL] headset disconnected")
            toStandby()
            tellFlow("stop-hands-free")
        }
        return
    }
    if micRunning() {
        if micSince == nil {
            micSince = now()
            log("[MIC] microphone opened")
        } else if micLostSince != nil {
            // It only looked closed for a moment; let the volume settle again.
            micLostSince = nil
            micSince = now()
            baseline = nil
        }
    } else if micSince != nil {
        let lost = micLostSince ?? now()
        micLostSince = lost
        if now() - lost >= micLostSeconds {
            log("[STANDBY] microphone closed (dictation was stopped some other way)")
            toStandby()
        }
        return
    } else if now() - since > giveUpSeconds {
        log("[STANDBY] microphone did not open")
        toStandby()
        return
    }
    guard let opened = micSince, now() - opened >= settleSeconds, let volume = outputVolume() else { return }
    guard let base = baseline else {
        baseline = volume
        log("[ARMED] baseline volume \(show(volume)) — a volume button now stops dictation")
        return
    }
    if abs(volume - base) > 0.005 {
        log("[STOP] volume button (\(show(base)) → \(show(volume)))")
        setOutputVolume(base)
        restoreTo = base
        restoreUntil = now() + restoreSeconds
        toStandby()
        tellFlow("stop-hands-free")
    }
}

// stdout is a file under launchd; without this, messages sit in a buffer.
setvbuf(stdout, nil, _IOLBF, 0)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let center = MPRemoteCommandCenter.shared()
let info = MPNowPlayingInfoCenter.default()
for command in [center.playCommand, center.pauseCommand, center.togglePlayPauseCommand] {
    command.isEnabled = true
    command.addTarget { _ in
        buttonPressed()
        info.playbackState = .playing
        return .success
    }
}
info.nowPlayingInfo = [MPMediaItemPropertyTitle: "button-flow"]
info.playbackState = .playing

let timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in tick() }

log("waiting for the headset button" + (dryRun ? " — DRY: Wispr Flow is not called" : ""))
app.run()
