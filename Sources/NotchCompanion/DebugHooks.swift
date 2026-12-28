import Foundation

/// The NOTCH_* environment switches used for testing and screenshots.
/// Normal builds ignore them all: some can point the app at other folders or write files, and another
/// program must not be able to launch the app with them and borrow its camera or folder access.
/// `DEBUG_HOOKS=1 ./build.sh` turns them on.
enum DebugHooks {
    #if DEBUG_HOOKS
    static let env = ProcessInfo.processInfo.environment
    #else
    static let env: [String: String] = [:]
    #endif
}
