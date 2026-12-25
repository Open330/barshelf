import XCTest
@testable import MenubucketApp

/// A countdown ring's short label ("12m", not "720") and number settings
/// shown without float noise.
final class RendererLabelTests: XCTestCase {
    func testShortDurationRoundsUpAndStaysShort() {
        XCTAssertEqual(CountdownLabel.shortDuration(0), "0s")
        XCTAssertEqual(CountdownLabel.shortDuration(44.2), "45s")
        XCTAssertEqual(CountdownLabel.shortDuration(60), "1m")
        XCTAssertEqual(CountdownLabel.shortDuration(2972), "50m")
        XCTAssertEqual(CountdownLabel.shortDuration(3600), "1h")
        XCTAssertEqual(CountdownLabel.shortDuration(3900), "1h5m")
        XCTAssertEqual(CountdownLabel.shortDuration(-5), "0s")
    }

    func testNumberSettingText() {
        XCTAssertEqual(WidgetSettingsView.numberText(37), "37")
        XCTAssertEqual(WidgetSettingsView.numberText(37.5665), "37.5665")
        XCTAssertEqual(WidgetSettingsView.numberText(126.97802), "126.97802")
        XCTAssertEqual(WidgetSettingsView.numberText(-0.5), "-0.5")
    }

    func testAnEnormousCountdownStillReads() {
        XCTAssertTrue(CountdownLabel.shortDuration(1e30).hasSuffix("m"))
        XCTAssertTrue(CountdownLabel.shortDuration(.infinity).hasSuffix("m"))
    }

    func testAWholeNumberSettingStaysWhereJSONIsExact() {
        XCTAssertEqual(WidgetSettingsView.settingInteger(42), 42)
        XCTAssertEqual(WidgetSettingsView.settingInteger(-7), -7)
        XCTAssertEqual(WidgetSettingsView.settingInteger(1_234_567_890_123_456), 1_234_567_890_123_456)
        XCTAssertEqual(WidgetSettingsView.settingInteger(1e20), 9_007_199_254_740_991)
        XCTAssertEqual(WidgetSettingsView.settingInteger(-1e20), -9_007_199_254_740_991)
        XCTAssertEqual(WidgetSettingsView.settingInteger(.infinity), 9_007_199_254_740_991)
    }

    func testATypedNumberIsAlwaysOneJSONCanHold() {
        XCTAssertEqual(WidgetSettingsView.typedNumber("37.5"), 37.5)
        XCTAssertEqual(WidgetSettingsView.typedNumber("-2"), -2)
        XCTAssertNil(WidgetSettingsView.typedNumber("-"))
        XCTAssertNil(WidgetSettingsView.typedNumber(String(repeating: "9", count: 400)))
    }

    func testACommandTimeLimitStaysWithinADay() {
        XCTAssertEqual(WorkflowRefresher.execTimeoutMs(5000), 5000)
        XCTAssertEqual(WorkflowRefresher.execTimeoutMs(1e19), 86_400_000)
        XCTAssertEqual(WorkflowRefresher.execTimeoutMs(-1), 1)
        XCTAssertEqual(WorkflowRefresher.execTimeoutMs(.nan), 1)
    }
}
