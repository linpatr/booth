import os

/// What the capture path decided and the sizes it saw. Read it with:
/// `log show --last 10m --predicate 'subsystem == "com.pats.booth"'`
enum Log {
    static let capture = Logger(subsystem: "com.pats.booth", category: "capture")
    static let keys = Logger(subsystem: "com.pats.booth", category: "keys")
}
