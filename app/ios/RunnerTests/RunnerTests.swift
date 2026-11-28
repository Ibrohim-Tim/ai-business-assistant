import Flutter
import UIKit
import XCTest

@testable import Runner

class RunnerTests: XCTestCase {

  private func coverViews(in window: UIWindow) -> [UIView] {
    window.subviews.filter { $0.tag == PrivacyCover.tag }
  }

  private func makeWindow() -> UIWindow {
    UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
  }

  // MARK: - Вид крышки: блюр, как в 7Ж

  func testCoverIsAddedOnceAsBlurEffectView() throws {
    let window = makeWindow()
    PrivacyCover.show(on: window)
    PrivacyCover.show(on: window)

    let covers = coverViews(in: window)
    XCTAssertEqual(covers.count, 1)
    let cover = try XCTUnwrap(covers.first as? PrivacyCover.CoverView, "крышка должна быть блюром")
    XCTAssertTrue(cover is UIVisualEffectView)
    XCTAssertEqual(cover.frame, window.bounds)
    XCTAssertEqual(cover.alpha, 1)
    XCTAssertTrue(cover.effect is UIBlurEffect, "эффект блюра")
  }

  func testBlurStyleAndTintAreFromStageSevenZh() {
    XCTAssertEqual(PrivacyCover.blurStyle, .systemThinMaterial)
    XCTAssertEqual(PrivacyCover.tintAlpha, 0.12, accuracy: 0.0001)
    XCTAssertEqual(PrivacyCover.blurIntensity, 0.6, accuracy: 0.0001)
  }

  func testBlurIntensityIsInReasonableRange() {
    // Слабее 0.4 цифры крупной карточки угадываются, сильнее 0.8 разницы с полной силой почти нет.
    XCTAssertGreaterThanOrEqual(PrivacyCover.blurIntensity, 0.4)
    XCTAssertLessThanOrEqual(PrivacyCover.blurIntensity, 0.8)
  }

  func testCoverUsesIntensityAnimatorBelowOne() throws {
    let window = makeWindow()
    PrivacyCover.show(on: window)
    let cover = try XCTUnwrap(coverViews(in: window).first as? PrivacyCover.CoverView)
    XCTAssertEqual(cover.intensity, PrivacyCover.blurIntensity, accuracy: 0.0001)
    XCTAssertTrue(cover.usesIntensityAnimator)
  }

  func testFullIntensityHasNoAnimator() {
    let cover = PrivacyCover.CoverView(intensity: 1)
    XCTAssertFalse(cover.usesIntensityAnimator)
    XCTAssertTrue(cover.effect is UIBlurEffect)
  }

  func testCoverHasTintLayerAboveBlur() throws {
    let window = makeWindow()
    PrivacyCover.show(on: window)
    let cover = try XCTUnwrap(coverViews(in: window).first as? PrivacyCover.CoverView)
    var alpha: CGFloat = 0
    try XCTUnwrap(cover.contentView.backgroundColor).getRed(nil, green: nil, blue: nil, alpha: &alpha)
    XCTAssertEqual(alpha, PrivacyCover.tintAlpha, accuracy: 0.001)
  }

  func testCoverIsReleasedWithoutCrashAfterRemoval() {
    // Аниматор силы должен быть остановлен до освобождения крышки, иначе UIKit падает.
    let window = makeWindow()
    for _ in 0..<5 {
      PrivacyCover.show(on: window)
      PrivacyCover.hide(from: window)
    }
    XCTAssertEqual(coverViews(in: window).count, 0)
  }

  // Принудительная отрисовка: к моменту, когда система снимает снимок, крышка уже в окне и размечена.
  func testCoverIsLaidOutBeforeShowReturns() throws {
    let window = makeWindow()
    PrivacyCover.show(on: window)
    let cover = try XCTUnwrap(coverViews(in: window).first as? PrivacyCover.CoverView)
    XCTAssertEqual(cover.bounds.size, window.bounds.size, "размер выставлен до возврата")
    XCTAssertNotNil(cover.superview)
  }

