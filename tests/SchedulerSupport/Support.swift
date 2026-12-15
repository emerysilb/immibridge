import Foundation
import Combine

@MainActor
public final class PhotoBackupViewModel: ObservableObject {
    @Published public var isRunning = false
    public var hasResumableSession = false
    public var uploadedCount = 0
    public var skippedCount = 0
    public var errorCount = 0
    public var starts = 0
    public init() {}
    public func start() { starts += 1; isRunning = true }
    public func resume() { start() }
}
@MainActor public enum PowerManager { public static func isOnACPower() -> Bool {true} }
@MainActor public final class NotificationManager {
    public static let shared = NotificationManager()
    public func sendBackupSkipped(reason:String) {}
    public func sendBackupStarted() {}
    public func sendBackupCompleted(uploaded:Int,skipped:Int,errors:Int) {}
}
public extension Notification.Name { static let systemDidWake = Notification.Name("test.systemDidWake") }
