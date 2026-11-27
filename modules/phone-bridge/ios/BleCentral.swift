import CoreBluetooth
import Foundation
import UIKit

/// Finds the paired gateway, reads its PSM over GATT and opens the L2CAP channel.
/// State restoration lets iOS relaunch the app in the background when the gateway reappears
/// or sends data, which is how calls ring without PushKit.
final class BleCentral: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
  private var central: CBCentralManager!
  private var peripheral: CBPeripheral?
  private var channel: CBL2CAPChannel?
  private let queue: DispatchQueue
  private let log: (String) -> Void

  /// 8-byte ID of the paired gateway; other gateways are ignored.
  var expectedGatewayId: Data?
  var onChannel: ((InputStream, OutputStream) -> Void)?
  /// The audio channel opened; streams for call audio.
  var onAudioChannel: ((InputStream, OutputStream) -> Void)?
  private var audioChannel: CBL2CAPChannel?
  private var controlPsm: CBL2CAPPSM?
  private var audioPsm: CBL2CAPPSM?
  var onDisconnect: (() -> Void)?
  private(set) var wantsConnection = false
  /// Peripherals that answered with another gateway's ID during this run; skipped when seen again.
  private var otherGateways = Set<UUID>()

  private static let peripheralKey = "phonebridge.peripheral"

  init(queue: DispatchQueue, log: @escaping (String) -> Void) {
    self.queue = queue
    self.log = log
    super.init()
    central = CBCentralManager(
      delegate: self,
      queue: queue,
      options: [CBCentralManagerOptionRestoreIdentifierKey: BridgeDefaults.centralRestoreId,
                CBCentralManagerOptionShowPowerAlertKey: true]
    )
  }

  var isPoweredOn: Bool { central.state == .poweredOn }

  func start() {
    wantsConnection = true
    guard central.state == .poweredOn else { return }
    if let p = peripheral {
      if p.state == .connected {
        // Restored by iOS after a background relaunch: the GATT link survived, the L2CAP
        // channel did not. Read the PSM again and reopen the channel.
        if channel == nil {
          p.delegate = self
          p.discoverServices([BridgeUUIDs.service])
        }
        return
      }
      if p.state == .connecting { return }
    }
    if let idString = UserDefaults.standard.string(forKey: Self.peripheralKey),
       let id = UUID(uuidString: idString),
       let known = central.retrievePeripherals(withIdentifiers: [id]).first {
      log("ble: reconnecting to known gateway")
      connect(known)
    }
    // Scanning with a service UUID also works in the background.
    central.scanForPeripherals(withServices: [BridgeUUIDs.service], options: nil)
  }

  func stop() {
    wantsConnection = false
    central.stopScan()
    if let p = peripheral { central.cancelPeripheralConnection(p) }
    peripheral = nil
    channel = nil
    audioChannel = nil
  }

  private func connect(_ p: CBPeripheral) {
    peripheral = p
    p.delegate = self
    central.connect(p, options: [CBConnectPeripheralOptionNotifyOnDisconnectionKey: false])
  }

  // MARK: CBCentralManagerDelegate

  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    log("ble: state \(central.state.rawValue)")
    if central.state == .poweredOn && wantsConnection { start() }
  }

  func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
    wantsConnection = true
    if let restored = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first {
      log("ble: restored peripheral")
      peripheral = restored
      restored.delegate = self
    }
  }

  func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral,
                      advertisementData: [String: Any], rssi RSSI: NSNumber) {
    guard !otherGateways.contains(p.identifier) else { return }
    if let current = peripheral {
      if current.state == .connected { return }
      if current.identifier == p.identifier, current.state == .connecting { return }
      // A pending connect to a remembered identifier can wait forever: the gateway is not bonded,
      // so its rotating private address shows up as a new peripheral. Follow the fresh one.
      if current.state == .connecting { central.cancelPeripheralConnection(current) }
    }
    log("ble: discovered gateway candidate rssi=\(RSSI)")
    connect(p)
  }

  func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
    log("ble: connected, discovering")
    central.stopScan()
    p.discoverServices([BridgeUUIDs.service])
  }

  func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
    log("ble: connect failed \(error?.localizedDescription ?? "")")
    peripheral = nil
    if wantsConnection { start() }
  }

  func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral,
                      timestamp: CFAbsoluteTime, isReconnecting: Bool, error: Error?) {
    // Ignore a stale pending connect we cancelled, or a peripheral that belongs to another gateway.
    guard p.identifier == peripheral?.identifier, !otherGateways.contains(p.identifier) else { return }
    log("ble: disconnected")
    channel = nil
    audioChannel = nil
    onDisconnect?()
    guard wantsConnection else { return }
    // A pending connect never times out and survives backgrounding.
    if !isReconnecting { central.connect(p, options: nil) }
    central.scanForPeripherals(withServices: [BridgeUUIDs.service], options: nil)
  }

  // MARK: CBPeripheralDelegate

  func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
    guard let service = p.services?.first(where: { $0.uuid == BridgeUUIDs.service }) else {
      central.cancelPeripheralConnection(p); return
    }
    p.discoverCharacteristics([BridgeUUIDs.psm, BridgeUUIDs.gatewayId, BridgeUUIDs.wake, BridgeUUIDs.audioPsm], for: service)
  }

  func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
    guard let id = service.characteristics?.first(where: { $0.uuid == BridgeUUIDs.gatewayId }) else {
      central.cancelPeripheralConnection(p); return
    }
    p.readValue(for: id)
  }

  func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
    if characteristic.uuid == BridgeUUIDs.wake {
      log("ble: wake \(characteristic.isNotifying ? "on" : "off")\(error.map { " \($0.localizedDescription)" } ?? "")")
    }
  }

  func peripheral(_ p: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
    if characteristic.uuid == BridgeUUIDs.wake {
      // Being here means iOS woke the app. Keep it running long enough to read the L2CAP data
      // (a call to report, an SMS to show) that the gateway queued just before this ping.
      log("ble: woken by gateway (app \(BleCentral.appStateName()))")
      BleCentral.holdBackgroundTime()
      return
    }
    guard let value = characteristic.value else { return }
    if characteristic.uuid == BridgeUUIDs.gatewayId {
      if let expected = expectedGatewayId, expected != value {
        log("ble: different gateway, ignoring")
        otherGateways.insert(p.identifier)
        central.cancelPeripheralConnection(p)
        peripheral = nil
        if wantsConnection {
          central.scanForPeripherals(withServices: [BridgeUUIDs.service], options: nil)
        }
        return
      }
      UserDefaults.standard.set(p.identifier.uuidString, forKey: Self.peripheralKey)
      if let wake = characteristic.service?.characteristics?.first(where: { $0.uuid == BridgeUUIDs.wake }) {
        p.setNotifyValue(true, for: wake)
      } else {
        log("ble: gateway has no wake characteristic")
      }
      if let audioChar = characteristic.service?.characteristics?.first(where: { $0.uuid == BridgeUUIDs.audioPsm }) {
        p.readValue(for: audioChar)
      }
      if let psmChar = characteristic.service?.characteristics?.first(where: { $0.uuid == BridgeUUIDs.psm }) {
        p.readValue(for: psmChar)
      }
    } else if characteristic.uuid == BridgeUUIDs.audioPsm, value.count == 2 {
      audioPsm = CBL2CAPPSM(UInt16(value[value.startIndex]) << 8 | UInt16(value[value.startIndex + 1]))
    } else if characteristic.uuid == BridgeUUIDs.psm, value.count == 2 {
      let psm = CBL2CAPPSM(UInt16(value[value.startIndex]) << 8 | UInt16(value[value.startIndex + 1]))
      controlPsm = psm
      log("ble: opening l2cap psm=\(psm)")
      p.openL2CAPChannel(psm)
    }
  }

  private static var backgroundTask: UIBackgroundTaskIdentifier = .invalid

  /// Asks iOS for up to ~30 seconds of background time; ends any earlier request first.
  static func holdBackgroundTime() {
    DispatchQueue.main.async {
      let app = UIApplication.shared
      guard app.applicationState != .active else { return }
      if backgroundTask != .invalid { app.endBackgroundTask(backgroundTask) }
      backgroundTask = app.beginBackgroundTask(withName: "phonebridge.wake") {
        app.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
      }
    }
  }

  static func appStateName() -> String {
    let read = { () -> String in
      switch UIApplication.shared.applicationState {
      case .active: return "active"
      case .inactive: return "inactive"
      case .background: return "background"
      @unknown default: return "unknown"
      }
    }
    return Thread.isMainThread ? read() : DispatchQueue.main.sync(execute: read)
  }

  /// Asks for the link's signal strength; the answer is logged.
  func readRssi() {
    if let p = peripheral, p.state == .connected { p.readRSSI() }
  }

  func peripheral(_ p: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
    if error == nil { log("ble: rssi \(RSSI)") }
  }

  /// Forgets a closed audio channel so `openAudioChannel()` can open it again.
  func audioChannelClosed() { audioChannel = nil }

  /// Opens the audio channel once the control session is up. No-op if the gateway has none.
  func openAudioChannel() {
    guard let p = peripheral, p.state == .connected, let psm = audioPsm, audioChannel == nil else { return }
    log("ble: opening audio channel psm=\(psm)")
    p.openL2CAPChannel(psm)
  }

  func peripheral(_ p: CBPeripheral, didOpen channel: CBL2CAPChannel?, error: Error?) {
    // The audio channel is optional: its failure must not tear down the control link.
    let isAudio = channel.map { $0.psm != controlPsm && $0.psm == audioPsm } ?? (controlPsm != nil && self.channel != nil)
    guard let channel, error == nil else {
      log("ble: l2cap failed \(isAudio ? "(audio) " : "")\(error?.localizedDescription ?? "")")
      if !isAudio { central.cancelPeripheralConnection(p) }
      return
    }
    if isAudio {
      audioChannel = channel
      log("ble: audio channel open")
      onAudioChannel?(channel.inputStream, channel.outputStream)
      return
    }
    self.channel = channel
    onChannel?(channel.inputStream, channel.outputStream)
  }
}