  // Диагностика COVER_LOG: события заставки доходят до подписчика (поставлена, снята с причиной, сцена).
  func testCoverEventsAreReportedWhenSubscribed() {
    let gate = PrivacyCoverGate(timeout: 10)
    var events: [String] = []
    gate.onEvent = { event, reason in events.append("\(event):\(reason)") }
    let window = makeWindow()
    gate.setSensitive(true)
    gate.deactivate(windows: [window])
    gate.activate(windows: [window])
    gate.screenShown()
    XCTAssertEqual(events, [
      "scene-deactivate:sensitive", "placed:deactivate", "scene-activate:holding", "screen-shown:active",
      "removed:confirmed",
    ])
  }

  func testNoEventsWithoutSubscriber() {
    let gate = PrivacyCoverGate(timeout: 10)
    let window = makeWindow()
    gate.setSensitive(true)
    gate.deactivate(windows: [window])
    XCTAssertTrue(gate.isHolding)
    XCTAssertNil(gate.onEvent)
  }

  func testCoverIsOnTopOfContent() {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.addSubview(UIView(frame: window.bounds))
    PrivacyCover.show(on: window)
    XCTAssertEqual(window.subviews.last?.tag, PrivacyCover.tag)
  }

  func testCoverIsRemovedAndOtherViewsStay() {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    let content = UIView(frame: window.bounds)
    window.addSubview(content)

    PrivacyCover.show(on: window)
    PrivacyCover.hide(from: window)
    PrivacyCover.hide(from: window)

    XCTAssertEqual(coverViews(in: window).count, 0)
    XCTAssertEqual(window.subviews, [content])
  }

  private func window(level: UIWindow.Level) -> UIWindow {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.windowLevel = level
    return window
  }

  func testCoverGoesOnlyOnNormalLevelWindows() {
    let app = window(level: .normal)
    let alert = window(level: .alert)
    let statusBar = window(level: .statusBar)
    let above = window(level: UIWindow.Level(rawValue: 10_000))

    PrivacyCover.show(in: [app, alert, statusBar, above])

    XCTAssertEqual(coverViews(in: app).count, 1)
    XCTAssertEqual(coverViews(in: alert).count, 0)
    XCTAssertEqual(coverViews(in: statusBar).count, 0)
    XCTAssertEqual(coverViews(in: above).count, 0)
  }

  func testHideInClearsEveryWindowOfTheList() {
    let app = window(level: .normal)
    let other = window(level: .normal)
    let elevated = window(level: .alert)
    // Окно могло получить крышку, пока было окном приложения, и подняться уровнем после этого.
    PrivacyCover.show(on: elevated)

    PrivacyCover.show(in: [app, other])
    PrivacyCover.hide(in: [app, other, elevated])

    XCTAssertEqual(coverViews(in: app).count, 0)
    XCTAssertEqual(coverViews(in: other).count, 0)
    XCTAssertEqual(coverViews(in: elevated).count, 0)
  }

  // MARK: - PrivacyCoverGate: правило снятия (этап 8Г)
  //
  // Крышка, которую держит уход сцены в неактивное состояние, снимается, когда сцена активна И Dart подтвердил кадр (`screenShown`).
  // `setSensitive(false)` её не снимает. Запасной тайм-аут после `activate` остаётся.

  private func appWindow() -> UIWindow { window(level: .normal) }

  /// Gate с чувствительным экраном (Dart уже опубликовал `true`).
  private func sensitiveGate(timeout: TimeInterval = 60) -> PrivacyCoverGate {
    let gate = PrivacyCoverGate(timeout: timeout)
    gate.setSensitive(true)
    return gate
  }

  private func pause(_ seconds: TimeInterval) {
    let waited = expectation(description: "прошло \(seconds) с")
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { waited.fulfill() }
    wait(for: [waited], timeout: seconds + 2)
  }

