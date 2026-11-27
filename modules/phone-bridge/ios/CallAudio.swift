import AVFoundation
import Foundation

/// Plays call audio on the iPhone while a CallKit call is active. CallKit owns the audio
/// session: `start()` runs from `provider(_:didActivate:)` and `stop()` from `didDeactivate`.
/// Audio arrives as 16 kHz mono PCM frames through `enqueue(_:)` and is pulled by the engine
/// from a small jitter buffer. While nothing has arrived, an optional test tone proves the
/// playback path on its own.
///
/// `start()`, `stop()` and `stats()` run on `queue`. `enqueue(_:)` is safe from any thread.
final class CallAudio {
  static let sampleRate = 16_000.0

  private let queue: DispatchQueue
  private let log: (String) -> Void
  private var engine: AVAudioEngine?
  private var observers: [NSObjectProtocol] = []
  private var restartScheduled = false
  private var restarts = 0

  private let lock = NSLock()
  private var buffer: [Int16] = []
  private var readIndex = 0
  private var started = false
  private var tonePhase = 0.0
  private var toneSamples = 0
  private var underruns = 0
  private var receivedAny = false
  // Render statistics since the last `stats()` call.
  private var renderCalls = 0
  private var lastRenderCount = 0
  private var framesPlayed = 0
  private var framesSilent = 0
  private var playedPeak: Float = 0

  /// Audio waiting before playback starts. The link delivers packets in bursts, one per
  /// connection interval (45 ms), so this covers one late burst (120 ms).
  private let prebuffer = Int(sampleRate * 0.12)
  /// Beyond this the buffer drops the oldest audio to keep the delay low (400 ms).
  private let maxBuffered = Int(sampleRate * 0.4)

  var testToneEnabled: Bool { UserDefaults.standard.object(forKey: "phonebridge.audioTestTone") as? Bool ?? true }

  /// Called on start (true) and stop (false), so the client can tell the gateway.
  var onPlayingChanged: ((Bool) -> Void)?
  private(set) var isPlaying = false

  init(queue: DispatchQueue, log: @escaping (String) -> Void) {
    self.queue = queue
    self.log = log
  }

