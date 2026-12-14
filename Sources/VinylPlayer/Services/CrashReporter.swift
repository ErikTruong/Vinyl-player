import Foundation

/// v0.6.11.1-diag: TEMPORARY crash-reason catcher for the search-crash hunt
/// (owner could not locate a .ips in Analytics Data). Writes the reason of any
/// NSException or fatal signal to Application Support/crash.txt; on the NEXT
/// launch RootView surfaces the stored text in an alert and clears it.
/// REMOVE once the search crash is diagnosed.
enum CrashReporter {
    /// Pending crash text from the previous run (read once at launch).
    static var pending: String?
    static var logFD: Int32 = -1

    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory,
                                           in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return dir.appendingPathComponent("crash.txt")
    }

    /// Call FIRST in the App init, before anything else can trap.
    static func launch() {
        let url = fileURL
        pending = try? String(contentsOf: url, encoding: .utf8)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url)
        logFD = open(url.path, O_CREAT | O_WRONLY | O_TRUNC, 0o644)
        if logFD >= 0 {
            // Swift runtime trap messages ("Fatal error: ...") go to stderr —
            // point stderr at the crash file so traps leave a written reason.
            _ = dup2(logFD, 2)
        }
        NSSetUncaughtExceptionHandler(diagExceptionHandler)
        for sig in [SIGTRAP, SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE] {
            signal(sig, diagSignalHandler)
        }
    }

    static func writeRaw(_ s: String) {
        guard logFD >= 0 else { return }
        s.withCString { _ = write(logFD, $0, strlen($0)) }
        _ = fsync(logFD)
    }
}

/// NSException handler: must be a top-level function — the API imports as a
/// C function pointer, which a context-capturing closure cannot form (CI).
private func diagExceptionHandler(_ exc: NSException) {
    CrashReporter.writeRaw("NSException \(exc.name.rawValue): \(exc.reason ?? "?")\n"
                           + exc.callStackSymbols.joined(separator: "\n") + "\n")
}

/// Signal handler: record the signal, then re-raise with the default handler
/// so ReportCrash still produces the normal .ips.
private func diagSignalHandler(_ sig: Int32) {
    CrashReporter.writeRaw("SIGNAL \(sig)\n")
    signal(sig, SIG_DFL)
    raise(sig)
}
