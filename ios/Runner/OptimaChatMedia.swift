import AVFoundation
import Darwin
import Flutter
import PhotosUI
import QuickLook
import UIKit
import UniformTypeIdentifiers

final class OptimaBackupFiles: NSObject, UIDocumentPickerDelegate {
  private let files = FileManager.default
  private let queue = DispatchQueue(label: "com.blacknode.optima.backup")
  private let limit = 64 * 1024 * 1024
  private lazy var directory = files.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("optima-backup", isDirectory: true)
  private var pending: (picker: UIDocumentPickerViewController, saving: Bool, result: FlutterResult)?

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) -> Bool {
    if call.method == "backupDirectory" {
      result(directory.path)
      return true
    }
    guard call.method == "pickBackup" || call.method == "saveBackup" else { return false }
    guard pending == nil, let presenter = OptimaChatMedia.presenter() else {
      result(ioError()); return true
    }
    let saving = call.method == "saveBackup"
    let picker: UIDocumentPickerViewController
    if saving {
      guard let path = call.arguments as? String else { result(ioError()); return true }
      let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
      guard file.lastPathComponent == "Optima-backup.json",
            file.deletingLastPathComponent().deletingLastPathComponent().path ==
              directory.resolvingSymlinksInPath().path,
            files.fileExists(atPath: file.path) else { result(ioError()); return true }
      picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
    } else {
      picker = UIDocumentPickerViewController(forOpeningContentTypes: [.json, .data], asCopy: false)
    }
    picker.delegate = self
    pending = (picker, saving, result)
    presenter.present(picker, animated: true)
    return true
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    guard let request = pending, request.picker === controller else { return }
    pending = nil
    request.result(request.saving ? false : nil)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let request = pending, request.picker === controller else { return }
    pending = nil
    guard let source = urls.first else { request.result(request.saving ? false : nil); return }
    if request.saving { request.result(true); return }
    let targetDirectory = directory
    queue.async {
      let scoped = source.startAccessingSecurityScopedResource()
      defer { if scoped { source.stopAccessingSecurityScopedResource() } }
      let target = targetDirectory.appendingPathComponent("import-" + UUID().uuidString + ".json")
      var value: Any
      do {
        try self.files.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var importError: Error?
        coordinator.coordinate(readingItemAt: source, options: .withoutChanges, error: &coordinationError) { url in
          do { try self.copy(url, to: target) }
          catch { importError = error }
        }
        if let error = coordinationError { throw error }
        if let error = importError { throw error }
        value = target.path
      } catch {
        try? self.files.removeItem(at: target)
        value = error is TooLarge ? FlutterError(code: "backupTooLarge", message: nil, details: nil) : self.ioError()
      }
      let response = value
      DispatchQueue.main.async { request.result(response) }
    }
  }

  private func copy(_ source: URL, to target: URL) throws {
    guard files.createFile(atPath: target.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
    let reader = try FileHandle(forReadingFrom: source)
    defer { try? reader.close() }
    let writer = try FileHandle(forWritingTo: target)
    defer { try? writer.close() }
    var total = 0
    while let data = try reader.read(upToCount: 64 * 1024), !data.isEmpty {
      total += data.count
      if total > limit { throw TooLarge() }
      try writer.write(contentsOf: data)
    }
  }

  private struct TooLarge: Error {}

  private func ioError() -> FlutterError { FlutterError(code: "backupIoFailed", message: nil, details: nil) }
}