  /// Called when a call is answered or placed, before CallKit activates the session.
  static func configureSession() {
    let session = AVAudioSession.sharedInstance()
    do {
      try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP])
    } catch {
      NSLog("[PhoneBridge] audio: category failed %@", error.localizedDescription)
    }
  }

  /// The output route, channel count, sample rate and volume, for the log.
  static func describeRoute() -> String {
    let session = AVAudioSession.sharedInstance()
    let outputs = session.currentRoute.outputs.map(\.portType.rawValue).joined(separator: ",")
    return "route \(outputs), \(session.outputNumberOfChannels) ch, \(Int(session.sampleRate)) Hz, volume \(String(format: "%.2f", session.outputVolume))"
  }

  func start() {
    guard !isPlaying else { return }
    lock.lock()
    buffer.removeAll(); readIndex = 0; started = false; underruns = 0; toneSamples = 0; receivedAny = false
    renderCalls = 0; framesPlayed = 0; framesSilent = 0; playedPeak = 0
    lock.unlock()
    guard startEngine() else { return }
    observe()
    restarts = 0
    isPlaying = true
    log("audio: playing (\(Self.describeRoute()), test tone \(testToneEnabled ? "on" : "off"))")
    onPlayingChanged?(true)
  }

  func stop() {
    guard isPlaying else { return }
    observers.forEach(NotificationCenter.default.removeObserver)
    observers = []
    engine?.stop()
    engine = nil
    isPlaying = false
    onPlayingChanged?(false)
    lock.lock()
    let gaps = underruns
    buffer.removeAll(); readIndex = 0
    lock.unlock()
    log("audio: stopped (underruns \(gaps))")
  }

  /// One line of playback statistics since the previous call.
  func stats() -> String {
    lock.lock(); defer { lock.unlock() }
    let text = "engine \(engine?.isRunning == true ? "running" : "stopped"), rendered \(renderCalls)x\(lastRenderCount), "
      + "played \(framesPlayed) silent \(framesSilent), out peak \(Int(playedPeak * 32768)), "
      + "buffered \(buffer.count - readIndex), underruns \(underruns)"
    renderCalls = 0; framesPlayed = 0; framesSilent = 0; playedPeak = 0
    return text
  }

  /// Adds received PCM (16 kHz mono). Safe to call from any thread.
  func enqueue(_ samples: [Int16]) {
    lock.lock(); defer { lock.unlock() }
    receivedAny = true
    buffer.append(contentsOf: samples)
    let live = buffer.count - readIndex
    if live > maxBuffered {
      readIndex = buffer.count - prebuffer
    }
    if readIndex > 16_000 {
      buffer.removeFirst(readIndex)
      readIndex = 0
    }
  }

  // MARK: Engine

  private func startEngine() -> Bool {
    let engine = AVAudioEngine()
    guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate, channels: 1, interleaved: false) else { return false }
    let source = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
      guard let self else { return noErr }
      let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
      guard let out = buffers.first?.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
      self.render(into: out, count: Int(frameCount))
      return noErr
    }
    engine.attach(source)
    engine.connect(source, to: engine.mainMixerNode, format: format)
    do {
      try engine.start()
      self.engine = engine
      return true
    } catch {
      log("audio: engine failed \(error.localizedDescription)")
      return false
    }
  }

  /// AVAudioEngine stops by itself when the output hardware changes: switching between the
  /// receiver (one channel) and the speaker (two) does that. Build a new engine each time.
  private func observe() {
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil) { [weak self] _ in
      self?.queue.async { self?.scheduleRestart("output format changed") }
    })
    observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil) { [weak self] note in
      let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) ?? 0
      self?.queue.async { self?.scheduleRestart("route change, reason \(reason)") }
    })
    observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] note in
      let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) ?? 0
      self?.queue.async {
        self?.log("audio: interruption \(type == 1 ? "began" : "ended")")
        if type == 0 { self?.scheduleRestart("interruption ended") }
      }
    })
    observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil) { [weak self] _ in
      self?.queue.async { self?.scheduleRestart("media services reset") }
    })
  }

  /// Several notifications arrive for one change; restart once, shortly after the first.
  private func scheduleRestart(_ reason: String) {
    guard isPlaying, !restartScheduled else { return }
    // A guard against a restart loop; a call sees a handful of route changes at most.
    guard restarts < 20 else { return }
    restarts += 1
    restartScheduled = true
    queue.asyncAfter(deadline: .now() + 0.15) { [weak self] in
      guard let self else { return }
      self.restartScheduled = false
      guard self.isPlaying else { return }
      self.engine?.stop()
      self.engine = nil
      let ok = self.startEngine()
      self.log("audio: \(reason); playback \(ok ? "restarted" : "failed to restart") (\(Self.describeRoute()))")
    }
  }

  private func render(into out: UnsafeMutablePointer<Float>, count: Int) {
    lock.lock()
    renderCalls += 1
    lastRenderCount = count
    let live = buffer.count - readIndex
    if !started && live >= prebuffer { started = true }
    if started && live >= count {
      var peak: Float = 0
      for i in 0..<count {
        let value = Float(buffer[readIndex + i]) / 32768
        out[i] = value
        if abs(value) > peak { peak = abs(value) }
      }
      if peak > playedPeak { playedPeak = peak }
      readIndex += count
      framesPlayed += count
      lock.unlock()
      return
    }
    if started && live < count { started = false; underruns += 1 }
    framesSilent += count
    let toneAllowed = !receivedAny
    lock.unlock()
    if testToneEnabled && toneAllowed {
      // 440 Hz, half a second on, half off, at a modest level.
      for i in 0..<count {
        let on = (toneSamples / 8000) % 2 == 0
        out[i] = on ? Float(sin(tonePhase)) * 0.2 : 0
        tonePhase += 2 * .pi * 440 / Self.sampleRate
        if tonePhase > 2 * .pi { tonePhase -= 2 * .pi }
        toneSamples += 1
      }
    } else {
      for i in 0..<count { out[i] = 0 }
    }
  }
}
