import Flutter
import UIKit
import XCTest

@testable import Runner

class RunnerTests: XCTestCase {

  private func coverViews(in window: UIWindow) -> [UIView] {
    window.subviews.filter { $0.tag == PrivacyCover.tag }
  }

  func testCoverIsAddedOnceAsBlurWithTint() throws {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    PrivacyCover.show(on: window)
    PrivacyCover.show(on: window)

    let covers = coverViews(in: window)
    XCTAssertEqual(covers.count, 1)
    let cover = try XCTUnwrap(covers.first as? UIVisualEffectView, "крышка должна быть UIVisualEffectView")
    XCTAssertEqual(cover.frame, window.bounds)
    XCTAssertEqual(cover.alpha, 1)
    XCTAssertTrue(cover.effect is UIBlurEffect)

    // Слой цвета фона поверх блюра: блюр один не скрывает цвет и контуры крупных блоков.
    let tint = try XCTUnwrap(cover.contentView.backgroundColor, "нет слоя цвета поверх блюра")
    let alpha = tint.resolvedColor(with: window.traitCollection).cgColor.alpha
    XCTAssertEqual(alpha, 0.12, accuracy: 0.001)
  }

  // Решение пользователя (2026-11-06), записано отдельно от кода: более тонкий материал и слой цвета
  // 0.10–0.15, чтобы размытие было видно (при `systemThickMaterial` и 0.55 экран выглядел сплошной белой
  // заливкой); подобрано по отрисовке макета «Обзора», см. комментарии в AppDelegate.swift.
  func testSpecifiedBlurStyleAndTintRange() {
    XCTAssertEqual(PrivacyCover.blurStyle, .systemThinMaterial)
    XCTAssertGreaterThanOrEqual(PrivacyCover.tintAlpha, 0.10)
    XCTAssertLessThanOrEqual(PrivacyCover.tintAlpha, 0.15)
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

  // MARK: - PrivacyCoverGate: крышка остаётся после возврата, пока Flutter не подтвердит кадр

  private func appWindow() -> UIWindow { window(level: .normal) }

  func testCoverStaysAfterActivateUntilReleased() {
    let gate = PrivacyCoverGate(timeout: 60)
    let w = appWindow()

    gate.deactivate(windows: [w])
    gate.activate(windows: [w])

    XCTAssertEqual(coverViews(in: w).count, 1, "после didActivate крышка должна остаться")
    XCTAssertTrue(gate.isHolding)

    gate.release()

    XCTAssertEqual(coverViews(in: w).count, 0)
    XCTAssertFalse(gate.isHolding)
  }

  func testCoverIsRemovedByFallbackTimeout() {
    let gate = PrivacyCoverGate(timeout: 0.05)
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

  func testReleaseCancelsFallbackSoItCannotFireLater() {
    let gate = PrivacyCoverGate(timeout: 0.05)
    let w = appWindow()
    gate.deactivate(windows: [w])
    gate.activate(windows: [w])
    gate.release()
    // Новая деактивация после release: старый тайм-аут не должен снять новую крышку.
    gate.deactivate(windows: [w])

    let waited = expectation(description: "прошло больше тайм-аута")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { waited.fulfill() }
    wait(for: [waited], timeout: 2)

    XCTAssertEqual(coverViews(in: w).count, 1)
    XCTAssertTrue(gate.isHolding)
  }

  func testStaleReleaseWhileInactiveDoesNotRemoveCover() {
    let gate = PrivacyCoverGate(timeout: 60)
    let w = appWindow()
    gate.deactivate(windows: [w])
    gate.activate(windows: [w])
    // Приложение снова стало неактивным, а подтверждение от Flutter пришло только теперь.
    gate.deactivate(windows: [w])

    gate.release()

    XCTAssertEqual(coverViews(in: w).count, 1, "запоздавший release не должен открывать неактивное приложение")
    XCTAssertTrue(gate.isHolding)
  }

  func testSecondDeactivateCancelsPendingFallback() {
    let gate = PrivacyCoverGate(timeout: 0.05)
    let w = appWindow()
    gate.deactivate(windows: [w])
    gate.activate(windows: [w])
    gate.deactivate(windows: [w])

    let waited = expectation(description: "прошло больше тайм-аута")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { waited.fulfill() }
    wait(for: [waited], timeout: 2)

    XCTAssertEqual(coverViews(in: w).count, 1, "пока приложение неактивно, тайм-аут крышку не снимает")
  }

  func testActivateWithoutDeactivateHoldsNothing() {
    let gate = PrivacyCoverGate(timeout: 60)
    let w = appWindow()
    // Холодный старт: крышки нет, и держать нечего; случайно оставшаяся крышка снимается сразу.
    PrivacyCover.show(on: w)

    gate.activate(windows: [w])

    XCTAssertEqual(coverViews(in: w).count, 0)
    XCTAssertFalse(gate.isHolding)
  }

  func testReleaseWithoutDeactivateIsHarmless() {
    let gate = PrivacyCoverGate(timeout: 60)
    let w = appWindow()
    gate.activate(windows: [w])
    gate.release()
    XCTAssertEqual(coverViews(in: w).count, 0)
  }
}
