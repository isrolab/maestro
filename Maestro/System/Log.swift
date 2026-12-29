import os

/// The app's logs (Console.app, subsystem com.isrolab.maestro): files that couldn't be written or read, processes.
enum Log {
    static let files = Logger(subsystem: "com.isrolab.maestro", category: "files")
    static let processes = Logger(subsystem: "com.isrolab.maestro", category: "processes")
}
