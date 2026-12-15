import XCTest
@testable import Sillage

final class BudgetTests: XCTestCase {
    func testSpendingFiltersCreditsDatesAndTransfers() {
        let data = Snapshot(transactions: [
            operation("debit", date: "2026-12-01", amount: -1200),
            operation("transfer", date: "2026-12-02", amount: -9900, excluded: true),
            operation("credit", date: "2026-12-02", amount: 9900),
            operation("next", date: "2027-01-02", amount: -2500),
            operation("housing", date: "2026-12-15", amount: -7000, category: .home)
        ])
        XCTAssertEqual(data.spending(month: "2026-12"), 8200)
        XCTAssertEqual(data.spending(month: "2026-12", category: .groceries), 1200)
        XCTAssertEqual(data.spending(month: "2027-01"), 2500)
    }

    func testFrenchBudgetInput() {
        XCTAssertEqual(Display.cents("123,45"), 12345)
        XCTAssertEqual(Display.cents("20.5"), 2050)
        XCTAssertEqual(Display.cents("0"), 0)
        XCTAssertNil(Display.cents("1,234"))
        XCTAssertNil(Display.cents("-3"))
        XCTAssertNil(Display.cents("1e3"))
    }

    private func operation(_ id: String, date: String, amount: Int, excluded: Bool = false,
                           category: Sillage.Category = .groceries) -> Sillage.Operation {
        Sillage.Operation(id: id, accountId: "test", date: date, label: id, amount: amount,
                  category: category, excluded: excluded)
    }
}
