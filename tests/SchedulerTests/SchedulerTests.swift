import XCTest
import SchedulerTestSupport
@testable import SchedulerUnderTest

final class SchedulerTests:XCTestCase {
    @MainActor func testOverdueTimerWhileUploadRunningDefersInsteadOfRecursing() {
        let name = "immibridge-safety-test-" + UUID().uuidString
        let defaults = UserDefaults(suiteName:name)!
        defer { defaults.removePersistentDomain(forName:name) }
        defaults.set("interval",forKey:"scheduleType")
        defaults.set(1,forKey:"scheduleIntervalHours")
        defaults.set(Date().addingTimeInterval(-7200),forKey:"lastBackupDate")
        let model = PhotoBackupViewModel(); model.isRunning = true
        let scheduler = BackupScheduler(defaults:defaults)
        scheduler.bind(to:model)
        XCTAssertEqual(model.starts,0)
        XCTAssertGreaterThan(scheduler.nextBackupDate!.timeIntervalSinceNow,58)
        XCTAssertLessThan(scheduler.nextBackupDate!.timeIntervalSinceNow,61)
        scheduler.scheduleType = .disabled
    }
    @MainActor func testIdleOverdueTimerStartsExactlyOneJob() {
        let name = "immibridge-safety-test-" + UUID().uuidString
        let defaults = UserDefaults(suiteName:name)!
        defer { defaults.removePersistentDomain(forName:name) }
        defaults.set("interval",forKey:"scheduleType")
        defaults.set(1,forKey:"scheduleIntervalHours")
        defaults.set(Date().addingTimeInterval(-7200),forKey:"lastBackupDate")
        let model = PhotoBackupViewModel(); let scheduler = BackupScheduler(defaults:defaults)
        scheduler.bind(to:model);XCTAssertEqual(model.starts,1)
        scheduler.scheduleType = .disabled
    }
}
