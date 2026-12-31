import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var pendingStoryLink: String?
  private var remindersChannel: FlutterMethodChannel?
  private var companionAudio: CompanionAudio?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func rememberArrival(_ response: UNNotificationResponse) {
    guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
          response.notification.request.identifier.hasPrefix("arrival_"),
          let link = response.notification.request.content.userInfo["storyLink"] as? String,
          !link.isEmpty, link != pendingStoryLink else { return }
    pendingStoryLink = link
    remindersChannel?.invokeMethod("arrivalTapped", arguments: nil)
  }

  private static func isReminder(_ request: UNNotificationRequest) -> Bool {
    let id = request.identifier
    return id.hasPrefix("arrival_") || id.hasPrefix("daily_") || id.hasPrefix("goal_")
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if Self.isReminder(notification.request) {
      completionHandler([])
      return
    }
    super.userNotificationCenter(center, willPresent: notification, withCompletionHandler: completionHandler)
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if Self.isReminder(response.notification.request) {
      DispatchQueue.main.async {
        self.rememberArrival(response)
        completionHandler()
      }
      return
    }
    super.userNotificationCenter(center, didReceive: response, withCompletionHandler: completionHandler)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CompanionReminders") else { return }
    companionAudio = CompanionAudio(registrar: registrar)
    let channel = FlutterMethodChannel(name: "pickstarpet/reminders", binaryMessenger: registrar.messenger())
    remindersChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "takeArrival" {
        let link = self?.pendingStoryLink
        self?.pendingStoryLink = nil
        result(link)
        return
      }
      guard let args = call.arguments as? [String: Any], let id = args["id"] as? String else {
        result(FlutterError(code: "arguments", message: "提醒参数无效", details: nil))
        return
      }
      let center = UNUserNotificationCenter.current()
      if call.method == "openSettings" {
        let link: String
        if #available(iOS 16.0, *) {
          link = UIApplication.openNotificationSettingsURLString
        } else {
          link = UIApplication.openSettingsURLString
        }
        guard let url = URL(string: link) else { result(false); return }
        UIApplication.shared.open(url, options: [:]) { result($0) }
        return
      }
      if call.method == "authorize" {
        center.requestAuthorization(options: [.alert, .sound]) { allowed, _ in
          DispatchQueue.main.async { result(allowed) }
        }
        return
      }
      if call.method == "status" {
        center.getNotificationSettings { settings in
          DispatchQueue.main.async { result(Self.canNotify(settings)) }
        }
        return
      }
      if call.method == "cancel" {
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
        result(nil)
        return
      }
      guard call.method == "schedule" else { result(FlutterMethodNotImplemented); return }
      center.getNotificationSettings { settings in
        guard Self.canNotify(settings) else { DispatchQueue.main.async { result(false) }; return }
        let content = UNMutableNotificationContent()
        content.title = "拾星小宠"
        content.sound = .default
        let trigger: UNNotificationTrigger
        if let arrival = args["arrival"] as? NSNumber {
          if id.hasPrefix("arrival_"), let link = args["storyLink"] as? String {
            content.userInfo = ["storyLink": link]
          }
          content.body = id.hasPrefix("goal_")
            ? "有一件小事等着你，方便时来看看吧。"
            : "伙伴回来啦，带回了一段旅行故事。"
          let delay = arrival.doubleValue / 1000 - Date().timeIntervalSince1970
          guard delay > 0 else { DispatchQueue.main.async { result(false) }; return }
          trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, delay), repeats: false)
        } else if let hour = args["hour"] as? Int, let minute = args["minute"] as? Int {
          content.body = "今天有什么想为自己做的小事？"
          trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: hour, minute: minute), repeats: true)
        } else { DispatchQueue.main.async { result(false) }; return }
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { error in
          DispatchQueue.main.async { result(error == nil) }
        }
      }
    }
    if pendingStoryLink != nil {
      channel.invokeMethod("arrivalTapped", arguments: nil)
    }
  }

  private static func canNotify(_ settings: UNNotificationSettings) -> Bool {
    switch settings.authorizationStatus {
    case .authorized, .provisional, .ephemeral: return true
    default: return false
    }
  }
}
