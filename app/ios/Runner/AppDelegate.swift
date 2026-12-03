import Flutter
import UIKit
import UserNotifications

/// Размытая крышка поверх окна, пока приложение неактивно: iOS делает снимок для переключателя
/// приложений в этот момент, и без крышки в нём остаются данные компании.
///
/// Крышка — `UIVisualEffectView` с системным блюром и лёгким слоем цвета фона поверх него: цвет карточек
/// остаётся размытыми пятнами, а текст и цифры не читаются. При «Уменьшить прозрачность» система сама
/// делает блюр сплошным, слой остаётся. Сила блюра — [PrivacyCover.blurIntensity]. Ставится синхронно и принудительно
/// отрисовывается до ответа системе (`layoutIfNeeded` и `CATransaction.flush()`); снимается мгновенно, без затухания.
enum PrivacyCover {
  static let tag = 0x5052_4956

  /// Подобран по отрисовке макета «Обзора» (жёлтая и зелёная карточки, крупный баланс; светлая и тёмная
  /// тема, 2026-11-06): `systemThickMaterial` со слоем 0.55 на светлом экране давал почти чистый белый, размытия
  /// не было видно. С `systemThinMaterial` и слоем 0.12 размытие видно в обеих темах, текст и сумма не читаются.
  static let blurStyle: UIBlurEffect.Style = .systemThinMaterial

  /// Сила блюра от 0 (нет) до 1 (полная сила материала [blurStyle]). Меньше 1 — через `UIViewPropertyAnimator`, остановленный на
  /// этой доле: радиус размытия растёт с долей. Условие важнее мягкости: текст и суммы в переключателе приложений не должны
  /// читаться; если при этом значении угадываются цифры, значение поднимают.
  static let blurIntensity: CGFloat = 0.6

  /// Непрозрачность слоя цвета фона поверх блюра. Больше 0.15 светлая тема сливается в белое.
  static let tintAlpha: CGFloat = 0.12

  /// Крышка: `UIVisualEffectView`, который держит аниматор силы блюра. Аниматор должен быть остановлен до освобождения,
  /// иначе UIKit падает на утверждении.
  final class CoverView: UIVisualEffectView {
    private var intensityAnimator: UIViewPropertyAnimator?

    /// Сила блюра, с которой собрана крышка (см. [PrivacyCover.blurIntensity]).
    let intensity: CGFloat

    /// Сила меньше 1 держится аниматором; при 1 эффект поставлен напрямую.
    var usesIntensityAnimator: Bool { intensityAnimator != nil }

    init(intensity: CGFloat) {
      self.intensity = intensity
      super.init(effect: nil)
      applyBlur(intensity: intensity)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { stopIntensityAnimator() }

    /// Сила 1 — обычный эффект без аниматора. Меньше — эффект ставится в блоке аниматора, который останавливается на
    /// доле `intensity`. Значение модели при этом полный блюр: если снимок системы окажется раньше, чем аниматор дойдёт
    /// до экрана, крышка получится сильнее, а не слабее.
    private func applyBlur(intensity: CGFloat) {
      let blur = UIBlurEffect(style: PrivacyCover.blurStyle)
      guard intensity < 1 else {
        effect = blur
        return
      }
      let animator = UIViewPropertyAnimator(duration: 1, curve: .linear) { [weak self] in
        self?.effect = blur
      }
      animator.pausesOnCompletion = true
      animator.fractionComplete = max(0, min(1, intensity))
      intensityAnimator = animator
    }

    private func stopIntensityAnimator() {
      guard let animator = intensityAnimator else { return }
      // Без этого освобождение остановленного аниматора роняет UIKit; `true` сразу переводит его в неактивное состояние.
      if animator.state == .active { animator.stopAnimation(true) }
      intensityAnimator = nil
    }
  }

