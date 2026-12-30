import AVFoundation
import Flutter
import Speech
import SwiftUI
import Translation
import UIKit
import Vision

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var bridge: NativeBridge?

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let r = engineBridge.pluginRegistry.registrar(forPlugin: "PennoraNative") {
      bridge = NativeBridge(messenger: r.messenger())
      Incoming.shared.bridge = bridge
    }
  }
}

/// Files that another app asked us to open.
final class Incoming {
  static let shared = Incoming()
  weak var bridge: NativeBridge?
  private var waiting: [String] = []

  func open(_ url: URL) {
    guard url.isFileURL else { return }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("incoming-\(UUID().uuidString)")
    let target = dir.appendingPathComponent(url.lastPathComponent)
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      try FileManager.default.copyItem(at: url, to: target)
    } catch { return }
    waiting.append(target.path)
    bridge?.channel.invokeMethod("opened", arguments: nil)
  }

  func take() -> [String] {
    defer { waiting = [] }
    return waiting
  }
}

final class NativeBridge: NSObject, FlutterStreamHandler, UIPencilInteractionDelegate {
  let channel: FlutterMethodChannel
  private var sink: FlutterEventSink?
  private var recognizer: SFSpeechRecognizer?
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var round = 0
  private var failures = 0
  private var pencilReady = false

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "pennora/native", binaryMessenger: messenger)
    super.init()
    FlutterEventChannel(name: "pennora/speech", binaryMessenger: messenger).setStreamHandler(self)
    channel.setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
  }

  func onListen(withArguments _: Any?, eventSink: @escaping FlutterEventSink) -> FlutterError? {
    sink = eventSink
    return nil
  }

  func onCancel(withArguments _: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  private var controller: UIViewController? {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    return scene?.windows.first { $0.isKeyWindow }?.rootViewController ?? scene?.windows.first?.rootViewController
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "readImage":
      guard let path = call.arguments as? String else { return result("") }
      readImage(path, result)
    case "translate":
      guard let text = args?["text"] as? String else { return result(nil) }
      if #available(iOS 17.4, *), let c = controller {
        c.present(TranslationHost.make(text), animated: false)
        result("")
      } else {
        result(nil)
      }
    case "define":
      guard let word = call.arguments as? String, let c = controller,
        UIReferenceLibraryViewController.dictionaryHasDefinition(forTerm: word)
      else { return result(false) }
      c.present(UIReferenceLibraryViewController(term: word), animated: true)
      result(true)
    case "videoFrame":
      guard let path = args?["path"] as? String, let ms = args?["ms"] as? Int else { return result(nil) }
      DispatchQueue.global(qos: .userInitiated).async {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
        g.appliesPreferredTrackTransform = true
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        let image = try? g.copyCGImage(at: CMTime(value: CMTimeValue(ms), timescale: 1000), actualTime: nil)
        let data = image.flatMap { UIImage(cgImage: $0).pngData() }
        DispatchQueue.main.async { result(data.map { FlutterStandardTypedData(bytes: $0) }) }
      }
    case "snapshot":
      guard let x = args?["x"] as? Double, let y = args?["y"] as? Double, let w = args?["w"] as? Double,
        let h = args?["h"] as? Double, let view = controller?.view, w > 0, h > 0
      else { return result(nil) }
      let image = UIGraphicsImageRenderer(size: CGSize(width: w, height: h)).image { _ in
        view.drawHierarchy(in: view.bounds.offsetBy(dx: -x, dy: -y), afterScreenUpdates: false)
      }
      result(image.pngData().map { FlutterStandardTypedData(bytes: $0) })
    case "keepAwake":
      UIApplication.shared.isIdleTimerDisabled = call.arguments as? Bool ?? false
      result(nil)
    case "takeOpened":
      addPencil()
      result(Incoming.shared.take())
    case "startSpeech":
      startSpeech(call.arguments as? String ?? "en-US", result)
    case "feedSpeech":
      if let d = call.arguments as? FlutterStandardTypedData { feed(d.data) }
      result(nil)
    case "stopSpeech":
      stopSpeech()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // Apple Pencil

  private func addPencil() {
    guard !pencilReady, let view = controller?.view else { return }
    pencilReady = true
    let p = UIPencilInteraction()
    p.delegate = self
    view.addInteraction(p)
  }

  func pencilInteractionDidTap(_: UIPencilInteraction) {
    if UIPencilInteraction.preferredTapAction != .ignore { channel.invokeMethod("pencilTap", arguments: nil) }
  }

  @available(iOS 17.5, *)
  func pencilInteraction(_: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
    if squeeze.phase == .ended, UIPencilInteraction.preferredSqueezeAction != .ignore {
      channel.invokeMethod("pencilTap", arguments: nil)
    }
  }

  // Reading text

  private func readImage(_ path: String, _ result: @escaping FlutterResult) {
    DispatchQueue.global(qos: .userInitiated).async {
      let request = VNRecognizeTextRequest()
      request.recognitionLevel = .accurate
      request.usesLanguageCorrection = true
      if #available(iOS 16.0, *) { request.automaticallyDetectsLanguage = true }
      try? VNImageRequestHandler(url: URL(fileURLWithPath: path)).perform([request])
      let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
      DispatchQueue.main.async { result(text) }
    }
  }

  // Speech

  private func startSpeech(_ lang: String, _ result: @escaping FlutterResult) {
    stopSpeech()
    SFSpeechRecognizer.requestAuthorization { status in
      DispatchQueue.main.async {
        guard status == .authorized, let r = SFSpeechRecognizer(locale: Locale(identifier: lang)), r.isAvailable else {
          return result(false)
        }
        self.recognizer = r
        self.failures = 0
        self.nextRound()
        result(true)
      }
    }
  }

  private func nextRound() {
    guard let recognizer else { return }
    round += 1
    let mine = round, began = Date()
    let req = SFSpeechAudioBufferRecognitionRequest()
    req.shouldReportPartialResults = true
    req.addsPunctuation = true
    // Stays on the phone where the language allows it; there it also has no one minute limit.
    req.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
    request = req
    task = recognizer.recognitionTask(with: req) { [weak self] found, error in
      DispatchQueue.main.async {
        guard let self, mine == self.round else { return }
        if let found {
          let text = found.bestTranscription.formattedString
          if !text.isEmpty {
            self.failures = 0
            self.sink?(["text": text, "final": found.isFinal])
          }
        }
        if error != nil || found?.isFinal == true {
          // Silence also ends in an error; only quick failures in a row mean that it does not work.
          if error != nil { self.failures = Date().timeIntervalSince(began) > 2 ? 1 : self.failures + 1 }
          if self.failures < 20 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { if mine == self.round { self.nextRound() } }
          }
        }
      }
    }
  }

  private func feed(_ data: Data) {
    guard let request, let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)
    else { return }
    let frames = AVAudioFrameCount(data.count / 2)
    guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
    buffer.frameLength = frames
    data.withUnsafeBytes { raw in
      if let from = raw.baseAddress, let to = buffer.int16ChannelData?[0] { memcpy(to, from, Int(frames) * 2) }
    }
    request.append(buffer)
  }

  private func stopSpeech() {
    round += 1
    request?.endAudio()
    task?.cancel()
    request = nil
    task = nil
    recognizer = nil
  }
}

@available(iOS 17.4, *)
private struct TranslationHost: View {
  let text: String
  let close: () -> Void
  @State private var shown = false

  var body: some View {
    Color.clear
      .translationPresentation(isPresented: $shown, text: text)
      .onAppear { shown = true }
      .onChange(of: shown) { _, now in if !now { close() } }
  }

  static func make(_ text: String) -> UIViewController {
    weak var me: UIViewController?
    let host = UIHostingController(rootView: TranslationHost(text: text) { me?.dismiss(animated: false) })
    me = host
    host.view.backgroundColor = .clear
    host.modalPresentationStyle = .overFullScreen
    return host
  }
}
