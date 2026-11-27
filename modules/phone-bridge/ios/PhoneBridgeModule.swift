import ExpoModulesCore

/// iOS client module. JS sends commands and receives events; the transport, crypto, CallKit,
/// Contacts and notifications stay native.
public class PhoneBridgeModule: Module {
  private var client: BridgeClient { BridgeClient.shared }

  public func definition() -> ModuleDefinition {
    Name("PhoneBridge")

    Events("onState", "onChanged", "onLog")

    OnStartObserving {
      self.client.emit = { [weak self] name, payload in
        switch name {
        case "state": self?.sendEvent("onState", payload)
        case "changed": self?.sendEvent("onChanged", payload)
        default: self?.sendEvent("onLog", payload)
        }
      }
    }

    OnStopObserving {
      self.client.emit = nil
    }

    Function("role") { "client" }

    AsyncFunction("getSnapshot") { () -> [String: Any] in
      self.client.queue.sync { self.client.snapshot() }
    }

    AsyncFunction("getLogs") { () -> [String] in
      self.client.queue.sync { self.client.logs }
    }

    AsyncFunction("pair") { (uri: String) in
      try self.client.queue.sync { try self.client.pair(uri: uri) }
    }

    Function("unpair") { self.client.queue.async { self.client.unpair() } }

    Function("setDevHost") { (host: String?) in
      self.client.queue.async { self.client.setDevHost(host) }
    }

    Function("sendSms") { (address: String, body: String, simSlot: Int?) in
      self.client.queue.async { self.client.sendSms(address: address, body: body, simSlot: simSlot.map(Int32.init)) }
    }

    Function("markThreadRead") { (threadId: String) in
      self.client.queue.async { self.client.markRead(threadId: threadId) }
    }

    Function("deleteThread") { (threadId: String) in
      self.client.queue.async { self.client.deleteThread(threadId) }
    }

    Function("dial") { (number: String) in self.client.dial(number) }
    Function("endCall") { self.client.queue.async { self.client.calls.endCurrent() } }
    Function("setMuted") { (muted: Bool) in self.client.queue.async { self.client.calls.setMuted(muted) } }
    Function("setSpeaker") { (on: Bool) in self.client.queue.async { self.client.calls.setSpeaker(on) } }
    Function("playDtmf") { (digits: String) in self.client.queue.async { self.client.calls.playDtmf(digits) } }
    Function("setHotspot") { (on: Bool) in self.client.queue.async { self.client.setHotspot(on) } }
    Function("ringGateway") { (start: Bool) in self.client.queue.async { self.client.ringGateway(start) } }
    Function("syncAll") { self.client.queue.async { self.client.syncAll() } }

    AsyncFunction("requestPermissions") { (promise: Promise) in
      self.client.notifier.requestAuthorization { notifications in
        self.client.contacts.requestAccess { contacts in
          promise.resolve(["notifications": notifications, "contacts": contacts])
        }
      }
    }

    Function("setPref") { (key: String, value: Bool) in
      UserDefaults.standard.set(value, forKey: "phonebridge.\(key)")
    }

    Function("getPrefs") { () -> [String: Bool] in
      let d = UserDefaults.standard
      func flag(_ key: String, _ fallback: Bool) -> Bool { d.object(forKey: "phonebridge.\(key)") as? Bool ?? fallback }
      return [
        "leftBehindAlert": flag("leftBehind", true),
        "lowBatteryAlert": flag("lowBattery", true),
        "messageSound": !flag("smsSoundOff", false),
        "audioTestTone": flag("audioTestTone", true),
      ]
    }

    AsyncFunction("removeSyncedContacts") { (promise: Promise) in
      self.client.contacts.removeAll { count in
        self.client.iphoneContacts.reload()
        promise.resolve(count)
      }
    }

    /// Opens the system "New Contact" editor filled in with a name and numbers. Resolves
    /// true when the user saved the contact.
    AsyncFunction("createContact") { (name: String, phones: [[String: String]], promise: Promise) in
      ContactEditor.presentNew(name: name, phones: phones) { saved in
        if saved { self.client.iphoneContacts.reload() }
        promise.resolve(saved)
      }
    }.runOnQueue(.main)

    /// source: "android" | "iphone" | "both".
    Function("setDataSources") { (source: String, smsHistory: Bool, callHistory: Bool) in
      let s = ContactsSource(rawValue: source) ?? .both
      self.client.queue.async { self.client.setDataSources(source: s, smsHistory: smsHistory, callHistory: callHistory) }
    }

    Function("setSaveToIphone") { (on: Bool) in
      self.client.queue.async { self.client.setSaveToIphone(on) }
    }

    /// How many gateway contacts saving to the iPhone's Contacts would add.
    AsyncFunction("previewSaveToIphone") { (promise: Promise) in
      self.client.queue.async {
        self.client.contacts.preview(self.client.store.data.contacts) { promise.resolve($0) }
      }
    }
  }
}
