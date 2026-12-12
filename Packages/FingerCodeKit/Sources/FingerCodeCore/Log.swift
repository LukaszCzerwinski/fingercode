import os

public enum Log {
    public static let app = Logger(subsystem: AppInfo.bundleIdentifier, category: "app")
    public static let process = Logger(subsystem: AppInfo.bundleIdentifier, category: "process")
    public static let claude = Logger(subsystem: AppInfo.bundleIdentifier, category: "claude")
    public static let git = Logger(subsystem: AppInfo.bundleIdentifier, category: "git")
}
