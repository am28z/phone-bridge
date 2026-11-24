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
        "syncContacts": flag("syncContacts", true),
        "messageSound": !flag("smsSoundOff", false),
      ]
    }

    AsyncFunction("removeSyncedContacts") { () -> Int in
      self.client.contacts.removeAll()
    }
  }
}
