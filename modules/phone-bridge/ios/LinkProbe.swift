import CoreBluetooth
import Darwin
import Foundation

/// Diagnostic: makes this iPhone a Bluetooth LE peripheral so the gateway, or a Mac running
/// `tools/link-test-mac`, can connect to it as the central, the reverse of the normal link.
/// It exists to find which side a link problem follows; it carries no app data.
///
/// Launch the app with `-phonebridge.linkProbe YES` to turn it on. It stays on for two hours,
/// also when iOS relaunches the app in the background, and then turns itself off, so a test
/// cannot leave it running. `-phonebridge.linkProbe NO` turns it off at once.
final class LinkProbe: NSObject, CBPeripheralManagerDelegate {
  static let service = CBUUID(string: "6B9E00F0-5F3A-4D8C-9E21-7A4C2F1B3D50")
  static let echo = CBUUID(string: "6B9E00F1-5F3A-4D8C-9E21-7A4C2F1B3D50")
  private static let argument = "phonebridge.linkProbe"
  private static let untilKey = "phonebridge.linkProbeUntil"
  private static let lifetime: TimeInterval = 2 * 3600

  static var isEnabled: Bool {
    let defaults = UserDefaults.standard
    let now = Date().timeIntervalSince1970
    if defaults.volatileDomain(forName: UserDefaults.argumentDomain)[argument] != nil {
      defaults.set(defaults.bool(forKey: argument) ? now + lifetime : 0, forKey: untilKey)
    }
    return now < defaults.double(forKey: untilKey)
  }

  /// True for a launch with `-phonebridge.centralOff YES`: the app's own central stays idle
  /// and only the probe runs. It holds for that launch only. Use it with the iPhone unlocked
  /// and the app open: an idle central leaves iOS nothing to relaunch the app for, and a
  /// suspended app is not woken by the probe's events.
  static var centralIdleNow: Bool { UserDefaults.standard.bool(forKey: "phonebridge.centralOff") }

  private var manager: CBPeripheralManager!
  private let log: (String) -> Void
  private var writes = 0

  init(queue: DispatchQueue, log: @escaping (String) -> Void) {
    self.log = log
    super.init()
    manager = CBPeripheralManager(delegate: self, queue: queue, options: nil)
  }

  func peripheralManagerDidUpdateState(_ m: CBPeripheralManager) {
    guard m.state == .poweredOn else { log("probe: bluetooth state \(m.state.rawValue)"); return }
    let echo = CBMutableCharacteristic(type: Self.echo, properties: [.writeWithoutResponse, .notify],
                                       value: nil, permissions: [.writeable])
    let service = CBMutableService(type: Self.service, primary: true)
    service.characteristics = [echo]
    m.removeAllServices()
    m.add(service)
  }

  func peripheralManager(_ m: CBPeripheralManager, didAdd service: CBService, error: Error?) {
    if let error { log("probe: service not added (\(error.localizedDescription))"); return }
    m.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [Self.service]])
  }

  func peripheralManagerDidStartAdvertising(_ m: CBPeripheralManager, error: Error?) {
    log("probe: advertising\(error.map { " failed (\($0.localizedDescription))" } ?? "")")
  }

  func peripheralManager(_ m: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
    writes = 0
    log("probe: a central subscribed")
  }

  func peripheralManager(_ m: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
    log("probe: the central is gone (\(writes) writes received)")
  }

  func peripheralManager(_ m: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
    writes += requests.count
    if writes % 60 == 0 { log("probe: \(writes) writes received") }
  }
}

/// Diagnostic: which of the iPhone's Wi-Fi interfaces are active. Wi-Fi and Bluetooth share
/// the 2.4 GHz radio, so this is logged next to link drops while the probe is on. `en0` is
/// the Wi-Fi network, `awdl0` the peer-to-peer radio behind AirDrop and Continuity, `llw0`
/// its low-latency sibling.
enum RadioWatch {
  static func summary() -> String {
    var head: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&head) == 0, let first = head else { return "interfaces unknown" }
    defer { freeifaddrs(head) }
    var running: [String: Bool] = [:]
    var hasAddress: [String: Bool] = [:]
    var cursor: UnsafeMutablePointer<ifaddrs>? = first
    while let entry = cursor {
      let name = String(cString: entry.pointee.ifa_name)
      if ["en0", "awdl0", "llw0"].contains(name) {
        let flags = Int32(entry.pointee.ifa_flags)
        running[name] = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
        if let family = entry.pointee.ifa_addr?.pointee.sa_family, family == UInt8(AF_INET) || family == UInt8(AF_INET6) {
          hasAddress[name] = true
        }
      }
      cursor = entry.pointee.ifa_next
    }
    func state(_ name: String) -> String {
      guard let up = running[name] else { return "absent" }
      return up ? (hasAddress[name] == true ? "active" : "up") : "idle"
    }
    return "wifi \(state("en0")), awdl \(state("awdl0")), llw \(state("llw0"))"
  }
}
