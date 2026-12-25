import Replay
import XCTest
@testable import BitChord

final class ListeningInsightsCalendarTests: XCTestCase {
    func testCalendarStartsOnTheConfiguredWeekdayAndAccountsForLeapYears() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.firstWeekday = 1
        let february = ReplayMonth(year: 2024, month: 2)

        XCTAssertEqual(ListeningInsightsCalendar.leadingDays(in: february, calendar: calendar), 4)
        XCTAssertEqual(ListeningInsightsCalendar.days(in: february, calendar: calendar), 29)
    }
}