  // Последовательность из журнала телефона: уход, смена на экран блокировки, setSensitive(false), и только потом scene-activate.
  func testNotSensitiveBeforeActivateDoesNotLiftCover() {
    let gate = sensitiveGate()
    let w = appWindow()
    gate.deactivate(windows: [w])
    gate.setSensitive(false)

    XCTAssertEqual(coverViews(in: w).count, 1, "setSensitive(false) не снимает крышку, пока сцена неактивна")
    XCTAssertTrue(gate.isHolding)
    XCTAssertFalse(gate.sensitive)

    gate.activate(windows: [w])

    XCTAssertEqual(coverViews(in: w).count, 1, "после activate без подтверждения кадра крышка держится")
    XCTAssertTrue(gate.isHolding)
  }

  func testNotSensitiveAfterActivateDoesNotLiftCoverEither() {
    let gate = sensitiveGate()
    let w = appWindow()
    gate.deactivate(windows: [w])
    gate.activate(windows: [w])
    gate.setSensitive(false)
    XCTAssertEqual(coverViews(in: w).count, 1, "активная сцена сама крышку не снимает, нужно подтверждение кадра")
    XCTAssertTrue(gate.isHolding)
  }

  func testCoverIsLiftedWhenSceneActiveAndScreenShown() {
    let gate = sensitiveGate()
    let w = appWindow()
    gate.deactivate(windows: [w])
    gate.setSensitive(false)
    gate.activate(windows: [w])
    gate.screenShown()

    XCTAssertEqual(coverViews(in: w).count, 0)
    XCTAssertFalse(gate.isHolding)
    XCTAssertFalse(gate.isConfirmed)
  }

  func testScreenShownBeforeActivateWaitsForActivate() {
    let gate = sensitiveGate()
    let w = appWindow()
    gate.deactivate(windows: [w])
    gate.screenShown()

    XCTAssertTrue(gate.isConfirmed)
    XCTAssertEqual(coverViews(in: w).count, 1, "сцена ещё неактивна: подтверждение крышку не снимает")

    gate.activate(windows: [w])

    XCTAssertEqual(coverViews(in: w).count, 0, "на activate подтверждение уже есть: крышка уходит сразу, без таймера")
    XCTAssertFalse(gate.isHolding)
  }

  func testActivateBeforeScreenShownWaitsForScreenShown() {
    let gate = sensitiveGate()
    let w = appWindow()
    gate.deactivate(windows: [w])
    gate.activate(windows: [w])
    XCTAssertEqual(coverViews(in: w).count, 1)

    gate.screenShown()

    XCTAssertEqual(coverViews(in: w).count, 0)
    XCTAssertFalse(gate.isHolding)
  }

  func testNewDeactivateResetsConfirmation() {
    let gate = sensitiveGate()
    let w = appWindow()
    gate.deactivate(windows: [w])
    gate.screenShown()
    // Приложение снова ушло до activate: прежнее подтверждение относилось к прошлому уходу.
    gate.deactivate(windows: [w])
    XCTAssertFalse(gate.isConfirmed)

    gate.activate(windows: [w])

    XCTAssertEqual(coverViews(in: w).count, 1, "подтверждение до нового ухода крышку не снимает")
    XCTAssertTrue(gate.isHolding)
  }

  func testScreenShownWithoutHoldingIsIgnoredAndNotRemembered() {
    // Холодный старт, экран без данных, уже снята: подтверждение ничего не запоминает, иначе оно сняло бы следующую крышку.
    let gate = sensitiveGate()
    let w = appWindow()
    gate.screenShown()
    XCTAssertFalse(gate.isConfirmed)

    gate.deactivate(windows: [w])
    gate.activate(windows: [w])

    XCTAssertEqual(coverViews(in: w).count, 1, "прежнее подтверждение не должно снять новую крышку")
    XCTAssertTrue(gate.isHolding)
  }

