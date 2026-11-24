import Contacts
import Foundation

/// Writes gateway contacts into the iPhone's Contacts. Idempotent: contacts we created are
/// tracked by gateway contact ID and updated in place; numbers that already belong to an
/// iPhone contact are left alone. `removeAll()` deletes only what we created.
final class ContactsSync {
  private let store = CNContactStore()
  private let createdKey = "phonebridge.createdContacts"
  private let log: (String) -> Void

  init(log: @escaping (String) -> Void) { self.log = log }

  var authorized: Bool { CNContactStore.authorizationStatus(for: .contacts) == .authorized }

  func requestAccess(_ done: @escaping (Bool) -> Void) {
    store.requestAccess(for: .contacts) { granted, _ in done(granted) }
  }

  private var created: [String: String] {
    get { UserDefaults.standard.dictionary(forKey: createdKey) as? [String: String] ?? [:] }
    set { UserDefaults.standard.set(newValue, forKey: createdKey) }
  }

  func sync(_ contacts: [ClientStore.StoredContact]) {
    guard authorized else { return }
    var map = created
    let save = CNSaveRequest()
    var added = 0, updated = 0, skipped = 0
    let keys: [CNKeyDescriptor] = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactPhoneNumbersKey,
                                   CNContactImageDataKey] as [CNKeyDescriptor]
    for c in contacts where !c.phones.isEmpty {
      if let identifier = map[c.id],
         let existing = try? store.unifiedContact(withIdentifier: identifier, keysToFetch: keys).mutableCopy() as? CNMutableContact {
        fill(existing, from: c)
        save.update(existing)
        updated += 1
        continue
      }
      if ownedByUser(c, keys: keys) { skipped += 1; continue }
      let new = CNMutableContact()
      fill(new, from: c)
      save.add(new, toContainerWithIdentifier: nil)
      map[c.id] = new.identifier
      added += 1
    }
    do {
      try store.execute(save)
      created = map
      log("contacts: added=\(added) updated=\(updated) skipped=\(skipped)")
    } catch {
      log("contacts: save failed \(error.localizedDescription)")
    }
  }

  func removeAll() -> Int {
    guard authorized else { return 0 }
    let save = CNSaveRequest()
    var count = 0
    for identifier in created.values {
      if let c = try? store.unifiedContact(withIdentifier: identifier, keysToFetch: []).mutableCopy() as? CNMutableContact {
        save.delete(c)
        count += 1
      }
    }
    try? store.execute(save)
    created = [:]
    return count
  }

  /// Display name for a number from the iPhone's own Contacts (used for notifications).
  func name(for number: String) -> String? {
    guard authorized else { return nil }
    let predicate = CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: number))
    let keys = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName)]
    guard let c = try? store.unifiedContacts(matching: predicate, keysToFetch: keys).first else { return nil }
    return CNContactFormatter.string(from: c, style: .fullName)
  }

  private func ownedByUser(_ c: ClientStore.StoredContact, keys: [CNKeyDescriptor]) -> Bool {
    let ours = Set(created.values)
    for phone in c.phones {
      guard let number = phone["number"] else { continue }
      let predicate = CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: number))
      if let matches = try? store.unifiedContacts(matching: predicate, keysToFetch: keys),
         matches.contains(where: { !ours.contains($0.identifier) }) {
        return true
      }
    }
    return false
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
