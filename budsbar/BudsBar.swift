// BudsBar: a small menu bar app for Samsung Galaxy Buds (made for the Buds3 Pro).
// Shows left / right / case battery and switches noise control: Off, Ambient, Adaptive, ANC.
//
// How it talks to the Buds: it opens Samsung's private Bluetooth serial channel (RFCOMM)
// and exchanges small framed messages. The message format comes from the open-source
// GalaxyBudsClient project's reverse-engineering notes:
//   [0xFD][size: 2 bytes, little-endian][message id][payload...][CRC-16: 2 bytes LE][0xDD]
//   size = 1 (id) + payload length + 2 (CRC); CRC-16/XMODEM over id + payload.
//
// Build with build.sh. A log of what happens is kept in ~/Library/Logs/BudsBar.log

import AppKit
import IOBluetooth
import CoreBluetooth
import CoreAudio

// MARK: - Protocol constants

let serviceUUID: [UInt8] = [0x2e, 0x73, 0xa4, 0xad, 0x33, 0x2d, 0x41, 0xfc,
                            0x90, 0xe2, 0x16, 0xbe, 0xf0, 0x65, 0x23, 0xf2] // Buds2 and newer
let startOfMessage: UInt8 = 0xFD
let endOfMessage: UInt8 = 0xDD

enum MsgId: UInt8 {
    case statusUpdated = 96          // battery changes
    case extendedStatusUpdated = 97  // full status, sent right after connecting
    case noiseControlsUpdate = 119   // the Buds report a new noise mode
    case noiseControls = 120         // we set the noise mode
    case setNoiseControlWithOneEarbud = 111 // allow ANC / ambient with only one earbud in
    case managerInfo = 136           // we tell the Buds who we are
}

enum NoiseMode: UInt8, CaseIterable {
    case off = 0, anc = 1, ambient = 2, adaptive = 3
    var title: String {
        switch self {
        case .off: return "Off"
        case .ambient: return "Ambient sound"
        case .adaptive: return "Adaptive"
        case .anc: return "Active noise canceling"
        }
    }
    var symbol: String {
        switch self {
        case .off: return "person.crop.circle"
        case .ambient: return "ear"
        case .adaptive: return "waveform"
        case .anc: return "person.crop.circle.badge.minus"
        }
    }
    // Same order as the Galaxy Wearable app
    static let menuOrder: [NoiseMode] = [.off, .ambient, .adaptive, .anc]
}

// MARK: - Log

let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/BudsBar.log")
let logQueue = DispatchQueue(label: "budsbar.log")

func log(_ text: String) {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    let line = "\(f.string(from: Date())) \(text)\n"
    logQueue.async {
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile()
            h.write(line.data(using: .utf8)!)
            try? h.close()
        } else {
            try? line.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }
}

func hex(_ bytes: [UInt8], max: Int = 64) -> String {
    let shown = bytes.prefix(max).map { String(format: "%02X", $0) }.joined(separator: " ")
    return bytes.count > max ? shown + " ..." : shown
}

func placeText(_ v: UInt8?) -> String {
    switch v ?? 0 {
    case 1: return "in ear"
    case 2: return "out of ear"
    case 3, 4: return "in case"
    default: return "not connected"
    }
}

/// Name of the Mac's current sound output device (e.g. "Sayem's Buds3 Pro"), or nil
func currentOutputName() -> String? {
    var devID = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                          mScope: kAudioObjectPropertyScopeGlobal,
                                          mElement: kAudioObjectPropertyElementMain)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devID) == noErr else { return nil }
    var nameRef: Unmanaged<CFString>?
    size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    addr.mSelector = kAudioObjectPropertyName
    guard AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, &nameRef) == noErr,
          let name = nameRef?.takeRetainedValue() else { return nil }
    return name as String
}

// MARK: - Message framing

func crc16(_ data: [UInt8]) -> UInt16 {
    var crc: UInt16 = 0
    for byte in data {
        crc ^= UInt16(byte) << 8
        for _ in 0..<8 {
            crc = (crc & 0x8000) != 0 ? (crc << 1) ^ 0x1021 : crc << 1
        }
    }
    return crc
}