  func testRepeatedScreenShownIsHarmless() {
    let gate = sensitiveGate()
    let w = appWindow()
    gate.deactivate(windows: [w])
    gate.activate(windows: [w])
    gate.screenShown()
    gate.screenShown()
    gate.screenShown()
    XCTAssertEqual(coverViews(in: w).count, 0)
    XCTAssertFalse(gate.isHolding)
    XCTAssertFalse(gate.isConfirmed)
  }

  // Возврат без блокировки (меньше 5 минут): экран тот же, подтверждение приходит после activate.
  func testReturnWithoutLockLiftsOnConfirmation() {
    let gate = sensitiveGate()
    let w = appWindow()
    gate.deactivate(windows: [w])
    gate.activate(windows: [w])
    XCTAssertEqual(coverViews(in: w).count, 1, "до подтверждения «Обзор» закрыт")
    gate.screenShown()
    XCTAssertEqual(coverViews(in: w).count, 0)
  }

  // MARK: Запасной тайм-аут

  func testCoverIsRemovedByFallbackTimeoutWithoutConfirmation() {
    let gate = sensitiveGate(timeout: 0.05)
    let w = appWindow()
    gate.deactivate(windows: [w])
    gate.activate(windows: [w])
    XCTAssertEqual(coverViews(in: w).count, 1)

    let removed = expectation(description: "запасной тайм-аут снял крышку")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
      if self.coverViews(in: w).isEmpty { removed.fulfill() }
    }
    wait(for: [removed], timeout: 2)
    XCTAssertFalse(gate.isHolding)
  }

  func testFallbackDoesNotStartBeforeActivate() {
    let gate = sensitiveGate(timeout: 0.05)
    let w = appWindow()
    gate.deactivate(windows: [w])
    pause(0.3)
    XCTAssertEqual(coverViews(in: w).count, 1, "пока сцена неактивна, тайм-аут не идёт")
  }

  func testConfirmationCancelsFallback() {
    let gate = sensitiveGate(timeout: 0.05)
    let w = appWindow()
    gate.deactivate(windows: [w])
    gate.activate(windows: [w])
    gate.screenShown()
    // Новая крышка после нового ухода: старый тайм-аут не должен её снять.
    gate.deactivate(windows: [w])
    pause(0.3)
    XCTAssertEqual(coverViews(in: w).count, 1)
    XCTAssertTrue(gate.isHolding)
  }

  func testSecondDeactivateCancelsPendingFallback() {
    let gate = sensitiveGate(timeout: 0.05)
    let w = appWindow()
    gate.deactivate(windows: [w])
    gate.activate(windows: [w])
    gate.deactivate(windows: [w])
    pause(0.3)
    XCTAssertEqual(coverViews(in: w).count, 1, "пока приложение неактивно, тайм-аут крышку не снимает")
  }

  // MARK: Холодный старт и экраны без данных

  func testActivateWithoutDeactivateHoldsNothing() {
    let gate = sensitiveGate()
    let w = appWindow()
    // Холодный старт: крышки нет, и держать нечего; случайно оставшаяся крышка снимается сразу.
    PrivacyCover.show(on: w)

    gate.activate(windows: [w])

    XCTAssertEqual(coverViews(in: w).count, 0)
    XCTAssertFalse(gate.isHolding)
  }

  func testColdStartIsNotSensitive() {
    XCTAssertFalse(PrivacyCoverGate(timeout: 60).sensitive)
  }

  func testDeactivateWithoutSensitiveDoesNotCover() {
    // Экран блокировки, лоадер, Face ID: диалог системы — «уход из активного состояния», но крышки нет.
    let gate = PrivacyCoverGate(timeout: 60)
    let w = appWindow()
    gate.deactivate(windows: [w])
    XCTAssertEqual(coverViews(in: w).count, 0)
    XCTAssertFalse(gate.isHolding)
    gate.screenShown()
    gate.activate(windows: [w])
    XCTAssertEqual(coverViews(in: w).count, 0)
    XCTAssertFalse(gate.isHolding)
  }

  func testDeactivateWithSensitiveCovers() {
    let gate = PrivacyCoverGate(timeout: 60)
    let w = appWindow()
    gate.setSensitive(true)
    gate.deactivate(windows: [w])
    XCTAssertEqual(coverViews(in: w).count, 1)
    XCTAssertTrue(gate.isHolding)
  }

  func testNoFallbackWithoutSensitive() {
    let gate = PrivacyCoverGate(timeout: 0.05)
    let w = appWindow()
    gate.deactivate(windows: [w])
    gate.activate(windows: [w])
    XCTAssertFalse(gate.isHolding)
    XCTAssertEqual(coverViews(in: w).count, 0)
  }

  // MARK: Экран с данными собрался во время диалога Face ID

  func testSensitiveWhileInactiveCoversAtOnceAndWaitsForConfirmation() {
    let gate = PrivacyCoverGate(timeout: 60)
    let w = appWindow()
    gate.deactivate(windows: [w])
    XCTAssertEqual(coverViews(in: w).count, 0)

    gate.setSensitive(true)

    XCTAssertEqual(coverViews(in: w).count, 1)
    XCTAssertTrue(gate.isHolding)
    XCTAssertFalse(gate.isConfirmed)
    gate.activate(windows: [w])
    XCTAssertEqual(coverViews(in: w).count, 1, "после activate держится до подтверждения кадра")
    gate.screenShown()
    XCTAssertEqual(coverViews(in: w).count, 0)
  }

  func testSensitiveWhileInactiveResetsEarlierConfirmation() {
    let gate = PrivacyCoverGate(timeout: 60)
    let w = appWindow()
    gate.deactivate(windows: [w])
    gate.screenShown()
    gate.setSensitive(true)
    XCTAssertFalse(gate.isConfirmed, "подтверждение до постановки крышки к ней не относится")
    gate.activate(windows: [w])
    XCTAssertEqual(coverViews(in: w).count, 1)
  }

  func testSensitiveWhileActiveDoesNotCover() {
    let gate = PrivacyCoverGate(timeout: 60)
    let w = appWindow()
    gate.activate(windows: [w])
    gate.setSensitive(true)
    XCTAssertEqual(coverViews(in: w).count, 0)
    XCTAssertFalse(gate.isHolding)
  }

  func testSensitiveBeforeAnyWindowsDoesNotCover() {
    // Холодный старт: сцена ещё не активна и окон нет; крышка не «держится» впустую.
    let gate = PrivacyCoverGate(timeout: 60)
    gate.setSensitive(true)
    XCTAssertFalse(gate.isHolding)
  }

  func testSensitiveTwiceKeepsOneCover() {
    let gate = PrivacyCoverGate(timeout: 60)
    let w = appWindow()
    gate.deactivate(windows: [w])
    gate.setSensitive(true)
    gate.setSensitive(true)
    XCTAssertEqual(coverViews(in: w).count, 1)
  }

  func testRepeatedHideIsHarmless() {
    let gate = sensitiveGate()
    let w = appWindow()
    gate.deactivate(windows: [w])
    gate.activate(windows: [w])
    gate.screenShown()
    PrivacyCover.hide(from: w)
    PrivacyCover.hide(in: [w])
    XCTAssertEqual(coverViews(in: w).count, 0)
  }

  func testEventsOfTheJournalSequenceKeepOrder() {
    // hidden, inactive, смена на экран блокировки, setSensitive(false), scene-activate, подтверждение кадра.
    let gate = sensitiveGate()
    var events: [String] = []
    gate.onEvent = { event, reason in events.append("\(event):\(reason)") }
    let w = appWindow()
    gate.deactivate(windows: [w])
    gate.setSensitive(false)
    gate.activate(windows: [w])
    gate.screenShown()
    XCTAssertEqual(events, [
      "scene-deactivate:sensitive", "placed:deactivate", "kept:not-sensitive", "scene-activate:holding",
      "screen-shown:active", "removed:confirmed",
    ])
  }
}
