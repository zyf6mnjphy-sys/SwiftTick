import Foundation
import XCTest
@testable import SwiftTickCore

class RepositoryTestCase: XCTestCase {
    var directory: URL!
    var repository: TaskRepository!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftTickTests-" + UUID().uuidString)
        repository = try TaskRepository(directory: directory)
    }
    override func tearDownWithError() throws {
        repository = nil
        if let directory { try FileManager.default.removeItem(at: directory) }
    }
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Singapore")!
        calendar.firstWeekday = 2
        return calendar
    }
    func date(_ value: String) -> Date { TaskDateParser.parse(value, calendar: calendar)!.date }
}