func encodeMessage(_ id: MsgId, _ payload: [UInt8]) -> [UInt8] {
    let size = UInt16(1 + payload.count + 2)
    let body = [id.rawValue] + payload
    let crc = crc16(body)
    return [startOfMessage, UInt8(size & 0xFF), UInt8(size >> 8)] + body
        + [UInt8(crc & 0xFF), UInt8(crc >> 8), endOfMessage]
}

// MARK: - Bluetooth connection

final class BudsConnection: NSObject, IOBluetoothRFCOMMChannelDelegate {
    var device: IOBluetoothDevice?
    var channel: IOBluetoothRFCOMMChannel?
    var connecting = false
    var buffer: [UInt8] = []
    var sdpDone = false
    var sentManagerInfo = false

    // Called on the main thread whenever something changes
    var onUpdate: (() -> Void)?

    // What the Buds have told us
    var batteryL: Int?
    var batteryR: Int?
    var batteryCase: Int?
    var chargingL = false, chargingR = false, chargingCase = false
    var mode: NoiseMode?
    var placeL: UInt8?, placeR: UInt8?  // 1 in ear, 2 out of ear, 3 in case, 4 case closed
    var oneEarbudAllowed: Bool?
    var lastError: String?

    var isOpen: Bool { channel?.isOpen() ?? false }

    /// Every paired Bluetooth device with "Buds" in its name
    static func pairedBuds() -> [IOBluetoothDevice] {
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        return paired.filter { ($0.name ?? "").localizedCaseInsensitiveContains("buds") }
    }

    /// The first paired Buds that macOS says are connected right now (not always reliable)
    static func findConnectedBuds() -> IOBluetoothDevice? {
        return pairedBuds().first { $0.isConnected() }
    }

    func connect(to dev: IOBluetoothDevice) {
        guard !connecting, channel == nil else { return }
        connecting = true
        device = dev
        lastError = nil
        log("Connecting to \(dev.name ?? "?") (\(dev.addressString ?? "?"))")
        DispatchQueue.global().async { self.connectBlocking(dev) }
    }

    private func connectBlocking(_ dev: IOBluetoothDevice) {
        defer { DispatchQueue.main.async { self.connecting = false; self.onUpdate?() } }

        if !dev.isConnected() {
            let r = dev.openConnection()
            if r != kIOReturnSuccess { fail("Couldn't open the Bluetooth connection (\(r))"); return }
        }

        // Find which RFCOMM channel the Buds use for Samsung's service
        sdpDone = false
        let q = dev.performSDPQuery(self)
        if q == kIOReturnSuccess {
            var waited = 0
            while !sdpDone && waited < 30 { Thread.sleep(forTimeInterval: 0.1); waited += 1 }
        }
        var uuidBytes = serviceUUID
        let uuid = IOBluetoothSDPUUID(bytes: &uuidBytes, length: 16)
        let foundRecord: IOBluetoothSDPServiceRecord? = dev.getServiceRecord(for: uuid)
        guard let record = foundRecord else {
            fail("The Buds don't offer Samsung's control service. Are these Buds2 or newer?")
            return
        }
        var channelID: BluetoothRFCOMMChannelID = 0
        guard record.getRFCOMMChannelID(&channelID) == kIOReturnSuccess else {
            fail("Couldn't find the control channel number")
            return
        }
        log("Control service found on RFCOMM channel \(channelID)")

        var ch: IOBluetoothRFCOMMChannel? = nil
        let r = dev.openRFCOMMChannelSync(&ch, withChannelID: channelID, delegate: self)
        // macOS often reports an error even when the channel opens, so wait and check
        var waited = 0
        while !(ch?.isOpen() ?? false) && waited < 20 { Thread.sleep(forTimeInterval: 0.1); waited += 1 }
        guard let opened = ch, opened.isOpen() else {
            fail("Couldn't open the control channel (\(r)). Try again, or turn the Buds' Bluetooth off and on.")
            return
        }
        DispatchQueue.main.async {
            self.channel = opened
            self.buffer = []
            self.sentManagerInfo = false
            UserDefaults.standard.set(dev.addressString, forKey: "lastBudsAddress")
            log("Connected (remembering \(dev.addressString ?? "?") for next time)")
            self.onUpdate?()
        }
    }

    private func fail(_ message: String) {
        log("FAILED: " + message)
        DispatchQueue.main.async { self.lastError = message }
    }

