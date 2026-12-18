import Foundation

/// Defaults used when the config file is missing; keep in sync with config.default.
struct Config: Equatable {
    var deviceName = "*"
    var maxPercent = 100
    var verbose = false

    /// Parses `key = value` lines; `#` starts a comment. Returns nil (after
    /// printing why) if anything is invalid.
    static func parse(_ text: String) -> Config? {
        var config = Config()
        var failed = false
        for (index, rawLine) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let line = stripComment(rawLine).trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            func fail(_ why: String) { warn("config line \(index + 1): \(why)"); failed = true }

            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { fail("expected key = value"); continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces)
            var value = parts[1].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") { value = String(value.dropFirst().dropLast()) }

            switch key {
            case "device_name":
                if value.isEmpty { fail("device_name must not be empty") } else { config.deviceName = value }
            case "max":
                if let n = Int(value), (0...100).contains(n) { config.maxPercent = n }
                else { fail("max must be an integer from 0 to 100 (got \"\(value)\")") }
            case "verbose":
                switch value.lowercased() {
                case "true", "yes", "1": config.verbose = true
                case "false", "no", "0": config.verbose = false
                default: fail("verbose must be true or false (got \"\(value)\")")
                }
            default:
                fail("unknown key \"\(key)\"")
            }
        }
        return failed ? nil : config
    }

    /// Cuts off a `#` comment; a `#` inside double quotes is kept.
    private static func stripComment(_ line: Substring) -> Substring {
        var inQuotes = false
        for i in line.indices {
            switch line[i] {
            case "\"": inQuotes.toggle()
            case "#" where !inQuotes: return line[..<i]
            default: break
            }
        }
        return line
    }
}

/// Calls `onChange` (on `queue`) with each valid version of the config file:
/// once at start, then after every save.
///
/// The sandbox only allows reading the file, not its folder, so only the file is
/// watched, and the watch is reopened after each save in case it was replaced.
/// A file deleted and recreated later goes unnoticed until a restart.
final class ConfigFile {
    /// The real home directory; in the sandbox, $HOME points at the container.
    static let directory = URL(fileURLWithPath: String(cString: getpwuid(getuid())!.pointee.pw_dir))
        .appendingPathComponent(".config/vol-limit", isDirectory: true)
    static let url = directory.appendingPathComponent("config")

    let queue: DispatchQueue
    let onChange: (Config) -> Void

    private var fileSource: DispatchSourceFileSystemObject?
    private var pendingReload: DispatchWorkItem?
    /// False until some config has been applied; until then, a bad or missing
    /// file falls back to the defaults.
    private var applied = false

    /// Saves arrive as bursts of events; waiting for them to settle avoids
    /// reading a missing or half-written file (e.g. `max = 6`).
    static let settleDelay: DispatchTimeInterval = .milliseconds(250)

    init(queue: DispatchQueue, onChange: @escaping (Config) -> Void) {
        self.queue = queue
        self.onChange = onChange
    }

    /// Only reads; `make config` creates the file.
    func start() {
        queue.async {
            self.watchFile()
            self.reload()
        }
    }

    /// (Re)opens the watch, since a save may have replaced the file.
    private func watchFile() {
        fileSource?.cancel()
        fileSource = watch(Self.url.path, [.write, .extend, .delete, .rename, .revoke]) { [unowned self] in
            self.scheduleReload()
        }
    }

    /// Each event restarts the delay; only the last one reads the file.
    private func scheduleReload() {
        pendingReload?.cancel()
        let work = DispatchWorkItem { [unowned self] in
            self.pendingReload = nil
            self.watchFile()
            self.reload()
        }
        pendingReload = work
        queue.asyncAfter(deadline: .now() + Self.settleDelay, execute: work)
    }

    private func reload() {
        let path = Self.url.path
        let data: Data
        do {
            data = try Data(contentsOf: Self.url)
        } catch {
            // lstat, so a symlink whose target the sandbox denies still exists.
            var info = stat()
            if lstat(path, &info) != 0 && errno == ENOENT {
                let restart = "after creating it, e.g. with `make config`, run `make restart`"
                if applied {
                    warn("\(path) was deleted; keeping previous settings (\(restart))")
                } else {
                    warn("\(path) does not exist; using the defaults (\(restart))")
                    apply(Config())
                }
                return
            }
            let reason = ((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError)
                .map { String(cString: strerror(Int32($0.code))) } ?? error.localizedDescription
            let symlinkHint = (info.st_mode & S_IFMT) == S_IFLNK
                ? " (it is a symlink; the sandbox only allows reading this exact file, not what it points to)" : ""
            warn("cannot read \(path): \(reason)\(symlinkHint)")
            keepPrevious()
            return
        }
        guard let config = Config.parse(String(decoding: data, as: UTF8.self)) else {
            keepPrevious()
            return
        }
        apply(config)
    }

    private func apply(_ config: Config) {
        applied = true
        onChange(config)
    }

    private func keepPrevious() {
        if applied {
            warn("keeping previous settings until \(Self.url.path) is fixed")
        } else {
            warn("using the defaults until \(Self.url.path) is fixed")
            apply(Config())
        }
    }

    private func watch(_ path: String, _ events: DispatchSource.FileSystemEvent,
                       _ handler: @escaping () -> Void) -> DispatchSourceFileSystemObject? {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: events, queue: queue)
        source.setEventHandler(handler: handler)
        source.setCancelHandler { close(fd) }
        source.resume()
        return source
    }
}
