import Contacts
import Foundation

/// Copies gateway contacts into the iPhone's Contacts app when the user turns that on.
/// Idempotent: contacts we created are tracked by gateway contact ID and updated only when they
/// change; a contact whose number already belongs to an iPhone contact is never added twice.
/// `removeAll()` deletes only what we created. Work runs on its own queue so a large address
/// book (tens of thousands of contacts) never blocks calls or messages.
final class ContactsSync {
  private let store = CNContactStore()
  private let queue = DispatchQueue(label: "phonebridge.contacts-sync", qos: .utility)
  private let createdKey = "phonebridge.createdContacts"
  private let fingerprintKey = "phonebridge.createdFingerprints"
  private let log: (String) -> Void
  private static let chunkSize = 200

  init(log: @escaping (String) -> Void) { self.log = log }

  var authorized: Bool { CNContactStore.authorizationStatus(for: .contacts) == .authorized }

  func requestAccess(_ done: @escaping (Bool) -> Void) {
    store.requestAccess(for: .contacts) { granted, _ in done(granted) }
  }

  /// Gateway contact ID to the identifier of the iPhone contact we created for it.
  var created: [String: String] {
    get { UserDefaults.standard.dictionary(forKey: createdKey) as? [String: String] ?? [:] }
    set { UserDefaults.standard.set(newValue, forKey: createdKey) }
  }

  private var fingerprints: [String: String] {
    get { UserDefaults.standard.dictionary(forKey: fingerprintKey) as? [String: String] ?? [:] }
    set { UserDefaults.standard.set(newValue, forKey: fingerprintKey) }
  }

  /// How many contacts `sync` would add. Calls `done` on the sync queue.
  func preview(_ contacts: [ClientStore.StoredContact], done: @escaping (Int) -> Void) {
    queue.async {
      guard self.authorized else { done(0); return }
      let taken = self.iphoneNumberKeys()
      let map = self.created
      done(contacts.filter { c in !c.phones.isEmpty && map[c.id] == nil && !self.isDuplicate(c, of: taken) }.count)
    }
  }

  func sync(_ contacts: [ClientStore.StoredContact], done: ((_ added: Int, _ updated: Int, _ skipped: Int) -> Void)? = nil) {
    queue.async {
      guard self.authorized else { return }
      let taken = self.iphoneNumberKeys()
      var map = self.created
      var prints = self.fingerprints
      var added = 0, updated = 0, skipped = 0
      var save = CNSaveRequest()
      var pending = 0
      var pendingIds: [(String, String, String)] = []

      func flush() {
        guard pending > 0 else { return }
        do {
          try self.store.execute(save)
          for (gatewayId, identifier, print) in pendingIds { map[gatewayId] = identifier; prints[gatewayId] = print }
          self.created = map
          self.fingerprints = prints
        } catch {
          self.log("contacts: save failed \(error.localizedDescription)")
        }
        save = CNSaveRequest()
        pending = 0
        pendingIds = []
      }

      let keys: [CNKeyDescriptor] = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactPhoneNumbersKey,
                                     CNContactImageDataKey] as [CNKeyDescriptor]
      for c in contacts where !c.phones.isEmpty {
        let print = Self.fingerprint(c)
        if let identifier = map[c.id] {
          if prints[c.id] == print { continue }
          guard let existing = try? self.store.unifiedContact(withIdentifier: identifier, keysToFetch: keys)
            .mutableCopy() as? CNMutableContact else { continue }
          self.fill(existing, from: c)
          save.update(existing)
          pendingIds.append((c.id, identifier, print))
          updated += 1
        } else if self.isDuplicate(c, of: taken) {
          skipped += 1
          continue
        } else {
          let new = CNMutableContact()
          self.fill(new, from: c)
          save.add(new, toContainerWithIdentifier: nil)
          pendingIds.append((c.id, new.identifier, print))
          added += 1
        }
        pending += 1
        if pending >= Self.chunkSize { flush() }
      }
      flush()
      self.log("contacts: added=\(added) updated=\(updated) skipped=\(skipped)")
      done?(added, updated, skipped)
    }
  }

  /// Deletes every contact we created. Calls `done` with the count on the sync queue.
  func removeAll(done: @escaping (Int) -> Void) {
    queue.async {
      guard self.authorized else { done(0); return }
      var count = 0
      var save = CNSaveRequest()
      var pending = 0
      for identifier in self.created.values {
        guard let c = try? self.store.unifiedContact(withIdentifier: identifier, keysToFetch: [])
          .mutableCopy() as? CNMutableContact else { continue }
        save.delete(c)
        count += 1
        pending += 1
        if pending >= Self.chunkSize {
          try? self.store.execute(save)
          save = CNSaveRequest()
          pending = 0
        }
      }
      if pending > 0 { try? self.store.execute(save) }
      self.created = [:]
      self.fingerprints = [:]
      self.log("contacts: removed=\(count)")
      done(count)
    }
  }

  /// Display name for a number from the iPhone's own Contacts (used for notifications).
  func name(for number: String) -> String? {
    guard authorized else { return nil }
    let predicate = CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: number))
    let keys = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName)]
    guard let c = try? store.unifiedContacts(matching: predicate, keysToFetch: keys).first else { return nil }
    return CNContactFormatter.string(from: c, style: .fullName)
  }

  /// Number keys of every iPhone contact we did not create, read in one pass.
  private func iphoneNumberKeys() -> Set<String> {
    let ours = Set(created.values)
    var keys = Set<String>()
    let request = CNContactFetchRequest(keysToFetch: [CNContactIdentifierKey, CNContactPhoneNumbersKey] as [CNKeyDescriptor])
    try? store.enumerateContacts(with: request) { c, _ in
      guard !ours.contains(c.identifier) else { return }
      for p in c.phoneNumbers { keys.insert(ClientStore.numberKey(p.value.stringValue)) }
    }
    return keys
  }

  private func isDuplicate(_ c: ClientStore.StoredContact, of taken: Set<String>) -> Bool {
    c.phones.contains { taken.contains(ClientStore.numberKey($0["number"] ?? "")) }
  }

  private static func fingerprint(_ c: ClientStore.StoredContact) -> String {
    let numbers = c.phones.compactMap { $0["number"] }.sorted().joined(separator: ",")
    return "\(c.displayName)|\(numbers)|\(c.photoJpeg?.count ?? 0)"
  }

  private func fill(_ contact: CNMutableContact, from c: ClientStore.StoredContact) {
    let parts = c.displayName.split(separator: " ", maxSplits: 1).map(String.init)
    contact.givenName = parts.first ?? c.displayName
    contact.familyName = parts.count > 1 ? parts[1] : ""
    contact.phoneNumbers = c.phones.compactMap { p in
      guard let number = p["number"] else { return nil }
      return CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: number))
    }
    if let photo = c.photoJpeg { contact.imageData = photo }
  }
}