final class OptimaConferenceDiscovery: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
  private let channel: FlutterMethodChannel
  private let type = "_optimavoice._tcp."
  private var browser: NetServiceBrowser?
  private var publisher: NetService?
  private var visible: [String: NetService] = [:]
  private var backgroundObserver: NSObjectProtocol?

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterMethodNotImplemented); return }
      self.handle(call, result: result)
    }
    backgroundObserver = NotificationCenter.default.addObserver(
      forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
    ) { [weak self] _ in
      self?.stopBrowsing()
      self?.stopAdvertising()
    }
  }

  deinit {
    if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
  }

  private func handle(_ call: FlutterMethodCall, result: FlutterResult) {
    switch call.method {
    case "browse":
      if browser == nil {
        let finder = NetServiceBrowser()
        finder.delegate = self
        browser = finder
        finder.searchForServices(ofType: type, inDomain: "local.")
      }
    case "stopBrowsing": stopBrowsing()
    case "advertise":
      guard let options = call.arguments as? [String: Any],
            let name = options["name"] as? String, name.hasPrefix("optima-"),
            let port = options["port"] as? Int, (1...65535).contains(port) else {
        result(FlutterError(code: "conferenceUnavailable", message: nil, details: nil)); return
      }
      stopAdvertising()
      let service = NetService(domain: "local.", type: type, name: name, port: Int32(port))
      service.delegate = self
      publisher = service
      service.publish(options: .noAutoRename)
    case "stopAdvertising": stopAdvertising()
    default: result(FlutterMethodNotImplemented); return
    }
    result(nil)
  }

  private func stopAdvertising() {
    let service = publisher
    publisher = nil
    service?.stop()
  }

  private func stopBrowsing() {
    let finder = browser
    browser = nil
    finder?.stop()
    let services = visible.values
    visible.removeAll()
    for service in services { service.stop() }
  }

  func netServiceBrowser(_ finder: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
    guard browser === finder, service.name.hasPrefix("optima-"), service.name != publisher?.name else { return }
    visible[service.name]?.stop()
    visible[service.name] = service
    service.delegate = self
    service.resolve(withTimeout: 6)
  }

  func netServiceBrowser(_ finder: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
    guard browser === finder, let previous = visible.removeValue(forKey: service.name) else { return }
    previous.stop()
    channel.invokeMethod("lost", arguments: service.name)
  }

  func netServiceBrowser(_ finder: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
    guard browser === finder else { return }
    stopBrowsing()
    channel.invokeMethod("discoveryFailed", arguments: "browse")
  }

  func netService(_ service: NetService, didNotPublish errorDict: [String: NSNumber]) {
    guard publisher === service else { return }
    stopAdvertising()
    channel.invokeMethod("discoveryFailed", arguments: "advertise")
  }

  func netServiceDidResolveAddress(_ service: NetService) {
    guard visible[service.name] === service,
          let host = service.addresses?.compactMap(ipv4).first else { return }
    channel.invokeMethod("found", arguments: ["name": service.name, "host": host, "port": service.port])
  }

  private func ipv4(_ address: Data) -> String? {
    var value = sockaddr_in()
    guard address.count >= MemoryLayout<sockaddr_in>.size else { return nil }
    _ = address.withUnsafeBytes { source in
      memcpy(&value, source.baseAddress!, MemoryLayout<sockaddr_in>.size)
    }
    guard value.sin_family == sa_family_t(AF_INET) else { return nil }
    var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
    guard inet_ntop(AF_INET, &value.sin_addr, &text, socklen_t(text.count)) != nil else { return nil }
    return String(cString: text)
  }
}