  /// Ставит крышку на окно; повторный вызов вторую не добавляет. Крышка принудительно отрисовывается до возврата: система снимает
  /// снимок сразу после уведомления, и кадр без блюра в нём оказаться не должен.
  static func show(on window: UIWindow) {
    if window.viewWithTag(tag) != nil { return }
    let cover = CoverView(intensity: blurIntensity)
    cover.frame = window.bounds
    cover.tag = tag
    cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    cover.isUserInteractionEnabled = false
    cover.contentView.backgroundColor = UIColor.systemBackground.withAlphaComponent(tintAlpha)
    window.addSubview(cover)
    cover.setNeedsLayout()
    cover.layoutIfNeeded()
    window.layoutIfNeeded()
    CATransaction.flush()
  }

  /// Снимает крышку с окна, если она есть, мгновенно (без затухания и анимации). Повторный вызов безвреден.
  static func hide(from window: UIWindow) {
    window.viewWithTag(tag)?.removeFromSuperview()
  }

  /// Крышка нужна только окнам приложения (уровень `.normal`). Системные окна сцены (клавиатура,
  /// `UITextEffectsWindow` и подобные) стоят выше, и закрывать их нельзя: клавиатура исчезла бы
  /// и на экране ввода кода.
  static func isCoverable(_ window: UIWindow) -> Bool {
    window.windowLevel == .normal
  }

  /// Ставит крышку на все окна приложения из списка.
  static func show(in windows: [UIWindow]) {
    windows.filter(isCoverable).forEach(show(on:))
  }

  /// Снимает крышку со всех окон списка, в том числе с тех, что перестали быть окнами приложения.
  static func hide(in windows: [UIWindow]) {
    windows.forEach(hide(from:))
  }
}

/// Когда ставить и когда снимать крышку. Правило: блюр нужен, только пока на экране могут быть чувствительные данные
/// ([sensitive], его публикует Dart: экран кода, «Обзор», «Оплата истекла»). На экране блокировки, в заставке и в лоадере
/// «подключения» крышки нет вообще: системный диалог Face ID — тоже «уход из активного состояния», и без этого правила он
/// включал бы блюр поверх них.
///
/// Постановка:
/// - `deactivate` ставит крышку, только если [sensitive]; иначе не ставит (в том числе на диалоге Face ID).
/// - `setSensitive(true)` при уже неактивной сцене ставит крышку сразу (экран с данными собрался, пока диалог Face ID закрывается).
///
/// Снятие (этап 8Г): крышка, которую держит уход сцены в неактивное состояние, снимается только когда выполнены оба условия:
/// (а) сцена активна (`activate`), (б) Dart подтвердил, что кадр текущего экрана показан (`screenShown`: не меньше двух кадров
/// после смены экрана или возврата, приложение `resumed`). В каком порядке они придут, неважно: крышка уходит на втором из двух.
/// `setSensitive(false)` крышку, которую держит уход в фон, не снимает (только запоминает, что экран без данных): система считает
/// сцену активной позже, чем Flutter решает про блокировку, и пока сцена неактивна, под крышкой остаётся последний кадр Flutter,
/// то есть «Обзор» (журнал телефона: крышка уходила на 212 мс раньше `scene-activate`). Запасной тайм-аут после `activate`
/// ([defaultTimeout], 1,5 с) снимает крышку, если подтверждения нет: сбой канала не должен оставить её навсегда. Новый
/// `deactivate` сбрасывает подтверждение: то, что пришло до него, к новому уходу не относится. Подтверждение вне удержания
/// крышки (холодный старт, экран без данных) игнорируется.
final class PrivacyCoverGate {
  static let defaultTimeout: TimeInterval = 1.5

  private let timeout: TimeInterval
  private var windows: [UIWindow] = []
  private var fallback: DispatchWorkItem?

  /// Крышка поставлена и ещё не снята.
  private(set) var isHolding = false

  /// Сцена активна (после `activate`, до следующего `deactivate`).
  private(set) var isActive = false

  /// Dart подтвердил кадр, пока крышка держится; крышка уйдёт на `activate`, если сцена ещё неактивна.
  private(set) var isConfirmed = false

  /// На экране сейчас могут быть чувствительные данные. До первой публикации Dart (холодный старт) false.
  private(set) var sensitive = false

  /// Диагностика (`--dart-define=COVER_LOG=true`): события заставки уходят сюда, дальше в Dart. Без подписчика ничего не делает.
  var onEvent: ((String, String) -> Void)?