    @objc func sdpQueryComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        sdpDone = true
    }

    func disconnect() {
        channel?.setDelegate(nil)
        channel?.close()
        resetState()
    }

    private func resetState() {
        channel = nil
        batteryL = nil; batteryR = nil; batteryCase = nil
        mode = nil
        buffer = []
        onUpdate?()
    }

    // MARK: Sending

    func send(_ id: MsgId, _ payload: [UInt8]) {
        guard let ch = channel, ch.isOpen() else { log("Not connected, can't send \(id)"); return }
        var bytes = encodeMessage(id, payload)
        log("Send \(id) [\(hex(bytes))]")
        let r = bytes.withUnsafeMutableBytes { ptr in
            ch.writeSync(ptr.baseAddress, length: UInt16(ptr.count))
        }
        if r != kIOReturnSuccess { log("Send failed (\(r))") }
    }

    func setOneEarbud(_ on: Bool) {
        send(.setNoiseControlWithOneEarbud, [on ? 1 : 0])
        oneEarbudAllowed = on
        onUpdate?()
    }

    func setMode(_ m: NoiseMode) {
        send(.noiseControls, [m.rawValue])
        mode = m // the Buds normally confirm with a noise-controls update
        onUpdate?()
    }

    // MARK: Receiving

    func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        let chunk = Array(UnsafeBufferPointer(start: dataPointer.assumingMemoryBound(to: UInt8.self), count: dataLength))
        DispatchQueue.main.async {
            self.buffer += chunk
            self.parseBuffer()
        }
    }

    func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        DispatchQueue.main.async {
            log("Channel closed")
            self.resetState()
        }
    }

    private func parseBuffer() {
        while true {
            // skip anything before a start byte
            if let start = buffer.firstIndex(of: startOfMessage), start > 0 { buffer.removeFirst(start) }
            guard buffer.first == startOfMessage, buffer.count >= 4 else { return }
            let header = UInt16(buffer[1]) | (UInt16(buffer[2]) << 8)
            let size = Int(header & 0x3FF)
            let total = 1 + 2 + size + 1
            guard size >= 3 else { buffer.removeFirst(); continue }
            guard buffer.count >= total else { return } // wait for the rest
            let frame = Array(buffer[0..<total])
            guard frame[total - 1] == endOfMessage else { buffer.removeFirst(); continue }
            buffer.removeFirst(total)

            let id = frame[3]
            let payload = Array(frame[4..<(total - 3)])
            let crc = UInt16(frame[total - 3]) | (UInt16(frame[total - 2]) << 8)
            if crc16([id] + payload) != crc {
                log("Bad checksum on message \(id), ignored")
                continue
            }
            handle(id: id, payload: payload)
        }
    }

    private func handle(id: UInt8, payload p: [UInt8]) {
        switch MsgId(rawValue: id) {
        case .extendedStatusUpdated:
            log("Got full status (\(p.count) bytes) [\(hex(p, max: 24))]")
            if p.count > 3 { batteryL = Int(p[2]); batteryR = Int(p[3]) }
            if p.count > 6 { placeL = p[6] >> 4; placeR = p[6] & 0x0F }
            if p.count > 7 { batteryCase = Int(p[7]) }
            if p.count > 12 { mode = NoiseMode(rawValue: p[12]) }
            if p.count > 28 { oneEarbudAllowed = p[28] == 1 }
            log("Status: mode \(mode?.title ?? "?"), left \(placeText(placeL)), right \(placeText(placeR)), one-earbud noise control \(oneEarbudAllowed == true ? "on" : "off")")
            if !sentManagerInfo {
                sentManagerInfo = true
                send(.managerInfo, [1, 1, 34]) // "I'm a Samsung manager app"
            }
        case .statusUpdated:
            log("Got battery update [\(hex(p))]")
            if p.count > 2 { batteryL = Int(p[1]); batteryR = Int(p[2]) }
            if p.count > 5 { placeL = p[5] >> 4; placeR = p[5] & 0x0F }
            if p.count > 6 { batteryCase = Int(p[6]) }
            if p.count > 7 {
                chargingL = (p[7] & 16) != 0
                chargingR = (p[7] & 4) != 0
                chargingCase = (p[7] & 1) != 0
            }
        case .noiseControlsUpdate:
            if let first = p.first {
                mode = NoiseMode(rawValue: first)
                log("Buds switched noise control to \(mode?.title ?? "unknown (\(first))")")
            }
        default:
            log("Got message \(id) [\(hex(p, max: 24))]")
        }
        onUpdate?()
    }
}

