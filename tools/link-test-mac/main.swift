// Phone Bridge link test for macOS.
//
// Holds Bluetooth LE connections from this Mac to the gateway (the Android phone) and to the
// reverse-link probe on the iPhone, and logs every connect and disconnect with a timestamp.
// It tells which phone a link problem follows: a third device that keeps a stable link to one
// phone and not to the other points at the other phone. It opens no L2CAP channel and sends
// no app data.
//
// Usage: linktest <seconds> <log file> [both|note|iphone|scan]
//   note, iphone: connect only to that phone. scan: scan without connecting.
import CoreBluetooth
import Foundation

let gatewayService = CBUUID(string: "6B9E0001-5F3A-4D8C-9E21-7A4C2F1B3D50")
let probeService = CBUUID(string: "6B9E00F0-5F3A-4D8C-9E21-7A4C2F1B3D50")
let notifyCharacteristics = [
  CBUUID(string: "6B9E0004-5F3A-4D8C-9E21-7A4C2F1B3D50"),  // the gateway's wake characteristic
  CBUUID(string: "6B9E00F1-5F3A-4D8C-9E21-7A4C2F1B3D50"),  // the probe's echo characteristic
]
let arguments = Array(CommandLine.arguments.dropFirst())
let duration = Double(arguments.first ?? "600") ?? 600
let logPath = arguments.count > 1 ? arguments[1] : "/dev/stdout"
let mode = arguments.count > 2 ? arguments[2] : "both"
FileManager.default.createFile(atPath: logPath, contents: nil)
let out = FileHandle(forWritingAtPath: logPath) ?? FileHandle.standardOutput

let stamp: DateFormatter = {
  let f = DateFormatter()
  f.dateFormat = "HH:mm:ss.SSS"
  return f
}()

func say(_ line: String) {
  out.seekToEndOfFile()
  out.write("\(stamp.string(from: Date())) \(line)\n".data(using: .utf8)!)
}

final class Holder: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
  let queue = DispatchQueue(label: "link-test")
  var central: CBCentralManager!
  /// "note" or "iphone" once known; a peripheral found through the iPhone's background
  /// advertising carries no service list, so its name is settled after service discovery.
  var names: [UUID: String] = [:]
  var held: [UUID: CBPeripheral] = [:]
  var since: [UUID: Date] = [:]
  var seen = 0

  override init() {
    super.init()
    central = CBCentralManager(delegate: self, queue: queue)
  }

  var wanted: [CBUUID] {
    switch mode {
    case "note": return [gatewayService]
    case "iphone": return [probeService]
    default: return [gatewayService, probeService]
    }
  }

  func scan() {
    central.scanForPeripherals(withServices: wanted, options: [CBCentralManagerScanOptionAllowDuplicatesKey: mode == "scan"])
  }

  func name(_ p: CBPeripheral) -> String { names[p.identifier] ?? "unknown" }

  func centralManagerDidUpdateState(_ c: CBCentralManager) {
    say("state \(c.state.rawValue) (5 = on, 3 = not allowed), mode \(mode)")
    if c.state == .poweredOn { scan() }
  }

  func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
    if mode == "scan" {
      seen += 1
      return
    }
    guard held[p.identifier] == nil else { return }
    let listed = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? [])
      + (advertisementData[CBAdvertisementDataOverflowServiceUUIDsKey] as? [CBUUID] ?? [])
    if listed.contains(probeService) { names[p.identifier] = "iphone" }
    if listed.contains(gatewayService) { names[p.identifier] = "note" }
    // One link per phone: skip another identity of a phone that is already held.
    if let known = names[p.identifier], held.contains(where: { names[$0.key] == known }) { return }
    held[p.identifier] = p
    p.delegate = self
    say("\(name(p)): found rssi=\(rssi), connecting")
    c.connect(p, options: nil)
  }

  func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
    since[p.identifier] = Date()
    say("\(name(p)): CONNECTED")
    p.discoverServices([gatewayService, probeService])
  }

  func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
    say("\(name(p)): connect failed: \(error?.localizedDescription ?? "-")")
    held[p.identifier] = nil
  }

  func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
    let up = since[p.identifier].map { String(format: "%.1f", Date().timeIntervalSince($0)) } ?? "?"
    say("\(name(p)): DISCONNECTED after \(up) s: \(error?.localizedDescription ?? "no error") (code \((error as NSError?)?.code ?? -1))")
    since[p.identifier] = nil
    held[p.identifier] = nil
    scan()
  }

  func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
    let services = p.services ?? []
    if names[p.identifier] == nil {
      names[p.identifier] = services.contains { $0.uuid == probeService } ? "iphone" : "note"
      say("\(name(p)): identified by its services")
      // A second identity of a phone that is already held adds nothing: let it go.
      if held.contains(where: { $0.key != p.identifier && names[$0.key] == names[p.identifier] }) {
        central.cancelPeripheralConnection(p)
        return
      }
    }
    for s in services { p.discoverCharacteristics(nil, for: s) }
  }

  func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
    for ch in s.characteristics ?? [] where notifyCharacteristics.contains(ch.uuid) { p.setNotifyValue(true, for: ch) }
  }

  func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
    say("\(name(p)): subscribed \(ch.isNotifying ? "on" : "off")\(error.map { " (\($0.localizedDescription))" } ?? "")")
  }

  func peripheral(_ p: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
    say("\(name(p)): rssi \(RSSI)\(error.map { " (\($0.localizedDescription))" } ?? "")")
  }

  func tick() {
    queue.async {
      for p in self.held.values where p.state == .connected { p.readRSSI() }
      if mode == "scan" { say("scan: \(self.seen) advertisements so far") }
    }
  }
}

say("start, running \(Int(duration)) s")
let holder = Holder()
let timer = DispatchSource.makeTimerSource(queue: .main)
timer.schedule(deadline: .now() + 30, repeating: 30)
timer.setEventHandler { holder.tick() }
timer.resume()
DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
  say("done")
  exit(0)
}
dispatchMain()
