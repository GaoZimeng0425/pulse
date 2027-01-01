import Foundation
import XCTest

extension XCTestCase {
    /// 每测独立的 UserDefaults,测完连文件一起删。
    /// 名字必须是绝对路径:普通名字固定落在 ~/Library/Preferences,而 removePersistentDomain
    /// 只清空内容,空 plist 会永久留在那里。
    func makeIsolatedDefaults() -> UserDefaults {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(Self.self)-\(UUID().uuidString)").path
        addTeardownBlock {
            UserDefaults().removePersistentDomain(forName: path)
            try? FileManager.default.removeItem(atPath: path + ".plist")
        }
        return UserDefaults(suiteName: path)!
    }
}
