//
//  ProFormat.swift
//  IINA Pro
//
//  Decides from the content of a file whether Apple's engine plays it, the one that QuickTime Player uses.
//

import AVFoundation
import CoreMedia
import Foundation

/// A track the way mpv sees it.
struct ProStream {
  var id = 0
  /// Its number inside the file.
  var source = 0
  var video = false
  var codec = ""
  var language = ""
  var standard = false

  /// mpv knows no codec for a few very new kinds of sound. It could not play them either.
  var known: Bool { !codec.isEmpty && codec != "none" && codec != "null" && codec != "unknown" }
}

/// A file that Apple's engine can play completely.
struct ProReel {
  let asset: AVURLAsset
  let length: Double
  /// The picture as it is stored, but with square pixels.
  let size: CGSize
  /// How far it has to be turned to the right to stand upright.
  let turn: Int
  let rate: Double
  let hdr: Bool
  /// mpv's number of a sound track and Apple's number of the same track.
  let sounds: [Int: CMPersistentTrackID]
  /// What is written in the file: the kind of picture, the colours, bits per second.
  let codec: String
  let colours: String
  let pictureBits, soundBits: Double

  var hasPicture: Bool { size.width > 0 && size.height > 0 }
}

enum ProVerdict {
  case apple(ProReel)
  case mpv(String)
}

/// Reads a file in the background, so that the answer is there as soon as mpv has opened it.
final class ProCheck {
  /// These go to mpv without asking, by the names that mpv gives them.
  static let direct: Set<String> = ["mkv", "matroska", "webm", "asf", "asf_o", "flv", "live_flv", "kux"]
  static let endings: Set<String> = ["mkv", "mka", "mk3d", "webm", "wmv", "wma", "asf", "flv", "f4v"]

  let url: URL
  let asset: AVURLAsset
  private let ready = DispatchGroup()
  private let queue = DispatchQueue(label: "local.iinapro.look", qos: .userInitiated)

  /// `type` tells what the file is when its ending is wrong or missing.
  init(_ url: URL, type: String? = nil) {
    self.url = url
    var options = [String: Any]()
    if let type = type, #available(macOS 14, *) { options[AVURLAssetOverrideMIMETypeKey] = type }
    asset = AVURLAsset(url: url, options: options.isEmpty ? nil : options)
    ready.enter()
    asset.loadValuesAsynchronously(forKeys: ["playable", "tracks", "duration", "availableMediaCharacteristicsWithMediaSelectionOptions"]) { [ready] in ready.leave() }
  }

  /// Answers exactly once and never on the main thread. When reading takes too long, mpv plays the file.
  func judge(format: String, length: Double, streams: [ProStream], limit: Double = 6, _ done: @escaping (ProVerdict) -> Void) {
    queue.async { [self] in
      guard ready.wait(timeout: .now() + limit) == .success else {
        asset.cancelLoading()
        done(.mpv("reading takes too long"))
        return
      }
      done(verdict(format, length, streams))
    }
  }

  static func isDirect(_ format: String) -> Bool {
    format.split(separator: ",").contains { direct.contains(String($0)) }
  }

  /// The type for files whose name does not say what they are.
  static func type(of format: String, _ url: URL) -> String? {
    let kinds: [(String, String, Set<String>)] = [
      ("mov", "video/quicktime", ["mov", "qt", "mp4", "m4v", "m4a", "m4b", "m4r", "3gp", "3g2", "3gpp", "mp4v", "mpg4"]),
      ("mpegts", "video/mp2t", ["ts", "mts", "m2ts", "m2t", "tp", "trp"]),
      ("avi", "video/avi", ["avi"]),
      ("mp3", "audio/mpeg", ["mp3"]),
      ("wav", "audio/wav", ["wav", "wave", "bwf"]),
      ("aac", "audio/aac", ["aac"]),
      ("flac", "audio/flac", ["flac"])
    ]
    let names = format.split(separator: ",").map(String.init)
    guard let kind = kinds.first(where: { names.contains($0.0) }), !kind.2.contains(url.pathExtension.lowercased()) else { return nil }
    return kind.1
  }

