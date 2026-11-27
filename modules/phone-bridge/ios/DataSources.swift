import Contacts
import Foundation

/// Where Phone Bridge takes contacts from. Messages and call history can only come from the
/// gateway: iOS gives apps no access to the iPhone's own Messages or call history.
enum ContactsSource: String {
  case android, iphone, both
}

/// The user's data choices, stored in UserDefaults. `chosen` is false until the user answers
/// the first-connect question; the client syncs no history before that.
enum DataPrefs {
  private static let d = UserDefaults.standard
  private static func key(_ k: String) -> String { "phonebridge.\(k)" }

  static var chosen: Bool { d.string(forKey: key("contactsSource")) != nil }
  static var contactsSource: ContactsSource {
    ContactsSource(rawValue: d.string(forKey: key("contactsSource")) ?? "") ?? .both
  }
  /// Past messages from the gateway. When off, only messages from `smsSince` on are kept.
  static var smsHistory: Bool { d.object(forKey: key("smsHistory")) as? Bool ?? true }
  static var callHistory: Bool { d.object(forKey: key("callHistory")) as? Bool ?? true }
  static var smsSince: Int64 { (d.object(forKey: key("smsSince")) as? NSNumber)?.int64Value ?? 0 }
  static var callSince: Int64 { (d.object(forKey: key("callSince")) as? NSNumber)?.int64Value ?? 0 }
  /// Copy gateway contacts into the iPhone's Contacts app. Off unless the user turns it on.
  static var saveToIphone: Bool { d.object(forKey: key("saveToIphone")) as? Bool ?? false }

  /// Applies a new choice. Returns which history kinds must be fetched again from the start.
  @discardableResult
  static func set(source: ContactsSource, smsHistory: Bool, callHistory: Bool) -> (sms: Bool, calls: Bool) {
    let now = NSNumber(value: Int64(Date().timeIntervalSince1970 * 1000))
    let refetchSms = smsHistory && (!self.smsHistory || !chosen)
    let refetchCalls = callHistory && (!self.callHistory || !chosen)
    if !smsHistory, self.smsHistory || !chosen { d.set(now, forKey: key("smsSince")) }
    if smsHistory { d.removeObject(forKey: key("smsSince")) }
    if !callHistory, self.callHistory || !chosen { d.set(now, forKey: key("callSince")) }
    if callHistory { d.removeObject(forKey: key("callSince")) }
    d.set(source.rawValue, forKey: key("contactsSource"))
    d.set(smsHistory, forKey: key("smsHistory"))
    d.set(callHistory, forKey: key("callHistory"))
    return (refetchSms, refetchCalls)
  }

  static func setSaveToIphone(_ on: Bool) { d.set(on, forKey: key("saveToIphone")) }

  static var dictionary: [String: Any] {
    ["chosen": chosen, "contactsSource": contactsSource.rawValue, "smsHistory": smsHistory,
     "callHistory": callHistory, "saveToIphone": saveToIphone]
  }
}

/// The iPhone's own contacts, read once and refreshed when the Contacts database changes.
final class IphoneContacts {
  private let store = CNContactStore()
  private let queue = DispatchQueue(label: "phonebridge.iphone-contacts", qos: .utility)
  private let lock = NSLock()
  private var cache: [ClientStore.StoredContact] = []
  private var loaded = false
  var onChange: (() -> Void)?

  init() {
    NotificationCenter.default.addObserver(forName: .CNContactStoreDidChange, object: nil, queue: nil) { [weak self] _ in
      self?.reload()
    }
  }

  var authorized: Bool { CNContactStore.authorizationStatus(for: .contacts) == .authorized }

  /// Current contacts. Empty until the first load finishes; `onChange` fires then.
  var all: [ClientStore.StoredContact] {
    lock.lock(); defer { lock.unlock() }
    if !loaded { loaded = true; queue.async { self.load() } }
    return cache
  }

  func reload() { queue.async { self.load() } }

  private func load() {
    guard authorized else { lock.lock(); cache = []; lock.unlock(); return }
    let keys: [CNKeyDescriptor] = [CNContactIdentifierKey as CNKeyDescriptor, CNContactPhoneNumbersKey as CNKeyDescriptor,
                                   CNContactFormatter.descriptorForRequiredKeys(for: .fullName)]
    let request = CNContactFetchRequest(keysToFetch: keys)
    request.sortOrder = .userDefault
    var out: [ClientStore.StoredContact] = []
    try? store.enumerateContacts(with: request) { c, _ in
      guard !c.phoneNumbers.isEmpty else { return }
      let name = CNContactFormatter.string(from: c, style: .fullName) ?? ""
      let phones = c.phoneNumbers.map { p -> [String: String] in
        ["number": p.value.stringValue, "label": CNLabeledValue<NSString>.localizedString(forLabel: p.label ?? "")]
      }
      out.append(.init(id: "ios:\(c.identifier)", displayName: name, phones: phones, photoJpeg: nil))
    }
    lock.lock(); cache = out; lock.unlock()
    onChange?()
  }
}

/// Builds the contact list Phone Bridge shows. A contact is the same person on both phones when
/// any phone number matches (last 10 digits); matching entries become one row, the iPhone's
/// name wins, and numbers missing from it are added from the other copy.
enum ContactMerge {
  struct Row {
    var contact: ClientStore.StoredContact
    var origin: String
  }

  static func merge(iphone: [ClientStore.StoredContact], android: [ClientStore.StoredContact],
                    source: ContactsSource, savedFromAndroid: Set<String>) -> [Row] {
    switch source {
    case .android:
      return dedupe(android.map { Row(contact: $0, origin: "android") })
    case .iphone:
      return dedupe(iphone.map { Row(contact: $0, origin: "iphone") })
    case .both:
      // Contacts we copied from Android into the iPhone are already in the Android list.
      let own = iphone.filter { !savedFromAndroid.contains(String($0.id.dropFirst(4))) }
      return dedupe(own.map { Row(contact: $0, origin: "iphone") } + android.map { Row(contact: $0, origin: "android") })
    }
  }

  private static func dedupe(_ rows: [Row]) -> [Row] {
    var out: [Row] = []
    var indexByKey: [String: Int] = [:]
    for row in rows {
      let keys = row.contact.phones.compactMap { $0["number"] }.map(ClientStore.numberKey).filter { $0.count >= 7 }
      if let i = keys.lazy.compactMap({ indexByKey[$0] }).first {
        var target = out[i]
        let known = Set(target.contact.phones.compactMap { $0["number"] }.map(ClientStore.numberKey))
        for phone in row.contact.phones where !known.contains(ClientStore.numberKey(phone["number"] ?? "")) {
          target.contact.phones.append(phone)
        }
        if target.origin != row.origin { target.origin = "both" }
        if target.contact.displayName.isEmpty { target.contact.displayName = row.contact.displayName }
        out[i] = target
        for k in keys where indexByKey[k] == nil { indexByKey[k] = i }
      } else {
        for k in keys where indexByKey[k] == nil { indexByKey[k] = out.count }
        out.append(row)
      }
    }
    return out
  }
}
