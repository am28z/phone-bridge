import AVFoundation
import CallKit
import Foundation
import UIKit

/// Bridges gateway calls to CallKit, so they ring on the lock screen, use the iPhone's own
/// ringtone and contact names, and appear in the Phone app's Recents.
final class CallManager: NSObject, CXProviderDelegate {
  enum Command {
    case answer(callId: String)
    case reject(callId: String)
    case end(callId: String)
    case dial(number: String)
    case dtmf(callId: String, digits: String)
  }

  private let provider: CXProvider
  private let controller = CXCallController()
  private let log: (String) -> Void
  private let queue: DispatchQueue
  var onCommand: ((Command) -> Void)?
  /// Plays the call's audio while CallKit has the audio session active.
  lazy var audio = CallAudio(queue: queue, log: log)

  /// CallKit UUID <-> gateway call ID.
  private var uuidByCallId: [String: UUID] = [:]
  private var callIdByUuid: [UUID: String] = [:]
  private var answered: Set<UUID> = []
  private var outgoing: Set<UUID> = []
  /// Outgoing calls already reported to CallKit as connected.
  private var connected: Set<UUID> = []
  /// Outgoing calls waiting for the gateway's call ID, oldest first.
  private var pendingDials: [UUID] = []

  /// The call the in-app call screen shows. iOS draws its own call screen only on the lock
  /// screen; when the iPhone is unlocked the app must show one.
  struct CurrentCall {
    var uuid: UUID
    var number: String
    var name: String?
    var outgoing: Bool
    var state: String  // ringing, dialing, connecting, active
    var connectedAt: Date?
    var muted = false
    var speaker = false

    var dictionary: [String: Any] {
      var d: [String: Any] = ["number": number, "direction": outgoing ? "outgoing" : "incoming",
                              "state": state, "muted": muted, "speaker": speaker]
      if let name { d["name"] = name }
      if let connectedAt { d["connectedAt"] = connectedAt.timeIntervalSince1970 * 1000 }
      return d
    }
  }
  private(set) var current: CurrentCall? {
    didSet {
      onCallChanged?()
      // Like the Phone app: the screen turns off at the ear, except on speaker.
      let nearEar = current != nil && current?.speaker == false
      DispatchQueue.main.async { UIDevice.current.isProximityMonitoringEnabled = nearEar }
    }
  }
  var onCallChanged: (() -> Void)?

  /// Delegate callbacks run on the client queue, the same queue that reports gateway events,
  /// so the call maps below are only touched from one queue.
  init(queue: DispatchQueue, log: @escaping (String) -> Void) {
    self.log = log
    self.queue = queue
    provider = CXProvider(configuration: CallManager.configuration())
    super.init()
    provider.setDelegate(self, queue: queue)
  }