// MARK: - Menu bar app

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let buds = BudsConnection()
    var timer: Timer?
    var permissionAsker: CBCentralManager?

    func applicationDidFinishLaunching(_ notification: Notification) {
        try? "".write(to: logURL, atomically: true, encoding: .utf8) // fresh log each launch
        log("BudsBar started")
        // Creating a Bluetooth manager makes macOS show its "allow Bluetooth" prompt if it hasn't yet
        permissionAsker = CBCentralManager(delegate: nil, queue: nil)
        statusItem.button?.imagePosition = .imageLeft
        buds.onUpdate = { [weak self] in self?.refresh() }
        refresh()
        // Look for the Buds every 3 seconds; connect as soon as they're connected to the Mac
        connectNote = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(deviceConnected(_:device:)))
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.tick() }
        tick()
    }

    var lastSeen = ""
    var connectNote: IOBluetoothUserNotification?
    var lastAutoTry = Date.distantPast
    var lastOutput = ""

    /// The Buds entry that worked last time, if it's still paired
    func rememberedBuds() -> IOBluetoothDevice? {
        guard let addr = UserDefaults.standard.string(forKey: "lastBudsAddress") else { return nil }
        return BudsConnection.pairedBuds().first { $0.addressString == addr }
    }

    /// macOS calls this whenever any Bluetooth device connects
    @objc func deviceConnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        log("macOS says \(device.name ?? "?") (\(device.addressString ?? "?")) just connected")
        // Nothing else to do here: the next check (every 3 seconds) connects if the Mac
        // is now playing sound through the Buds.
    }

    func tick() {
        // Log what Bluetooth devices BudsBar can see, whenever that changes
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        let seen = paired.map { "\($0.name ?? "?") \($0.addressString ?? "?") [\($0.isConnected() ? "connected" : "not connected")]" }.joined(separator: ", ")
        let summary = "Bluetooth permission: \(bluetoothPermissionText()). Paired devices BudsBar can see (\(paired.count)): " + (seen.isEmpty ? "none" : seen)
        if summary != lastSeen {
            lastSeen = summary
            log(summary)
        }

        if buds.channel != nil && !buds.isOpen { buds.disconnect() }
        // Only take control when the Mac itself is playing sound through the Buds.
        // If they're with your phone, BudsBar leaves them alone.
        let output = currentOutputName() ?? ""
        let macUsesBuds = output.localizedCaseInsensitiveContains("buds")
        if output != lastOutput {
            lastOutput = output
            log("Mac sound output is now: \(output.isEmpty ? "unknown" : output)")
        }
        if macUsesBuds && buds.channel == nil && !buds.connecting
            && Date().timeIntervalSince(lastAutoTry) > 15 {
            // the Buds entry whose name matches the sound output, else the one that worked before
            let match = BudsConnection.pairedBuds().first { ($0.name ?? "") == output && $0.addressString == UserDefaults.standard.string(forKey: "lastBudsAddress") }
                ?? rememberedBuds()
                ?? BudsConnection.pairedBuds().first { ($0.name ?? "") == output }
            if let dev = match {
                lastAutoTry = Date()
                buds.connect(to: dev)
            }
        }
        refresh()
    }

    func bluetoothPermissionText() -> String {
        switch CBManager.authorization {
        case .allowedAlways: return "allowed"
        case .denied: return "DENIED"
        case .restricted: return "restricted"
        case .notDetermined: return "not asked yet"
        @unknown default: return "unknown"
        }
    }

    func pct(_ v: Int?) -> String {
        guard let v = v, v <= 100 else { return "--" }
        return "\(v)%"
    }

    func refresh() {
        let image = NSImage(systemSymbolName: "earbuds", accessibilityDescription: "Buds")
            ?? NSImage(systemSymbolName: "headphones", accessibilityDescription: "Buds")
        image?.isTemplate = true
        statusItem.button?.image = image
        if buds.isOpen, let l = buds.batteryL, let r = buds.batteryR {
            statusItem.button?.title = " \(min(l, r))%"
        } else {
            statusItem.button?.title = ""
        }
        statusItem.button?.appearsDisabled = !buds.isOpen
        statusItem.menu = buildMenu()
    }

    func label(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let name = buds.device?.name ?? BudsConnection.findConnectedBuds()?.name ?? "Galaxy Buds"

        if buds.isOpen {
            menu.addItem(label(name + "  -  connected"))
            let bolt = "\u{26A1}"
            menu.addItem(label("Left \(pct(buds.batteryL))\(buds.chargingL ? bolt : "")     Right \(pct(buds.batteryR))\(buds.chargingR ? bolt : "")     Case \(pct(buds.batteryCase))\(buds.chargingCase ? bolt : "")"))
            menu.addItem(label("Left: \(placeText(buds.placeL))     Right: \(placeText(buds.placeR))"))
            menu.addItem(.separator())
            menu.addItem(label("Noise control"))
            for m in NoiseMode.menuOrder {
                let item = NSMenuItem(title: m.title, action: #selector(pickMode(_:)), keyEquivalent: "")
                item.target = self
                item.tag = Int(m.rawValue)
                item.image = NSImage(systemSymbolName: m.symbol, accessibilityDescription: m.title)
                item.state = (buds.mode == m) ? .on : .off
                menu.addItem(item)
            }
            let one = NSMenuItem(title: "Noise Control with One Earbud", action: #selector(toggleOneEarbud), keyEquivalent: "")
            one.target = self
            one.state = (buds.oneEarbudAllowed == true) ? .on : .off
            one.toolTip = "Lets ANC and Ambient sound work when only one earbud is in your ear"
            menu.addItem(one)
        } else if buds.connecting {
            menu.addItem(label("Connecting to \(name)..."))
        } else if !BudsConnection.pairedBuds().isEmpty && CBManager.authorization == .allowedAlways {
            menu.addItem(label("Not connected to your Buds yet"))
            if let e = buds.lastError { menu.addItem(label(e)) }
            menu.addItem(.separator())
            for dev in BudsConnection.pairedBuds() {
                let item = NSMenuItem(title: "Connect to \(dev.name ?? "Buds")  (\(dev.addressString ?? "?"))", action: #selector(connectTo(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = dev
                menu.addItem(item)
            }
        } else if BudsConnection.findConnectedBuds() == nil {
            menu.addItem(label("No Galaxy Buds connected"))
            if CBManager.authorization != .allowedAlways {
                menu.addItem(label("BudsBar doesn't have Bluetooth permission yet"))
                let fix = NSMenuItem(title: "Open Bluetooth Privacy Settings...", action: #selector(openPrivacy), keyEquivalent: "")
                fix.target = self
                menu.addItem(fix)
            } else {
                menu.addItem(label("Connect them in Bluetooth settings first"))
            }
        } else {
            menu.addItem(label("\(name) found, not controlled yet"))
            if let e = buds.lastError { menu.addItem(label(e)) }
        }

        menu.addItem(.separator())
        let reconnect = NSMenuItem(title: "Reconnect", action: #selector(reconnect), keyEquivalent: "r")
        reconnect.target = self
        menu.addItem(reconnect)
        let showLog = NSMenuItem(title: "Show Log", action: #selector(openLog), keyEquivalent: "l")
        showLog.target = self
        menu.addItem(showLog)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit BudsBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        return menu
    }

    @objc func pickMode(_ sender: NSMenuItem) {
        guard let m = NoiseMode(rawValue: UInt8(sender.tag)) else { return }
        log("You picked \(m.title)")
        buds.setMode(m)
    }

    @objc func toggleOneEarbud() {
        let on = !(buds.oneEarbudAllowed ?? false)
        log("You turned noise control with one earbud \(on ? "on" : "off")")
        buds.setOneEarbud(on)
    }

    @objc func connectTo(_ sender: NSMenuItem) {
        guard let dev = sender.representedObject as? IOBluetoothDevice else { return }
        log("You asked to connect to \(dev.addressString ?? "?")")
        buds.disconnect()
        buds.connect(to: dev)
        refresh()
    }

    @objc func reconnect() {
        log("Reconnect requested")
        buds.disconnect()
        tick()
    }

    @objc func openPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func openLog() {
        NSWorkspace.shared.open(logURL)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
app.run()
