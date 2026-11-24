import Contacts
import Foundation
import Intents
import UserNotifications

/// Local notifications for SMS (with inline reply), the left-behind alert and low battery.
/// SMS notifications use Communication Notifications when the entitlement is present, so they
/// show the sender's contact photo like Messages; otherwise they fall back to standard ones.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
  static let smsCategory = "PB_SMS"
  static let replyAction = "PB_REPLY"

  var onReply: ((_ address: String, _ text: String) -> Void)?
  var onOpenThread: ((_ threadId: String) -> Void)?

  func install() {
    let center = UNUserNotificationCenter.current()
    center.delegate = self
    let reply = UNTextInputNotificationAction(
      identifier: Self.replyAction,
      title: NSLocalizedString("Reply", comment: ""),
      options: [],
      textInputButtonTitle: NSLocalizedString("Send", comment: ""),
      textInputPlaceholder: ""
    )
    center.setNotificationCategories([
      UNNotificationCategory(identifier: Self.smsCategory, actions: [reply], intentIdentifiers: [], options: []),
    ])
  }

  func requestAuthorization(_ done: @escaping (Bool) -> Void) {
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
      done(granted)
    }
  }

  func postSms(threadId: String, address: String, senderName: String?, body: String, messageId: String) {
    let content = UNMutableNotificationContent()
    content.title = senderName ?? address
    content.body = body
    content.sound = UserDefaults.standard.bool(forKey: "phonebridge.smsSoundOff") ? nil : .default
    content.threadIdentifier = threadId
    content.categoryIdentifier = Self.smsCategory
    content.userInfo = ["threadId": threadId, "address": address]
    content.interruptionLevel = .timeSensitive

    let final = communicationContent(content, address: address, senderName: senderName, threadId: threadId, body: body)
    let request = UNNotificationRequest(identifier: "sms-\(messageId)", content: final, trigger: nil)
    UNUserNotificationCenter.current().add(request)
  }

  func postAlert(id: String, title: String, body: String) {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.sound = .default
    content.interruptionLevel = .timeSensitive
    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
  }

  private func communicationContent(_ content: UNMutableNotificationContent, address: String,
                                    senderName: String?, threadId: String, body: String) -> UNNotificationContent {
    let handle = INPersonHandle(value: address, type: .phoneNumber)
    let sender = INPerson(personHandle: handle, nameComponents: nil, displayName: senderName ?? address,
                          image: nil, contactIdentifier: nil, customIdentifier: address)
    let intent = INSendMessageIntent(recipients: nil, outgoingMessageType: .outgoingMessageText, content: body,
                                     speakableGroupName: nil, conversationIdentifier: threadId,
                                     serviceName: nil, sender: sender, attachments: nil)
    let interaction = INInteraction(intent: intent, response: nil)
    interaction.direction = .incoming
    interaction.donate(completion: nil)
    // Throws without the Communication Notifications entitlement; fall back to the plain content.
    return (try? content.updating(from: intent)) ?? content
  }

  // MARK: UNUserNotificationCenterDelegate

  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                              withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
    completionHandler([.banner, .sound, .list])
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                              withCompletionHandler completionHandler: @escaping () -> Void) {
    let info = response.notification.request.content.userInfo
    if response.actionIdentifier == Self.replyAction,
       let text = (response as? UNTextInputNotificationResponse)?.userText,
       let address = info["address"] as? String {
      onReply?(address, text)
    } else if let threadId = info["threadId"] as? String {
      onOpenThread?(threadId)
    }
    completionHandler()
  }
}