  /// CallKit matches iPhone contacts by number; send E.164 (default country Iran, +98).
  static func e164(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespaces)
    if trimmed.rangeOfCharacter(from: .letters) != nil { return trimmed }
    var digits = trimmed.filter { $0.isNumber || $0 == "+" }
    if digits.hasPrefix("00") { digits = "+" + digits.dropFirst(2) }
    if digits.hasPrefix("+") { return digits }
    if digits.hasPrefix("0"), digits.count >= 10 { return "+98" + digits.dropFirst() }
    if digits.hasPrefix("98"), digits.count == 12 { return "+" + digits }
    return digits
  }

  static func configuration() -> CXProviderConfiguration {
    let config = CXProviderConfiguration()
    config.supportsVideo = false
    config.maximumCallGroups = 1
    config.maximumCallsPerCallGroup = 1
    config.supportedHandleTypes = [.phoneNumber]
    config.includesCallsInRecents = true
    if let tone = UserDefaults.standard.string(forKey: "phonebridge.ringtone"), !tone.isEmpty {
      config.ringtoneSound = tone
    }
    return config
  }

  // MARK: Gateway -> CallKit

  /// `name` is shown only when the number is not in the iPhone's Contacts; iOS prefers the
  /// contact card (name and photo) when it finds one for the handle.
  func reportIncoming(callId: String, number: String, name: String? = nil) {
    // The gateway repeats a ringing call when the link comes back after a drop.
    guard uuidByCallId[callId] == nil else { return }
    let uuid = UUID()
    uuidByCallId[callId] = uuid
    callIdByUuid[uuid] = callId
    let update = CXCallUpdate()
    update.remoteHandle = CXHandle(type: .phoneNumber, value: CallManager.e164(number))
    if let name, !name.isEmpty { update.localizedCallerName = name }
    update.hasVideo = false
    update.supportsDTMF = true
    update.supportsHolding = false
    update.supportsGrouping = false
    update.supportsUngrouping = false
    current = CurrentCall(uuid: uuid, number: number, name: name, outgoing: false, state: "ringing")
    provider.reportNewIncomingCall(with: uuid, update: update) { [weak self] error in
      if let error { self?.log("callkit: report failed \(error.localizedDescription)") }
      else { self?.log("callkit: incoming call shown") }
    }
  }

  func dialResult(ok: Bool, callId: String?) {
    guard !pendingDials.isEmpty else { return }
    let uuid = pendingDials.removeFirst()
    if ok, let callId {
      uuidByCallId[callId] = uuid
      callIdByUuid[uuid] = callId
      provider.reportOutgoingCall(with: uuid, startedConnectingAt: Date())
    } else {
      provider.reportCall(with: uuid, endedAt: Date(), reason: .failed)
      forget(uuid)
    }
  }

  func stateChanged(callId: String, active: Bool, ended: Bool, remoteEnded: Bool, answeredElsewhere: Bool, declinedElsewhere: Bool) {
    guard let uuid = uuidByCallId[callId] else { return }
    // The gateway repeats "active" after every reconnect; report the connection once.
    if active, outgoing.contains(uuid), connected.insert(uuid).inserted {
      provider.reportOutgoingCall(with: uuid, connectedAt: Date())
    }
    if active, current?.uuid == uuid, current?.state != "active", outgoing.contains(uuid) || answered.contains(uuid) {
      current?.state = "active"
      current?.connectedAt = Date()
    }
    // Answered on the Android phone itself: stop ringing here.
    if active, !outgoing.contains(uuid), !answered.contains(uuid) {
      provider.reportCall(with: uuid, endedAt: Date(), reason: .answeredElsewhere)
      forget(uuid)
      return
    }
    if ended {
      let reason: CXCallEndedReason
      if answeredElsewhere { reason = .answeredElsewhere }
      else if declinedElsewhere { reason = .declinedElsewhere }
      else if !answered.contains(uuid) && !outgoing.contains(uuid) { reason = .unanswered }
      else { reason = .remoteEnded }
      provider.reportCall(with: uuid, endedAt: Date(), reason: reason)
      forget(uuid)
    }
  }

  /// Link lost: end every call so nothing keeps ringing.
  func endAll() {
    for uuid in callIdByUuid.keys { provider.reportCall(with: uuid, endedAt: Date(), reason: .failed) }
    for uuid in pendingDials { provider.reportCall(with: uuid, endedAt: Date(), reason: .failed) }
    uuidByCallId.removeAll(); callIdByUuid.removeAll(); answered.removeAll(); outgoing.removeAll(); connected.removeAll(); pendingDials.removeAll()
    current = nil
  }

  // MARK: Call screen controls

  func endCurrent() {
    guard let uuid = current?.uuid else { return }
    request(CXEndCallAction(call: uuid))
  }

  func setMuted(_ muted: Bool) {
    guard let uuid = current?.uuid else { return }
    request(CXSetMutedCallAction(call: uuid, muted: muted))
  }

  func playDtmf(_ digits: String) {
    guard let uuid = current?.uuid else { return }
    request(CXPlayDTMFCallAction(call: uuid, digits: digits, type: .singleTone))
  }

  /// Routes call audio to the loudspeaker or back to the receiver.
  func setSpeaker(_ on: Bool) {
    do {
      try AVAudioSession.sharedInstance().overrideOutputAudioPort(on ? .speaker : .none)
      current?.speaker = on
      log("audio: speaker \(on ? "on" : "off")")
    } catch {
      log("audio: speaker switch failed \(error.localizedDescription)")
    }
  }

  private func request(_ action: CXCallAction) {
    controller.request(CXTransaction(action: action)) { [weak self] error in
      if let error { self?.log("callkit: \(type(of: action)) failed \(error.localizedDescription)") }
    }
  }

  // MARK: App -> CallKit

  /// Starts an outgoing call through CallKit, so it shows the native call screen and Recents.
  func startCall(number: String) {
    let uuid = UUID()
    let action = CXStartCallAction(call: uuid, handle: CXHandle(type: .phoneNumber, value: CallManager.e164(number)))
    controller.request(CXTransaction(action: action)) { [weak self] error in
      if let error { self?.log("callkit: start failed \(error.localizedDescription)") }
    }
  }

  // MARK: CXProviderDelegate

  func providerDidReset(_ provider: CXProvider) {
    current = nil
    uuidByCallId.removeAll(); callIdByUuid.removeAll(); answered.removeAll(); outgoing.removeAll(); connected.removeAll(); pendingDials.removeAll()
  }

  func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
    outgoing.insert(action.callUUID)
    pendingDials.append(action.callUUID)
    current = CurrentCall(uuid: action.callUUID, number: action.handle.value, name: nil, outgoing: true, state: "dialing")
    CallAudio.configureSession()
    onCommand?(.dial(number: action.handle.value))
    action.fulfill()
  }

  func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
    guard let callId = callIdByUuid[action.callUUID] else { action.fail(); return }
    answered.insert(action.callUUID)
    if current?.uuid == action.callUUID { current?.state = "connecting" }
    CallAudio.configureSession()
    onCommand?(.answer(callId: callId))
    action.fulfill()
  }

  func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
    let uuid = action.callUUID
    if let callId = callIdByUuid[uuid] {
      if answered.contains(uuid) || outgoing.contains(uuid) {
        onCommand?(.end(callId: callId))
      } else {
        onCommand?(.reject(callId: callId))
      }
    }
    forget(uuid)
    action.fulfill()
  }

  func provider(_ provider: CXProvider, perform action: CXPlayDTMFCallAction) {
    if let callId = callIdByUuid[action.callUUID] {
      onCommand?(.dtmf(callId: callId, digits: action.digits))
    }
    action.fulfill()
  }

  func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
    // The iPhone's voice does not reach the call yet; the state keeps both screens in step.
    if current?.uuid == action.callUUID { current?.muted = action.isMuted }
    action.fulfill()
  }

  func provider(_ provider: CXProvider, perform action: CXSetHeldCallAction) {
    action.fail()
  }

  func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
    log("callkit: audio session active")
    audio.start()
  }

  func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
    log("callkit: audio session inactive")
    audio.stop()
  }

  private func forget(_ uuid: UUID) {
    if current?.uuid == uuid { current = nil }
    if let callId = callIdByUuid.removeValue(forKey: uuid) { uuidByCallId.removeValue(forKey: callId) }
    answered.remove(uuid)
    outgoing.remove(uuid)
    connected.remove(uuid)
    pendingDials.removeAll { $0 == uuid }
  }
}
