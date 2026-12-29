import Foundation

/// Storage shared between the app and the keyboard extension.
/// The group identifier comes from Config/Base.xcconfig through both Info.plists.
enum AppGroup {
    static let id: String = (Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String) ?? ""

    static let defaults: UserDefaults = {
        guard !id.isEmpty, let shared = UserDefaults(suiteName: id) else { return .standard }
        return shared
    }()

    /// Nil when the App Group is not provisioned, or in the keyboard without Full Access.
    static var containerURL: URL? {
        guard !id.isEmpty else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)
    }

    /// Root folder for downloaded speech models, kept out of iCloud backups.
    static var modelsDirectory: URL? {
        guard let container = containerURL else { return nil }
        var url = container.appendingPathComponent("Models", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
        return url
    }
}
