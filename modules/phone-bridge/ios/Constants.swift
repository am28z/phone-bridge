import CoreBluetooth
import Foundation

enum BridgeUUIDs {
  /// Must match BridgeUuids in the Android gateway.
  static let service = CBUUID(string: "6B9E0001-5F3A-4D8C-9E21-7A4C2F1B3D50")
  static let psm = CBUUID(string: "6B9E0002-5F3A-4D8C-9E21-7A4C2F1B3D50")
  static let gatewayId = CBUUID(string: "6B9E0003-5F3A-4D8C-9E21-7A4C2F1B3D50")
  /// Notify-only. The gateway pings it after queuing a call or SMS on the L2CAP channel:
  /// iOS wakes a suspended app for GATT notifications, not for L2CAP data.
  static let wake = CBUUID(string: "6B9E0004-5F3A-4D8C-9E21-7A4C2F1B3D50")
  /// Read: u16 big-endian PSM of the audio L2CAP channel (Phase 2 call audio).
  static let audioPsm = CBUUID(string: "6B9E0005-5F3A-4D8C-9E21-7A4C2F1B3D50")
}

enum BridgeDefaults {
  static let centralRestoreId = "io.github.am28z.phonebridge.central"
  /// Development transport port (see TcpLinkServer on Android).
  static let devPort = 47800
}

/// Hex helpers for the 8-byte gateway ID carried in the pairing URI and the GATT characteristic.
extension Data {
  init?(hex: String) {
    var bytes = [UInt8]()
    var chars = Array(hex)
    guard chars.count % 2 == 0 else { return nil }
    while !chars.isEmpty {
      guard let b = UInt8(String(chars.prefix(2)), radix: 16) else { return nil }
      bytes.append(b)
      chars.removeFirst(2)
    }
    self.init(bytes)
  }

  var hex: String { map { String(format: "%02x", $0) }.joined() }
}
