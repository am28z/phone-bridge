import Contacts
import ContactsUI
import UIKit

/// Presents the system "New Contact" editor (`CNContactViewController(forNewContact:)`) filled
/// in with a name and phone numbers, so a contact known only from the Android phone can be
/// saved on this iPhone with the real Contacts UI.
///
/// The contact card itself is drawn by the app (`src/app/contact.tsx`): the system card's call
/// and message buttons cannot be intercepted, and they would use the iPhone's own cellular
/// line and the Messages app instead of the gateway.
final class ContactEditor: NSObject, CNContactViewControllerDelegate {
  /// Keeps the delegate alive while the editor is on screen.
  private static var current: ContactEditor?
  private let done: (Bool) -> Void

  private init(done: @escaping (Bool) -> Void) { self.done = done }

  /// Must run on the main thread. `done(true)` when the user saved the contact.
  static func presentNew(name: String, phones: [[String: String]], done: @escaping (Bool) -> Void) {
    guard let presenter = topViewController() else { done(false); return }
    let contact = CNMutableContact()
    let parts = name.split(separator: " ", maxSplits: 1).map(String.init)
    contact.givenName = parts.first ?? name
    contact.familyName = parts.count > 1 ? parts[1] : ""
    contact.phoneNumbers = phones.compactMap { phone in
      guard let number = phone["number"], !number.isEmpty else { return nil }
      return CNLabeledValue(label: systemLabel(phone["label"]), value: CNPhoneNumber(stringValue: number))
    }
    let editor = CNContactViewController(forNewContact: contact)
    editor.contactStore = CNContactStore()
    let holder = ContactEditor(done: done)
    editor.delegate = holder
    current = holder
    presenter.present(UINavigationController(rootViewController: editor), animated: true)
  }

  func contactViewController(_ viewController: CNContactViewController, didCompleteWith contact: CNContact?) {
    viewController.navigationController?.dismiss(animated: true) {
      ContactEditor.current = nil
      self.done(contact != nil)
    }
  }

  private static func systemLabel(_ label: String?) -> String {
    switch (label ?? "").lowercased() {
    case "home": return CNLabelHome
    case "work": return CNLabelWork
    case "main": return CNLabelPhoneNumberMain
    case "other": return CNLabelOther
    default: return CNLabelPhoneNumberMobile
    }
  }

  private static func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.flatMap(\.windows).first
    var top = window?.rootViewController
    while let presented = top?.presentedViewController { top = presented }
    return top
  }
}