  init(timeout: TimeInterval = PrivacyCoverGate.defaultTimeout) {
    self.timeout = timeout
  }

  private func log(_ event: String, _ reason: String) { onEvent?(event, reason) }

  /// Dart сообщает, виден ли чувствительный экран.
  func setSensitive(_ value: Bool) {
    sensitive = value
    if value {
      // Сцена уже неактивна, а крышки нет: экран с данными собрался во время диалога Face ID. Окон до первого ухода нет (холодный старт).
      guard !isActive, !isHolding, !windows.isEmpty else { return }
      isHolding = true
      isConfirmed = false
      PrivacyCover.show(in: windows)
      log("placed", "sensitive")
    } else if isHolding {
      // Крышку держит уход в фон: снимают её только активная сцена и подтверждение кадра.
      log("kept", "not-sensitive")
    }
  }

  /// Сцена перестала быть активной: крышка ставится сразу и держится, если [sensitive]. Подтверждение кадра сбрасывается.
  func deactivate(windows: [UIWindow]) {
    cancelFallback()
    isActive = false
    isConfirmed = false
    self.windows = windows
    log("scene-deactivate", sensitive ? "sensitive" : "not-sensitive")
    guard sensitive else { return }
    isHolding = true
    PrivacyCover.show(in: windows)
    log("placed", "deactivate")
  }

  /// Сцена снова активна. Если подтверждение кадра уже пришло, крышка снимается сразу; иначе остаётся до подтверждения или
  /// запасного тайм-аута.
  func activate(windows: [UIWindow]) {
    cancelFallback()
    isActive = true
    self.windows = windows
    log("scene-activate", isHolding ? (isConfirmed ? "confirmed" : "holding") : "free")
    guard isHolding else {
      PrivacyCover.hide(in: windows)
      return
    }
    if isConfirmed {
      remove(reason: "confirmed-before-activate")
      return
    }
    let item = DispatchWorkItem { [weak self] in
      guard let self, self.isHolding else { return }
      self.log("fallback", "timeout")
      self.remove(reason: "timeout")
    }
    fallback = item
    DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: item)
  }

  /// Dart подтвердил, что кадр текущего экрана показан. Крышка держится и сцена активна: снимается сразу; сцена ещё неактивна:
  /// подтверждение запоминается, крышка снимется на `activate`. Крышка не держится: ничего не делает.
  func screenShown() {
    guard isHolding else {
      log("screen-shown", "free")
      return
    }
    isConfirmed = true
    log("screen-shown", isActive ? "active" : "inactive")
    if isActive { remove(reason: "confirmed") }
  }

  private func remove(reason: String) {
    cancelFallback()
    isHolding = false
    isConfirmed = false
    PrivacyCover.hide(in: windows)
    log("removed", reason)
  }

  private func cancelFallback() {
    fallback?.cancel()
    fallback = nil
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var coverObservers: [NSObjectProtocol] = []
  private let coverGate = PrivacyCoverGate()
  private var coverChannel: FlutterMethodChannel?

  /// Имя канала совпадает с `lib/app/privacy_cover_channel.dart`.
  static let coverChannelName = "com.ibrahim.assistant/privacy_cover"

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    installPrivacyCover()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    installCoverChannel(engineBridge.pluginRegistry)
    installRemindersChannel(engineBridge.pluginRegistry)
  }

