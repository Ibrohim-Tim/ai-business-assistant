import Flutter
import UIKit

/// Размытая крышка поверх окна, пока приложение неактивно: iOS делает снимок для переключателя
/// приложений в этот момент, и без крышки в нём остаются данные компании.
///
/// Крышка — `UIVisualEffectView` с плотным системным блюром и полупрозрачным слоем цвета фона поверх
/// него: блюр один не скрывает цвет и контуры крупных блоков (жёлтая или зелёная карточка), слой цвета
/// их приглушает. При «Уменьшить прозрачность» система сама делает блюр сплошным, слой остаётся.
enum PrivacyCover {
  static let tag = 0x5052_4956

  /// Самый плотный из системных материалов для этой задачи. Подобран по отрисовке макета «Обзора» (жёлтая и
  /// зелёная карточки, крупный баланс; светлая и тёмная тема): `systemThickMaterial` скрывает цвет блоков
  /// сильнее, чем `systemMaterial` и `systemChromeMaterial` (последний, вопреки названию, самый прозрачный).
  static let blurStyle: UIBlurEffect.Style = .systemThickMaterial

  /// Непрозрачность слоя цвета фона поверх блюра. При 0.55 карточки и баланс в обеих темах и при
  /// «Уменьшить прозрачность» не угадываются; без слоя цвет карточки ещё слегка заметен.
  static let tintAlpha: CGFloat = 0.55

  /// Ставит крышку на окно; повторный вызов вторую не добавляет.
  static func show(on window: UIWindow) {
    if window.viewWithTag(tag) != nil { return }
    let cover = UIVisualEffectView(effect: UIBlurEffect(style: blurStyle))
    cover.frame = window.bounds
    cover.tag = tag
    cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    cover.isUserInteractionEnabled = false
    cover.contentView.backgroundColor = UIColor.systemBackground.withAlphaComponent(tintAlpha)
    window.addSubview(cover)
  }

  /// Снимает крышку с окна, если она есть.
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

/// Когда снимать крышку. Система сообщает «сцена снова активна» раньше Flutter: Dart узнаёт о возврате позже и
/// решает про блокировку ещё позже, а всё это время на экране последний кадр Flutter, то есть данные.
/// Поэтому после `didActivate` крышка остаётся, пока Flutter не пришлёт `release` (после кадра с решением о
/// блокировке) или не сработает запасной тайм-аут: сбой канала не должен оставить крышку навсегда.
///
/// Держит крышку только то, что поставлено уходом из активного состояния: при холодном старте её нет.
final class PrivacyCoverGate {
  static let defaultTimeout: TimeInterval = 1.5

  private let timeout: TimeInterval
  private var windows: [UIWindow] = []
  private var fallback: DispatchWorkItem?

  /// Крышка поставлена уходом из активного состояния и ещё не снята.
  private(set) var isHolding = false

  /// Сцена активна (после `activate`, до следующего `deactivate`).
  private(set) var isActive = false

  init(timeout: TimeInterval = PrivacyCoverGate.defaultTimeout) {
    self.timeout = timeout
  }

  /// Сцена перестала быть активной: крышка ставится сразу и держится.
  func deactivate(windows: [UIWindow]) {
    cancelFallback()
    isActive = false
    isHolding = true
    self.windows = windows
    PrivacyCover.show(in: windows)
  }

  /// Сцена снова активна. Если крышку ставил `deactivate`, она остаётся до `release` или тайм-аута.
  func activate(windows: [UIWindow]) {
    cancelFallback()
    isActive = true
    guard isHolding else {
      PrivacyCover.hide(in: windows)
      return
    }
    self.windows = windows
    let item = DispatchWorkItem { [weak self] in self?.release() }
    fallback = item
    DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: item)
  }

  /// Снимает крышку. Запоздавший вызов, пришедший после нового ухода из активного состояния, игнорируется:
  /// иначе крышка исчезла бы, пока приложение неактивно.
  func release() {
    guard isActive else { return }
    cancelFallback()
    PrivacyCover.hide(in: windows)
    windows = []
    isHolding = false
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
  }

  /// Flutter сообщает, что кадр после возврата нарисован и крышку можно снимать.
  private func installCoverChannel(_ registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "PrivacyCoverChannel") else { return }
    let channel = FlutterMethodChannel(
      name: AppDelegate.coverChannelName, binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [coverGate] call, result in
      if call.method == "release" {
        coverGate.release()
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    coverChannel = channel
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
