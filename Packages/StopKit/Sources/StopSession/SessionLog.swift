import os

/// Connectivity events (connects, drops, rejections, undecodable messages), so a problem seen on a real phone
/// can be read back from the device log. Never logs names or answers.
enum SessionLog {
    static let client = Logger(subsystem: "com.gchapiewski.stopapp", category: "ClientSession")
    static let host = Logger(subsystem: "com.gchapiewski.stopapp", category: "HostSession")
}