  private func verdict(_ format: String, _ length: Double, _ streams: [ProStream]) -> ProVerdict {
    if Self.isDirect(format) { return .mpv("Format") }
    guard asset.statusOfValue(forKey: "tracks", error: nil) == .loaded else { return .mpv("Apple can’t play this format") }
    let pictures = asset.tracks(withMediaType: .video), sounds = asset.tracks(withMediaType: .audio)
    guard !pictures.isEmpty || !sounds.isEmpty else { return .mpv("Apple finds nothing in it") }
    if pictures.isEmpty, streams.contains(where: { $0.video }) { return .mpv("Apple finds no picture") }

    for track in pictures {
      let codes = Self.codes(track)
      if codes.contains(where: { $0 == "hev1" || $0 == "dvhe" }) { return .mpv("HEVC with the tag " + codes[0]) }
      if codes.isEmpty || !track.isPlayable || !track.isDecodable { return .mpv("picture " + Self.name(codes.first ?? "?")) }
    }
    guard asset.statusOfValue(forKey: "playable", error: nil) == .loaded, asset.isPlayable else { return .mpv("Apple can’t play this format") }

    // Apple leaves out some sound tracks without a word and would play the file silently.
    // It also claims to know MPEG layer 1 and 2 and then stops with an error.
    let heard = streams.filter { !$0.video && $0.known }
    let good = sounds.filter { $0.isPlayable && $0.isDecodable && !Self.codes($0).contains { [".mp1", ".mp2"].contains($0) } }
    if good.count < heard.count {
      let bad = heard.first { stream in !good.contains { Int($0.trackID) == stream.source } } ?? heard[0]
      return .mpv("sound " + Self.name(bad.codec))
    }

    let seconds = asset.duration.seconds
    guard seconds.isFinite, seconds > 0 else { return .mpv("unknown length") }
    if length.isFinite, length - seconds > max(1, length * 0.02) { return .mpv("Apple reads only a part") }

    let picture = pictures.first { $0.isEnabled } ?? pictures.first
    let m = picture?.preferredTransform ?? .identity
    let angle = Int((atan2(m.b, m.a) * 180 / .pi / 90).rounded()) * 90
    return .apple(ProReel(
      asset: asset, length: seconds, size: picture?.naturalSize ?? .zero, turn: (angle % 360 + 360) % 360,
      rate: Double(picture?.nominalFrameRate ?? 0), hdr: picture?.hasMediaCharacteristic(.containsHDRVideo) ?? false,
      sounds: Self.pairs(heard, good), codec: picture.flatMap { Self.codes($0).first } ?? "", colours: picture.map(Self.colours) ?? "",
      pictureBits: Double(picture?.estimatedDataRate ?? 0), soundBits: Double(good.first?.estimatedDataRate ?? 0)))
  }

  /// By the number inside the file, otherwise by the order.
  private static func pairs(_ heard: [ProStream], _ good: [AVAssetTrack]) -> [Int: CMPersistentTrackID] {
    var result = [Int: CMPersistentTrackID]()
    let same = heard.allSatisfy { stream in good.contains { Int($0.trackID) == stream.source } }
    for (i, stream) in heard.enumerated() {
      if same { result[stream.id] = CMPersistentTrackID(stream.source) } else if i < good.count { result[stream.id] = good[i].trackID }
    }
    return result
  }

  static func codes(_ track: AVAssetTrack) -> [String] {
    (track.formatDescriptions as! [CMFormatDescription]).map { text(CMFormatDescriptionGetMediaSubType($0)) }
  }

  static func text(_ code: FourCharCode) -> String {
    let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }
    guard bytes.allSatisfy({ $0 >= 32 && $0 < 127 }) else { return String(format: "0x%x", code) }
    return String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? "?"
  }

  static func name(_ codec: String) -> String {
    let names = ["dts": "DTS", "dca": "DTS", "mp2": "MP2", "truehd": "TrueHD", "mlp": "MLP", "vorbis": "Vorbis", "opus": "Opus", "flac": "FLAC",
                 "av01": "AV1", "vp09": "VP9", "avc1": "H.264", "avc3": "H.264", "hvc1": "HEVC", "xvid": "Xvid", "divx": "DivX", "dx50": "DivX", "mp4v": "MPEG-4"]
    return names[codec.lowercased()] ?? codec
  }

  private static func colours(_ track: AVAssetTrack) -> String {
    guard let first = (track.formatDescriptions as! [CMFormatDescription]).first else { return "" }
    func value(_ key: CFString) -> String? { CMFormatDescriptionGetExtension(first, extensionKey: key) as? String }
    return [kCMFormatDescriptionExtension_ColorPrimaries, kCMFormatDescriptionExtension_TransferFunction].compactMap(value).joined(separator: " / ")
  }
}
