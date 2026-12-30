import XCTest

final class Offline: XCTestCase {
  func testGuide() {
    let app = XCUIApplication()
    app.launch()
    let wait = app.buttons["还没亮"]
    XCTAssertTrue(wait.waitForExistence(timeout: 6))
    wait.tap()
    app.buttons["现在亮了"].tap()
    XCTAssertTrue(app.buttons["选择接收器"].waitForExistence(timeout: 3))
    app.buttons["返回上一步"].tap()
    app.buttons["不确定，先试试"].tap()
    app.buttons["手动接收"].tap()
    XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 3))
    app.buttons["荧光棒向导"].tap()
    XCTAssertTrue(app.buttons["选择接收器"].exists)
  }

  func testPreview() throws {
    let app = XCUIApplication()
    app.launch()
    for tab in ["灯控", "协议库", "档案"] {
      let button = app.tabBars.buttons[tab]
      XCTAssertTrue(button.waitForExistence(timeout: 5))
      button.tap()
      XCTAssertEqual(app.state, .runningForeground)
    }
    app.buttons["试灯样例 · 红绿渐变 10 秒"].tap()
    let preview = app.buttons["离线预览 · 286 帧"]
    XCTAssertTrue(preview.waitForExistence(timeout: 6))
    preview.tap()
    XCTAssertTrue(app.buttons["停止预览"].waitForExistence(timeout: 3))
    app.buttons["停止预览"].tap()
    app.buttons["返回档案"].tap()
    app.tabBars.buttons["接收"].tap()
  }
}
