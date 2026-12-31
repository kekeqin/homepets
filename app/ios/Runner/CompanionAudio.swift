import AVFoundation
import Flutter
import UIKit

/// The garden is secondary audio. Respect Silent Mode and leave other media alone.
final class CompanionAudio {
  private let channel: FlutterMethodChannel
  private let session = AVAudioSession.sharedInstance()
  private let effects = ["progress", "complete", "growth", "pet", "place"]
  private var files: [String: URL] = [:]
  private var sounds: [String: AVAudioPlayer] = [:]
  private var current: AVAudioPlayer?
  private var garden: AVAudioPlayer?
  private var gardenPosition: TimeInterval = 0
  private var lastEffect: TimeInterval = -1
  private var observers: [NSObjectProtocol] = []

  init(registrar: FlutterPluginRegistrar) {
    channel = FlutterMethodChannel(name: "pickstarpet/audio", binaryMessenger: registrar.messenger())
    for name in effects + ["garden"] {
      let key = registrar.lookupKey(forAsset: "assets/audio/companion/\(name).wav")
      files[name] = Bundle.main.url(forResource: key, withExtension: nil)
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      do {
        let enabled = call.arguments as? Bool == true
        switch call.method {
        case "prepare":
          try self.prepare(enabled)
        case "play":
          if let name = call.arguments as? String { self.play(name) }
        case "resetGarden":
          self.stopGarden()
          self.gardenPosition = 0
        case "garden":
          if enabled {
            try self.startGarden()
          } else {
            self.stopGarden()
          }
        default:
          result(FlutterMethodNotImplemented)
          return
        }
        result(nil)
      } catch {
        NSLog("CompanionAudio unavailable: %@", error.localizedDescription)
        result(FlutterError(code: "audio", message: "本机声音暂不可用", details: nil))
      }
    }

    let center = NotificationCenter.default
    for name in [UIApplication.willResignActiveNotification, AVAudioSession.interruptionNotification] {
      observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        self?.silence()
      })
    }
    observers.append(center.addObserver(
      forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
    ) { [weak self] note in
      let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
      if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
        self?.silence()
      }
    })
    observers.append(center.addObserver(
      forName: AVAudioSession.silenceSecondaryAudioHintNotification, object: nil, queue: .main
    ) { [weak self] _ in
      if self?.session.secondaryAudioShouldBeSilencedHint == true { self?.stopGarden() }
    })
  }

  private func prepare(_ enabled: Bool) throws {
    if !enabled {
      current?.stop()
      current = nil
      sounds.removeAll()
      lastEffect = -1
      return
    }
    try session.setCategory(.ambient)
    for name in effects where sounds[name] == nil {
      guard let url = files[name] else { continue }
      do {
        let sound = try AVAudioPlayer(contentsOf: url)
        if sound.prepareToPlay() { sounds[name] = sound }
      } catch {
        NSLog("CompanionAudio missing %@: %@", name, error.localizedDescription)
      }
    }
  }

  private func play(_ name: String) {
    guard UIApplication.shared.applicationState == .active, let sound = sounds[name] else { return }
    let now = ProcessInfo.processInfo.systemUptime
    if name == "pet" && now - lastEffect < 0.45 { return }
    current?.stop()
    sound.currentTime = 0
    if sound.play() {
      current = sound
      lastEffect = now
    }
  }

  private func startGarden() throws {
    guard garden == nil, UIApplication.shared.applicationState == .active,
          !session.isOtherAudioPlaying, !session.secondaryAudioShouldBeSilencedHint,
          let url = files["garden"] else { return }
    try session.setCategory(.ambient)
    let loop = try AVAudioPlayer(contentsOf: url)
    loop.numberOfLoops = -1
    if gardenPosition > 0 && gardenPosition < loop.duration {
      loop.currentTime = gardenPosition
    }
    loop.volume = 0
    if loop.play() {
      garden = loop
      loop.setVolume(1, fadeDuration: 0.16)
    }
  }

  private func stopGarden() {
    guard let loop = garden else { return }
    gardenPosition = loop.currentTime
    loop.stop()
    garden = nil
  }

  private func silence() {
    current?.stop()
    current = nil
    stopGarden()
  }

  deinit {
    channel.setMethodCallHandler(nil)
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
    silence()
  }
}