final class OptimaChatMedia: NSObject, UIDocumentPickerDelegate,
  PHPickerViewControllerDelegate, QLPreviewControllerDataSource, AVAudioPlayerDelegate
{
  private let files = FileManager.default
  private let audioFinished: (String) -> Void
  private var picking: (kind: String, result: FlutterResult)?
  private var previewURL: URL?
  private var player: AVAudioPlayer?
  private var playingKey: String?
  private var recorder: AVAudioRecorder?
  private var recordingURL: URL?
  private var askingForMicrophone = false

  init(audioFinished: @escaping (String) -> Void) {
    self.audioFinished = audioFinished
    super.init()
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(didEnterBackground(_:)),
      name: UIApplication.didEnterBackgroundNotification,
      object: nil
    )
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  @objc private func didEnterBackground(_ notification: Notification) {
    stopPlayer()
    discardRecording()
  }

  static func presenter() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    guard var controller = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
      return nil
    }
    while let presented = controller.presentedViewController { controller = presented }
    return controller
  }

  private var directory: URL {
    files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("optima-chat", isDirectory: true)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) -> Bool {
    switch call.method {
    case "attachmentDirectory":
      result(directory.path)
    case "pickAttachment":
      pick(call.arguments as? String, result: result)
    case "discardAttachment":
      if let url = resolve(call.arguments as? String) { try? files.removeItem(at: url) }
      result(nil)
    case "openAttachment":
      let arguments = call.arguments as? [String: Any]
      open(arguments?["storageKey"] as? String, result: result)
    case "playAttachment":
      play(call.arguments as? String, result: result)
    case "stopAudio":
      stopPlayer()
      result(nil)
    case "beginVoice":
      beginVoice(result)
    case "finishVoice":
      finishVoice(keep: (call.arguments as? Bool) == true, result: result)
    default:
      return false
    }
    return true
  }

  private func resolve(_ key: String?) -> URL? {
    guard let key, key.range(of: #"^[a-f0-9-]{36}(\.[a-z0-9]{1,12})?$"#, options: .regularExpression) != nil else {
      return nil
    }
    return directory.appendingPathComponent(key)
  }

  private func newFile(extension ext: String) throws -> URL {
    try files.createDirectory(at: directory, withIntermediateDirectories: true)
    let lower = ext.lowercased()
    let suffix = lower.range(of: #"^[a-z0-9]{1,12}$"#, options: .regularExpression) == nil ? "" : "." + lower
    return directory.appendingPathComponent(UUID().uuidString.lowercased() + suffix)
  }

  private func metadata(_ url: URL, name: String, kind: String, mime: String) -> [String: Any] {
    let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    return [
      "storageKey": url.lastPathComponent,
      "name": String(name.prefix(200)),
      "kind": kind,
      "mimeType": mime,
      "bytes": bytes,
    ]
  }

  private func importFile(_ url: URL, name: String?, kind: String, type: UTType? = nil) throws -> [String: Any] {
    let inputType = type ?? UTType(filenameExtension: url.pathExtension)
    let target = try newFile(extension: inputType?.preferredFilenameExtension ?? url.pathExtension)
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    do {
      try files.copyItem(at: url, to: target)
      return metadata(
        target,
        name: name ?? url.lastPathComponent,
        kind: kind,
        mime: inputType?.preferredMIMEType ?? "application/octet-stream"
      )
    } catch {
      try? files.removeItem(at: target)
      throw error
    }
  }

  private func pick(_ kind: String?, result: @escaping FlutterResult) {
    guard picking == nil, let kind, let presenter = Self.presenter() else {
      result(unavailable())
      return
    }
    switch kind {
    case "image":
      var configuration = PHPickerConfiguration()
      configuration.filter = .images
      configuration.selectionLimit = 1
      let picker = PHPickerViewController(configuration: configuration)
      picker.delegate = self
      picking = (kind, result)
      presenter.present(picker, animated: true)
    case "file", "audio":
      let picker = UIDocumentPickerViewController(
        forOpeningContentTypes: [kind == "audio" ? .audio : .item],
        asCopy: true
      )
      picker.allowsMultipleSelection = false
      picker.delegate = self
      picking = (kind, result)
      presenter.present(picker, animated: true)
    default:
      result(unavailable())
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let selection = picking
    picking = nil
    selection?.result(nil)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let selection = picking else { return }
    picking = nil
    guard let url = urls.first else {
      selection.result(nil)
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      let copied = try? self.importFile(url, name: nil, kind: selection.kind)
      DispatchQueue.main.async {
        if let copied { selection.result(copied) }
        else { selection.result(self.unavailable()) }
      }
    }
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    guard let selection = picking else { return }
    picking = nil
    guard let provider = results.first?.itemProvider else {
      selection.result(nil)
      return
    }
    let identifier = provider.registeredTypeIdentifiers.first { identifier in
      UTType(identifier)?.conforms(to: .image) == true
    } ?? UTType.image.identifier
    let name = provider.suggestedName
    provider.loadFileRepresentation(forTypeIdentifier: identifier) { url, _ in
      let copied = url.flatMap { try? self.importFile($0, name: name, kind: "image", type: UTType(identifier)) }
      DispatchQueue.main.async {
        if let copied { selection.result(copied) }
        else { selection.result(self.unavailable()) }
      }
    }
  }

  private func open(_ key: String?, result: FlutterResult) {
    guard let url = resolve(key), files.fileExists(atPath: url.path), let presenter = Self.presenter() else {
      result(unavailable())
      return
    }
    previewURL = url
    let preview = QLPreviewController()
    preview.dataSource = self
    presenter.present(preview, animated: true)
    result(nil)
  }

  func numberOfPreviewItems(in controller: QLPreviewController) -> Int { previewURL == nil ? 0 : 1 }

  func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
    (previewURL ?? directory) as NSURL
  }

  private func play(_ key: String?, result: FlutterResult) {
    guard let url = resolve(key), files.fileExists(atPath: url.path) else {
      result(unavailable())
      return
    }
    stopPlayer()
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback)
      try session.setActive(true)
      let audio = try AVAudioPlayer(contentsOf: url)
      audio.delegate = self
      player = audio
      playingKey = key
      if audio.play() {
        result(nil)
      } else {
        stopPlayer()
        result(unavailable())
      }
    } catch {
      stopPlayer()
      result(unavailable())
    }
  }

  func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    if self.player === player {
      let finished = playingKey
      stopPlayer()
      if let finished { audioFinished(finished) }
    }
  }

  private func stopPlayer() {
    let active = player
    player = nil
    playingKey = nil
    active?.stop()
    if active != nil && recorder == nil {
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
  }

  private func beginVoice(_ result: @escaping FlutterResult) {
    guard !askingForMicrophone && recorder == nil else {
      result(recordingFailed())
      return
    }
    askingForMicrophone = true
    let permission: (Bool) -> Void = { allowed in
      DispatchQueue.main.async {
        self.askingForMicrophone = false
        if allowed {
          self.startRecorder(result)
        } else {
          result(FlutterError(code: "microphoneDenied", message: nil, details: nil))
        }
      }
    }
    if #available(iOS 17.0, *) {
      AVAudioApplication.requestRecordPermission(completionHandler: permission)
    } else {
      AVAudioSession.sharedInstance().requestRecordPermission(permission)
    }
  }

  private func startRecorder(_ result: FlutterResult) {
    stopPlayer()
    do {
      let target = try newFile(extension: "m4a")
      recordingURL = target
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.record)
      try session.setActive(true)
      let audio = try AVAudioRecorder(url: target, settings: [
        AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
        AVSampleRateKey: 44100,
        AVNumberOfChannelsKey: 1,
        AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
      ])
      recorder = audio
      if audio.record() {
        result(nil)
      } else {
        discardRecording()
        result(recordingFailed())
      }
    } catch {
      discardRecording()
      result(recordingFailed())
    }
  }

  private func finishVoice(keep: Bool, result: FlutterResult) {
    guard let audio = recorder, let target = recordingURL else {
      if keep { result(recordingFailed()) } else { result(nil) }
      return
    }
    let duration = audio.currentTime
    recorder = nil
    recordingURL = nil
    audio.stop()
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    if !keep {
      try? files.removeItem(at: target)
      result(nil)
    } else if duration > 0 {
      result(metadata(target, name: "voice.m4a", kind: "voice", mime: "audio/mp4"))
    } else {
      try? files.removeItem(at: target)
      result(recordingFailed())
    }
  }

  private func discardRecording() {
    let audio = recorder
    let target = recordingURL
    recorder = nil
    recordingURL = nil
    audio?.stop()
    if let target { try? files.removeItem(at: target) }
    if audio != nil || target != nil {
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
  }

  private func unavailable() -> FlutterError {
    FlutterError(code: "attachmentUnavailable", message: nil, details: nil)
  }

  private func recordingFailed() -> FlutterError {
    FlutterError(code: "recordingFailed", message: nil, details: nil)
  }
}
final class OptimaLiveVoiceAudio {
  private let channel: FlutterMethodChannel
  private let playbackFormat = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
  private let recordingFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: false)!
  private var engine: AVAudioEngine?
  private var speaker: AVAudioPlayerNode?
  private var capturing = false
  private var pendingFrames = 0
  private var backgroundObserver: NSObjectProtocol?

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterMethodNotImplemented); return }
      self.handle(call, result: result)
    }
    backgroundObserver = NotificationCenter.default.addObserver(
      forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
    ) { [weak self] _ in
      self?.stop()
    }
  }

  deinit {
    if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    do {
      switch call.method {
      case "start":
        try start()
        result(nil)
      case "play":
        if let frame = call.arguments as? FlutterStandardTypedData { play(frame.data) }
        result(nil)
      case "microphone":
        if call.arguments as? Bool == true { microphone(result); return }
        stopCapture()
        result(nil)
      case "stop":
        stop()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    } catch {
      stop()
      result(unavailable())
    }
  }

  private func start() throws {
    stop()
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth])
    try session.setActive(true)
    let audio = AVAudioEngine()
    let output = AVAudioPlayerNode()
    engine = audio
    speaker = output
    audio.attach(output)
    audio.connect(output, to: audio.mainMixerNode, format: playbackFormat)
    try audio.start()
    output.play()
  }

  private func play(_ bytes: Data) {
    guard bytes.count == 640, pendingFrames < 8, let speaker,
          let buffer = AVAudioPCMBuffer(pcmFormat: playbackFormat, frameCapacity: 320),
          let samples = buffer.floatChannelData?[0] else { return }
    buffer.frameLength = 320
    bytes.withUnsafeBytes { data in
      for index in 0..<320 {
        let value = data.loadUnaligned(fromByteOffset: index * 2, as: Int16.self)
        samples[index] = Float(Int16(littleEndian: value)) / 32768
      }
    }
    pendingFrames += 1
    speaker.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self, weak speaker] _ in
      DispatchQueue.main.async {
        guard let self, self.speaker === speaker else { return }
        self.pendingFrames = max(0, self.pendingFrames - 1)
      }
    }
  }

  private func microphone(_ result: @escaping FlutterResult) {
    let answer: (Bool) -> Void = { [weak self] allowed in
      DispatchQueue.main.async {
        guard let self else { return }
        guard allowed else {
          result(FlutterError(code: "microphoneDenied", message: nil, details: nil))
          return
        }
        if self.startCapture() { result(nil) } else { result(self.unavailable()) }
      }
    }
    if #available(iOS 17.0, *) {
      AVAudioApplication.requestRecordPermission(completionHandler: answer)
    } else {
      AVAudioSession.sharedInstance().requestRecordPermission(answer)
    }
  }

  private func startCapture() -> Bool {
    if capturing { return true }
    guard let engine else { return false }
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.channelCount > 0, format.sampleRate > 0,
          let converter = AVAudioConverter(from: format, to: recordingFormat) else { return false }
    var pending = Data()
    input.installTap(onBus: 0, bufferSize: 960, format: format) { [weak self, weak engine] inputBuffer, _ in
      let capacity = AVAudioFrameCount(ceil(Double(inputBuffer.frameLength) * 16000 / format.sampleRate)) + 32
      guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) else { return }
      var sent = false
      let status = converter.convert(to: output, error: nil) { _, state in
        if sent {
          state.pointee = .noDataNow
          return nil
        }
        sent = true
        state.pointee = .haveData
        return inputBuffer
      }
      guard status != .error, let samples = output.int16ChannelData?[0] else { return }
      pending.append(Data(bytes: samples, count: Int(output.frameLength) * 2))
      while pending.count >= 640 {
        let frame = Data(pending.prefix(640))
        pending.removeFirst(640)
        DispatchQueue.main.async {
          guard let self, self.engine === engine, self.capturing else { return }
          self.channel.invokeMethod("pcm", arguments: FlutterStandardTypedData(bytes: frame))
        }
      }
    }
    capturing = true
    return true
  }

  private func stopCapture() {
    if capturing { engine?.inputNode.removeTap(onBus: 0) }
    capturing = false
  }

  private func stop() {
    stopCapture()
    speaker?.stop()
    engine?.stop()
    speaker = nil
    if engine != nil {
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    engine = nil
    pendingFrames = 0
  }

  private func unavailable() -> FlutterError {
    FlutterError(code: "voiceAudioUnavailable", message: nil, details: nil)
  }
}
