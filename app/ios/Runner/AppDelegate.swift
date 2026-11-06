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

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var coverObservers: [NSObjectProtocol] = []

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    installPrivacyCover()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }

  /// Подписка на уведомления сцены, а не переопределение методов `FlutterSceneDelegate`: так Flutter
  /// по-прежнему получает все события жизненного цикла (от них зависит повторная блокировка).
  /// `queue: nil` — крышка ставится синхронно, до снимка системы.
  private func installPrivacyCover() {
    let center = NotificationCenter.default
    coverObservers = [
      center.addObserver(forName: UIScene.willDeactivateNotification, object: nil, queue: nil) { note in
        guard let scene = note.object as? UIWindowScene else { return }
        PrivacyCover.show(in: scene.windows)
      },
      center.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: nil) { note in
        guard let scene = note.object as? UIWindowScene else { return }
        PrivacyCover.hide(in: scene.windows)
      },
    ]
  }
}
