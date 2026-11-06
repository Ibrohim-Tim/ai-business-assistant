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
    XCTAssertEqual(alpha, 0.55, accuracy: 0.001)
  }

  // Решение пользователя (2026-11-04), записано отдельно от кода: самый плотный системный материал
  // и слой цвета 0.5–0.6; подобрано по отрисовке макета «Обзора», см. комментарии в AppDelegate.swift.
  func testSpecifiedBlurStyleAndTintRange() {
    XCTAssertEqual(PrivacyCover.blurStyle, .systemThickMaterial)
    XCTAssertGreaterThanOrEqual(PrivacyCover.tintAlpha, 0.5)
    XCTAssertLessThanOrEqual(PrivacyCover.tintAlpha, 0.6)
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
}
