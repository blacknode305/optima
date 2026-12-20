import CoreLocation
import Flutter
import PhotosUI
import UIKit
import UserNotifications

private let optimaStockReminderID = "optima-stock-reminder"

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, PHPickerViewControllerDelegate, CLLocationManagerDelegate {
  private let stateKey = "optima-flutter-v1"
  private let messageID = "optima-unread"
  private let drivers: Set<String> = ["driver", "driver2"]
  private lazy var profiles = drivers.union([
    "supply", "supplyNurkena", "supplyGornyak", "supplyPrishakhtinsk", "supplySaran",
    "logistics", "development", "loader", "loader2", "loader3", "loader4", "loader5", "loader6",
  ])
  private let backups = OptimaBackupFiles()
  private var channel: FlutterMethodChannel?
  private var liveVoice: OptimaLiveVoiceAudio?
  private var conferenceDiscovery: OptimaConferenceDiscovery?
  private var pendingProfile: String?
  private var photoResult: FlutterResult?
  private lazy var chatMedia = OptimaChatMedia { [weak self] key in
    self?.channel?.invokeMethod("audioFinished", arguments: key)
  }
  private var locationResult: FlutterResult?
  private lazy var location: CLLocationManager = {
    let manager = CLLocationManager()
    manager.delegate = self
    return manager
  }()
  private lazy var messages = OptimaNotificationDelegate(messageID: messageID) { [weak self] profile in
    guard let self, self.profiles.contains(profile) else { return }
    self.pendingProfile = profile
    self.channel?.invokeMethod("openChats", arguments: profile)
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    let launched = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    UNUserNotificationCenter.current().delegate = messages
    return launched
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "com.blacknode.optima/device",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    self.channel = channel
    liveVoice = OptimaLiveVoiceAudio(channel: FlutterMethodChannel(
      name: "com.blacknode.optima/live-voice",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    ))
    conferenceDiscovery = OptimaConferenceDiscovery(channel: FlutterMethodChannel(
      name: "com.blacknode.optima/conference-discovery",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    ))
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "readState":
      result(UserDefaults.standard.string(forKey: stateKey))
    case "writeState":
      guard let value = call.arguments as? String else {
        result(FlutterError(code: "saveFailed", message: nil, details: nil))
        return
      }
      UserDefaults.standard.set(value, forKey: stateKey)
      result(nil)
    case "pickPhoto":
      pickPhoto(result)
    case "openWhatsApp":
      openWhatsApp(call.arguments as? String, result: result)
    case "notificationsEnabled":
      notificationsEnabled(result)
    case "requestNotifications":
      requestNotifications(result)
    case "locationEnabled":
      result(drivers.contains(call.arguments as? String ?? "") && locationAllowed)
    case "requestLocation":
      if drivers.contains(call.arguments as? String ?? "") {
        requestLocation(result)
      } else {
        result(FlutterError(code: "deviceUnavailable", message: nil, details: nil))
      }
    case "notifyMessages":
      postMessage(call.arguments, result: result)
    case "syncStockReminder":
      syncStockReminder(call.arguments, result: result)
    case "clearNotifications":
      let center = UNUserNotificationCenter.current()
      center.removeDeliveredNotifications(withIdentifiers: [messageID])
      center.removePendingNotificationRequests(withIdentifiers: [messageID])
      result(nil)
    case "pendingProfile":
      result(pendingProfile)
      pendingProfile = nil
    default:
      if !backups.handle(call, result: result) && !chatMedia.handle(call, result: result) {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private var locationAllowed: Bool {
    let status = location.authorizationStatus
    return status == .authorizedWhenInUse || status == .authorizedAlways
  }

  private func syncStockReminder(_ arguments: Any?, result: @escaping FlutterResult) {
    let payload = arguments as? [String: String] ?? [:]
    let center = UNUserNotificationCenter.current()
    guard let message = payload["message"], !message.isEmpty else {
      center.removePendingNotificationRequests(withIdentifiers: [optimaStockReminderID])
      center.removeDeliveredNotifications(withIdentifiers: [optimaStockReminderID])
      result(nil)
      return
    }
    let content = UNMutableNotificationContent()
    content.title = payload["title"] ?? "Optima"
    content.body = message
    content.sound = .default
    let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(minute: 0, second: 0), repeats: true)
    center.add(UNNotificationRequest(identifier: optimaStockReminderID, content: content, trigger: trigger)) { error in
      DispatchQueue.main.async {
        if let error {
          result(FlutterError(code: "deviceUnavailable", message: error.localizedDescription, details: nil))
        } else {
          result(nil)
        }
      }
    }
  }

  private func openWhatsApp(_ value: String?, result: @escaping FlutterResult) {
    let hosts: Set<String> = [
      "wa.me", "api.whatsapp.com", "chat.whatsapp.com", "www.whatsapp.com", "whatsapp.com", "web.whatsapp.com"
    ]
    guard let value, let link = URLComponents(string: value),
          link.scheme == "https", let host = link.host, hosts.contains(host),
          link.port == nil || link.port == 443,
          link.user == nil, link.password == nil, let url = link.url else {
      result(false)
      return
    }
    UIApplication.shared.open(url, options: [:]) { success in result(success) }
  }

  private func requestLocation(_ result: @escaping FlutterResult) {
    if location.authorizationStatus == .notDetermined {
      locationResult = result
      location.requestWhenInUseAuthorization()
      return
    }
    if let settings = URL(string: UIApplication.openSettingsURLString) {
      UIApplication.shared.open(settings)
    }
    result(locationAllowed)
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    guard manager.authorizationStatus != .notDetermined, let result = locationResult else { return }
    locationResult = nil
    result(locationAllowed)
  }

  private func pickPhoto(_ result: @escaping FlutterResult) {
    guard photoResult == nil, let presenter = OptimaChatMedia.presenter() else {
      result(FlutterError(code: "invalidPhoto", message: nil, details: nil))
      return
    }
    var config = PHPickerConfiguration()
    config.filter = .images
    config.selectionLimit = 1
    let picker = PHPickerViewController(configuration: config)
    photoResult = result
    picker.delegate = self
    presenter.present(picker, animated: true)
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    guard let result = photoResult else { return }
    photoResult = nil
    guard let provider = results.first?.itemProvider else {
      result(nil)
      return
    }
    provider.loadObject(ofClass: UIImage.self) { object, _ in
      DispatchQueue.main.async {
        guard let image = object as? UIImage,
              image.size.width > 0, image.size.height > 0,
              let jpeg = self.thumbnail(image) else {
          result(FlutterError(code: "invalidPhoto", message: nil, details: nil))
          return
        }
        result(FlutterStandardTypedData(bytes: jpeg))
      }
    }
  }

  private func thumbnail(_ image: UIImage) -> Data? {
    let side: CGFloat = 192
    let size = CGSize(width: side, height: side)
    let scale = side / min(image.size.width, image.size.height)
    let drawnWidth = image.size.width * scale
    let drawnHeight = image.size.height * scale
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(size: size, format: format)
    return renderer.jpegData(withCompressionQuality: 0.84) { context in
      UIColor.white.setFill()
      context.fill(CGRect(origin: .zero, size: size))
      image.draw(in: CGRect(
        x: (side - drawnWidth) / 2,
        y: (side - drawnHeight) / 2,
        width: drawnWidth,
        height: drawnHeight
      ))
    }
  }

  private func notificationsEnabled(_ result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      let allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
      DispatchQueue.main.async { result(allowed) }
    }
  }

  private func requestNotifications(_ result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { settings in
      if settings.authorizationStatus != .notDetermined {
        DispatchQueue.main.async {
          if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
          }
          result(settings.authorizationStatus == .authorized ||
                 settings.authorizationStatus == .provisional)
        }
      } else {
        center.requestAuthorization(options: [.alert, .sound, .badge]) { allowed, _ in
          DispatchQueue.main.async { result(allowed) }
        }
      }
    }
  }

  private func postMessage(_ arguments: Any?, result: @escaping FlutterResult) {
    guard let values = arguments as? [String: Any],
          let profile = values["profile"] as? String, profiles.contains(profile),
          let title = values["title"] as? String,
          let message = values["message"] as? String,
          let count = values["count"] as? Int, count > 0 else {
      result(false)
      return
    }
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = message
    content.sound = .default
    content.userInfo = ["profile": profile]
    let request = UNNotificationRequest(identifier: messageID, content: content, trigger: nil)
    UNUserNotificationCenter.current().add(request) { error in
      DispatchQueue.main.async { result(error == nil) }
    }
  }

}

private final class OptimaNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
  let messageID: String
  let open: (String) -> Void

  init(messageID: String, open: @escaping (String) -> Void) {
    self.messageID = messageID
    self.open = open
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if [messageID, optimaStockReminderID].contains(notification.request.identifier) {
      completionHandler([.banner, .list, .sound])
    } else {
      completionHandler([])
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if response.notification.request.identifier == messageID,
       let profile = response.notification.request.content.userInfo["profile"] as? String {
      DispatchQueue.main.async {
        self.open(profile)
        completionHandler()
      }
    } else {
      completionHandler()
    }
  }
}