  /// Flutter сообщает, виден ли чувствительный экран (`setSensitive`), и что кадр текущего экрана показан (`screenShown`).
  private func installCoverChannel(_ registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "PrivacyCoverChannel") else { return }
    let channel = FlutterMethodChannel(
      name: AppDelegate.coverChannelName, binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [coverGate] call, result in
      if call.method == "setSensitive" {
        guard let value = call.arguments as? Bool else {
          result(FlutterError(code: "bad_arguments", message: "ожидается Bool", details: nil))
          return
        }
        coverGate.setSensitive(value)
        result(nil)
      } else if call.method == "setLogging" {
        // Только с флагом COVER_LOG: события заставки уходят в Dart методом `coverEvent`. Ответ — время устройства, мс.
        let on = (call.arguments as? Bool) ?? false
        coverGate.onEvent = on ? { [weak self] event, reason in self?.sendCoverEvent(event, reason) } : nil
        result(AppDelegate.uptimeMs())
      } else if call.method == "screenShown" {
        // Dart: кадр текущего экрана показан (приложение активно, прошло не меньше двух кадров).
        coverGate.screenShown()
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    coverChannel = channel
  }

  private var remindersChannel: FlutterMethodChannel?

  /// Локальные напоминания о сроках (настройка «Напоминания о сроках»). Имя канала совпадает с
  /// `lib/core/notifications/reminder_scheduler.dart`. Приложение ставит и снимает только свои уведомления (идентификаторы с
  /// префиксом [RemindersChannel.prefix]); серверных push нет.
  private func installRemindersChannel(_ registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "RemindersChannel") else { return }
    let channel = FlutterMethodChannel(
      name: RemindersChannel.name, binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      RemindersChannel.handle(call, result)
    }
    remindersChannel = channel
  }

  static func uptimeMs() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }

  private func sendCoverEvent(_ event: String, _ reason: String) {
    coverChannel?.invokeMethod(
      "coverEvent", arguments: ["event": event, "reason": reason, "ms": AppDelegate.uptimeMs()])
  }

  /// Подписка на уведомления сцены, а не переопределение методов `FlutterSceneDelegate`: так Flutter
  /// по-прежнему получает все события жизненного цикла (от них зависит повторная блокировка).
  /// `queue: nil` — крышка ставится синхронно, до снимка системы.
  private func installPrivacyCover() {
    let center = NotificationCenter.default
    let gate = coverGate
    coverObservers = [
      center.addObserver(forName: UIScene.willDeactivateNotification, object: nil, queue: nil) { note in
        guard let scene = note.object as? UIWindowScene else { return }
        gate.deactivate(windows: scene.windows)
      },
      center.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: nil) { note in
        guard let scene = note.object as? UIWindowScene else { return }
        gate.activate(windows: scene.windows)
      },
    ]
  }
}

/// Нативная сторона локальных напоминаний: `requestPermission`, `schedule`, `cancelAll`. Все вызовы идут с главного потока Flutter.
enum RemindersChannel {
  static let name = "com.ibrahim.assistant/reminders"

  /// Префикс идентификаторов: чужие уведомления (если появятся) не трогаем.
  static let prefix = "niysa.reminder."

  static func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let center = UNUserNotificationCenter.current()
    switch call.method {
    case "requestPermission":
      center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
        DispatchQueue.main.async { result(granted ? "granted" : "denied") }
      }
    case "schedule":
      guard let list = call.arguments as? [[String: Any]] else {
        result(FlutterError(code: "bad_arguments", message: "ожидается список", details: nil))
        return
      }
      center.getNotificationSettings { settings in
        let allowed =
          settings.authorizationStatus == .authorized
          || settings.authorizationStatus == .provisional
        DispatchQueue.main.async {
          replacePending(center, with: allowed ? list : [])
          result(nil)
        }
      }
    case "cancelAll":
      replacePending(center, with: [])
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Снимает все свои запланированные уведомления и ставит переданные. Прошедшее время пропускается.
  private static func replacePending(_ center: UNUserNotificationCenter, with list: [[String: Any]]) {
    center.getPendingNotificationRequests { pending in
      let own = pending.map { $0.identifier }.filter { $0.hasPrefix(prefix) }
      center.removePendingNotificationRequests(withIdentifiers: own)
      for item in list {
        guard let id = item["id"] as? String, id.hasPrefix(prefix),
          let title = item["title"] as? String, let body = item["body"] as? String,
          let ms = (item["fireAtMs"] as? NSNumber)?.int64Value
        else { continue }
        let fire = Date(timeIntervalSince1970: Double(ms) / 1000)
        guard fire > Date() else { continue }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire)
        let trigger = UNCalendarNotificationTrigger(
          dateMatching: {
            var c = parts
            c.timeZone = TimeZone(secondsFromGMT: 0)
            return c
          }(), repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
      }
    }
  }
}
