import CoreBluetooth
import Foundation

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
  var onDisconnect: (() -> Void)?
  private(set) var wantsConnection = false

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
    guard peripheral == nil || peripheral?.state == .disconnected else { return }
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
    log("ble: disconnected")
    channel = nil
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
    p.discoverCharacteristics([BridgeUUIDs.psm, BridgeUUIDs.gatewayId], for: service)
  }

  func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
    guard let id = service.characteristics?.first(where: { $0.uuid == BridgeUUIDs.gatewayId }) else {
      central.cancelPeripheralConnection(p); return
    }
    p.readValue(for: id)
  }

  func peripheral(_ p: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
    guard let value = characteristic.value else { return }
    if characteristic.uuid == BridgeUUIDs.gatewayId {
      if let expected = expectedGatewayId, expected != value {
        log("ble: different gateway, ignoring")
        central.cancelPeripheralConnection(p)
        peripheral = nil
        return
      }
      UserDefaults.standard.set(p.identifier.uuidString, forKey: Self.peripheralKey)
      if let psmChar = characteristic.service?.characteristics?.first(where: { $0.uuid == BridgeUUIDs.psm }) {
        p.readValue(for: psmChar)
      }
    } else if characteristic.uuid == BridgeUUIDs.psm, value.count == 2 {
      let psm = CBL2CAPPSM(UInt16(value[value.startIndex]) << 8 | UInt16(value[value.startIndex + 1]))
      log("ble: opening l2cap psm=\(psm)")
      p.openL2CAPChannel(psm)
    }
  }

  func peripheral(_ p: CBPeripheral, didOpen channel: CBL2CAPChannel?, error: Error?) {
    guard let channel, error == nil else {
      log("ble: l2cap failed \(error?.localizedDescription ?? "")")
      central.cancelPeripheralConnection(p)
      return
    }
    self.channel = channel
    onChannel?(channel.inputStream, channel.outputStream)
  }
}
