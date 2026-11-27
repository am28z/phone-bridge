import AVFoundation
import Foundation

/// Decodes 16 kHz mono Opus packets (20 ms) from the gateway to 16-bit PCM with Apple's
/// built-in Opus decoder.
final class OpusDecoder {
  private let converter: AVAudioConverter
  private let inputFormat: AVAudioFormat
  private let outputFormat: AVAudioFormat

  init?() {
    var asbd = AudioStreamBasicDescription(
      mSampleRate: CallAudio.sampleRate, mFormatID: kAudioFormatOpus, mFormatFlags: 0,
      mBytesPerPacket: 0, mFramesPerPacket: 320, mBytesPerFrame: 0,
      mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0)
    guard let input = AVAudioFormat(streamDescription: &asbd),
          let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: CallAudio.sampleRate, channels: 1, interleaved: true),
          let converter = AVAudioConverter(from: input, to: output) else { return nil }
    self.inputFormat = input
    self.outputFormat = output
    self.converter = converter
  }

  func decode(_ packet: Data) -> [Int16] {
    guard !packet.isEmpty else { return [] }
    let compressed = AVAudioCompressedBuffer(format: inputFormat, packetCapacity: 1, maximumPacketSize: max(packet.count, 1500))
    packet.withUnsafeBytes { raw in
      if let base = raw.baseAddress { compressed.data.copyMemory(from: base, byteCount: packet.count) }
    }
    compressed.byteLength = UInt32(packet.count)
    compressed.packetCount = 1
    compressed.packetDescriptions?.pointee = AudioStreamPacketDescription(
      mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.count))
    guard let pcm = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: 1920) else { return [] }
    var fed = false
    var error: NSError?
    let status = converter.convert(to: pcm, error: &error) { _, inputStatus in
      if fed {
        inputStatus.pointee = .noDataNow
        return nil
      }
      fed = true
      inputStatus.pointee = .haveData
      return compressed
    }
    guard status != .error, let channel = pcm.int16ChannelData else { return [] }
    return Array(UnsafeBufferPointer(start: channel[0], count: Int(pcm.frameLength)))
  }
}
