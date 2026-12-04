// Tesla Dashcam — a small native macOS front end for the tesla_dashcam CLI.
//
// It builds the same command line you would type in Terminal, shows it,
// runs it, and streams the output into a log pane. Settings are remembered
// between launches.
//
// The preview is rendered by tesla_dashcam itself: the first seconds of a
// real clip are cut (stream copy, so cameras, resolution and metadata are
// untouched), run through tesla_dashcam with the current settings, and a
// frame of the result is shown. That way the preview can't drift from what
// Create Video produces.
//
// Build with ./build.sh (see README.md in this folder).

import AppKit
import SwiftUI

// MARK: - Settings

/// The tesla_dashcam source checkout this app was built from (written into
/// Info.plist by build.sh), used as the default for "run from source".
let builtFromRepo: String =
    (Bundle.main.object(forInfoDictionaryKey: "TDRepoPath") as? String)
    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Developer/tesla_dashcam").path

struct DashcamSettings: Codable, Equatable, Sendable {
    /// "source" = run this repo's Python code from its .venv; "binary" = run a built executable.
    var runMode = FileManager.default.isExecutableFile(atPath: "/Applications/tesla_dashcam") ? "binary" : "source"
    var sourceRepo = builtFromRepo
    var executable = "/Applications/tesla_dashcam"
    var sources: [String] = ["/Volumes/TESLADRIVE/TeslaCam/SavedClips"]

    /// Videos are saved here, in a subfolder named after the input folder
    /// (e.g. …/processed/SavedClips/) unless subfolderPerSource is off.
    var processedRoot = "/Volumes/Extreme SSD/TeslaCam/processed"
    var subfolderPerSource = true

    var layout = "DIAMOND"
    var quality = "HIGH"
    var compression = "slower"
    var view = "rear"  // default | rear | mirror
    var swap = "swap"  // default | swap | noswap
    var swapFrontRear = false
    var swapPillar = false
    var titleScreenMap = false

    var merge = true
    var mergeTemplate = ""
    var motionOnly = true
    var skipExisting = false
    var keepIntermediate = false
    var speedup = ""

    var noFront = false
    var noRear = false
    var noLeft = false
    var noRight = false
    var noLeftPillar = false
    var noRightPillar = false

    var noTimestamp = false
    var font = "/Library/Fonts/Arial Unicode.ttf"
    var fontSize = ""
    var startTimestamp = ""
    var endTimestamp = ""

    var extraArgs = ""

    static let storageKey = "DashcamSettings.v1"

    /// Loads saved settings. Saved values are laid over the defaults, so
    /// settings saved by an older version of the app (missing newer fields)
    /// still load instead of being thrown away.
    static func load() -> DashcamSettings {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
            let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let defaultsData = try? JSONEncoder().encode(DashcamSettings()),
            var merged = try? JSONSerialization.jsonObject(with: defaultsData) as? [String: Any]
        else { return DashcamSettings() }
        merged.merge(saved) { _, new in new }
        guard let mergedData = try? JSONSerialization.data(withJSONObject: merged),
            let s = try? JSONDecoder().decode(DashcamSettings.self, from: mergedData)
        else { return DashcamSettings() }
        return s
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    // MARK: Program

    var venvPython: String { (sourceRepo as NSString).appendingPathComponent(".venv/bin/python") }
    var sourceReady: Bool { FileManager.default.isExecutableFile(atPath: venvPython) }

    var programProblem: String? {
        if runMode == "source" {
            return sourceReady ? nil : "Click Set Up under Advanced to prepare Python."
        }
        return FileManager.default.isExecutableFile(atPath: executable)
            ? nil : "Set the tesla_dashcam program under Advanced."
    }

    /// What to launch for a given tesla_dashcam argument list.
    func launch(_ args: [String]) -> (executable: String, arguments: [String], directory: String?) {
        if runMode == "source" {
            return (venvPython, ["-m", "tesla_dashcam"] + args, sourceRepo)
        }
        return (executable, args, nil)
    }

    var launch: (executable: String, arguments: [String], directory: String?) { launch(arguments()) }

    // MARK: Output folder

    var sourceName: String {
        let first = sources.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        let name = (first as NSString).lastPathComponent
        return (name.isEmpty || name == "/") ? "clips" : name
    }

    private var expandedRoot: String {
        (processedRoot.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
    }

    var outputFolder: String {
        subfolderPerSource ? (expandedRoot as NSString).appendingPathComponent(sourceName) : expandedRoot
    }

    var outputProblem: String? {
        let root = expandedRoot
        if root.isEmpty { return "Choose where to save videos." }
        let parts = (root as NSString).pathComponents
        if parts.count >= 3, parts[0] == "/", parts[1] == "Volumes",
            !FileManager.default.fileExists(atPath: "/Volumes/\(parts[2])")
        {
            return "The \(parts[2]) drive isn't connected."
        }
        return nil
    }

    // MARK: Arguments

    /// Options that decide how the video looks. Shared by the real run and the preview.
    func appearanceArguments() -> [String] {
        var a: [String] = ["--layout", layout, "--quality", quality, "--compression", compression]
        switch view {
        case "rear": a.append("--rear")
        case "mirror": a.append("--mirror")
        default: break
        }
        switch swap {
        case "swap": a.append("--swap")
        case "noswap": a.append("--no-swap")
        default: break
        }
        if swapFrontRear { a.append("--swap_frontrear") }
        if swapPillar { a.append("--swap_pillar") }
        if titleScreenMap { a.append("--title_screen_map") }
        if motionOnly { a.append("--motion_only") }

        if noFront { a.append("--no-front") }
        if noRear { a.append("--no-rear") }
        if noLeft { a.append("--no-left") }
        if noRight { a.append("--no-right") }
        if noLeftPillar { a.append("--no-left-pillar") }
        if noRightPillar { a.append("--no-right-pillar") }

        if noTimestamp { a.append("--no-timestamp") }
        if let v = Self.nonEmpty(font) { a += ["--font", v] }
        if let v = Self.nonEmpty(fontSize) { a += ["--fontsize", v] }
        return a
    }

    /// The full argument list for Create Video (excluding the executable).
    func arguments() -> [String] {
        var a: [String] = []
        // --merge takes an optional value, so always attach it with "=" to keep
        // argparse from swallowing the next argument as the template.
        if merge {
            let t = mergeTemplate.trimmingCharacters(in: .whitespaces)
            a.append(t.isEmpty ? "--merge" : "--merge=\(t)")
        }
        a += appearanceArguments()
        if skipExisting { a.append("--skip_existing") }
        if keepIntermediate { a.append("--keep-intermediate") }
        if let v = Self.nonEmpty(speedup) { a += ["--speedup", v] }
        if let v = Self.nonEmpty(startTimestamp) { a += ["--start_timestamp", v] }
        if let v = Self.nonEmpty(endTimestamp) { a += ["--end_timestamp", v] }
        // Trailing slash: tesla_dashcam treats anything with an "extension" as a file name.
        a += ["--output", outputFolder + "/"]
        a += ShellWords.split(extraArgs)
        // "--" ends the options, so options that take a list (e.g. --scale)
        // can't swallow the input folders.
        a.append("--")
        a += sources.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return a
    }

    /// Arguments for rendering the preview sample: the same look, but no
    /// merging, time filtering, or anything that touches files outside the
    /// preview's own folders.
    func previewArguments(sampleFolder: String, outputFolder: String, tempFolder: String) -> [String] {
        appearanceArguments()
            + ["--output", outputFolder + "/", "--temp_dir", tempFolder,
               "--no-notification", "--no-check_for_update"]
            + Self.previewFilter(ShellWords.split(extraArgs))
            + ["--", sampleFolder]
    }

    /// Changes whenever something that affects the preview image changes.
    var previewKey: String {
        ([runMode, sourceRepo, executable] + appearanceArguments()
            + Self.previewFilter(ShellWords.split(extraArgs)) + ["|"] + sources)
            .joined(separator: "\u{1f}")
    }

    private static let previewDroppedFlags: Set<String> = [
        "--merge", "--skip_existing", "--delete_source", "--exclude_subdirs", "--monitor",
        "--monitor_once", "--keep-intermediate", "--keep-events", "--check_for_update",
        "--include_test", "--sentry_offset", "--no-notification", "--no-check_for_update",
        "--version", "-h", "--help",
    ]
    private static let previewDroppedWithValue: Set<String> = [
        "--output", "--temp_dir", "--monitor_trigger", "--start_timestamp", "--end_timestamp",
        "--start_offset", "--end_offset", "--sentry_start_offset", "--sentry_end_offset",
        "--slowdown", "--speedup", "--merge_timestamp_format", "--set_moviefile_timestamp",
        "--chapter_offset",
    ]

    /// Removes extra arguments that would stop a 2-second sample from rendering
    /// (time trimming, merging) or that only matter for the real run.
    static func previewFilter(_ words: [String]) -> [String] {
        var out: [String] = []
        var i = 0
        while i < words.count {
            let w = words[i]
            let name = String(w.split(separator: "=", maxSplits: 1).first ?? Substring(w))
            if previewDroppedFlags.contains(name) {
                i += 1
            } else if previewDroppedWithValue.contains(name) {
                i += w.contains("=") ? 1 : 2
            } else {
                out.append(w)
                i += 1
            }
        }
        return out
    }

    var commandLine: String {
        let l = launch
        let cmd = ([l.executable] + l.arguments).map(ShellWords.quote).joined(separator: " ")
        if let dir = l.directory { return "cd \(ShellWords.quote(dir)) && \(cmd)" }
        return cmd
    }

    private static func nonEmpty(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }
}

// MARK: - Shell helpers

enum ShellWords {
    /// Quote a single argument for display as a copy-pasteable shell command.
    static func quote(_ s: String) -> String {
        if s.isEmpty { return "''" }
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./=:,@%+"))
        if s.unicodeScalars.allSatisfy({ safe.contains($0) }) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Split a string into words, honouring single/double quotes and backslashes.
    static func split(_ s: String) -> [String] {
        var words: [String] = []
        var cur = ""
        var inWord = false
        var quote: Character? = nil
        var escape = false
        for ch in s {
            if escape { cur.append(ch); escape = false; inWord = true; continue }
            if ch == "\\" && quote != "'" { escape = true; continue }
            if let q = quote {
                if ch == q { quote = nil } else { cur.append(ch) }
                continue
            }
            if ch == "'" || ch == "\"" { quote = ch; inWord = true; continue }
            if ch.isWhitespace {
                if inWord { words.append(cur); cur = ""; inWord = false }
                continue
            }
            cur.append(ch); inWord = true
        }
        if inWord { words.append(cur) }
        return words
    }
}

// MARK: - ffmpeg

enum FFmpeg {
    /// Searched in order. Homebrew's plain `ffmpeg` lacks the drawtext filter
    /// (needed for the timestamp overlay); keg-only `ffmpeg-full` has it.
    static let searchDirs = [
        "/opt/homebrew/opt/ffmpeg-full/bin", "/usr/local/opt/ffmpeg-full/bin",
        "/opt/homebrew/bin", "/usr/local/bin",
    ]

    static func find() -> String? {
        searchDirs.map { "\($0)/ffmpeg" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Whether this ffmpeg can draw text (the timestamp overlay).
    static func supportsDrawtext(_ ffmpeg: String) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ffmpeg)
        p.arguments = ["-hide_banner", "-filters"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).contains(" drawtext ")
    }
}

// MARK: - Running processes

enum ProcessEnv {
    /// Apps launched from Finder don't get your shell's PATH, so make sure
    /// Homebrew's ffmpeg (preferring ffmpeg-full) can be found, and stop
    /// Python from buffering output.
    static func make() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let path = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = (FFmpeg.searchDirs + [path]).joined(separator: ":")
        env["PYTHONUNBUFFERED"] = "1"
        return env
    }
}

final class OutputBuffer: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()
    func append(_ d: Data) { lock.lock(); data.append(d); lock.unlock() }
    var string: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) }
}

enum Proc {
    /// Run a program to completion and collect its output. Cancelling the
    /// calling task interrupts the program.
    static func run(_ exe: String, _ args: [String], cwd: String? = nil) async throws -> (status: Int32, output: String) {
        try Task.checkCancellation()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        p.environment = ProcessEnv.make()
        p.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        let buf = OutputBuffer()
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if !d.isEmpty { buf.append(d) }
        }
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Int32, Error>) in
                p.terminationHandler = { proc in
                    pipe.fileHandleForReading.readabilityHandler = nil
                    buf.append(pipe.fileHandleForReading.readDataToEndOfFile())
                    cont.resume(returning: proc.terminationStatus)
                }
                do { try p.run() } catch {
                    p.terminationHandler = nil
                    cont.resume(throwing: error)
                }
            }
        } onCancel: {
            if p.isRunning { p.interrupt() }
        }
        try Task.checkCancellation()
        return (status, buf.string)
    }
}

/// Runs Create Video (or setup) and streams the output into the log pane.
@MainActor
final class Runner: ObservableObject {
    @Published private(set) var log = ""
    @Published private(set) var isRunning = false
    @Published private(set) var lastExitCode: Int32? = nil

    private var process: Process?
    private let maxLogChars = 400_000

    func run(executable: String, arguments: [String], directory: String? = nil, commandLine: String) {
        guard !isRunning else { return }
        log = "$ \(commandLine)\n\n"
        lastExitCode = nil

        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        if let directory { p.currentDirectoryURL = URL(fileURLWithPath: directory) }
        p.environment = ProcessEnv.make()

        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice

        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else { return }
            let text = String(decoding: data, as: UTF8.self)
            Task { @MainActor in self?.append(text) }
        }

        p.terminationHandler = { [weak self] proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            let rest = pipe.fileHandleForReading.readDataToEndOfFile()
            let status = proc.terminationStatus
            let reason = proc.terminationReason
            Task { @MainActor in
                guard let self else { return }
                if !rest.isEmpty { self.append(String(decoding: rest, as: UTF8.self)) }
                self.lastExitCode = status
                self.isRunning = false
                self.process = nil
                if reason == .uncaughtSignal {
                    self.append("\n— Stopped.\n")
                } else {
                    self.append(status == 0 ? "\n— Finished successfully.\n"
                                            : "\n— Exited with status \(status).\n")
                }
            }
        }

        do {
            try p.run()
            process = p
            isRunning = true
        } catch {
            append("Could not start \(executable):\n\(error.localizedDescription)\n")
        }
    }

    func stop() {
        guard let p = process, p.isRunning else { return }
        append("\n— Stopping…\n")
        p.interrupt()  // SIGINT: lets tesla_dashcam clean up its ffmpeg child
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            if p.isRunning { p.terminate() }
        }
    }

    func clear() { if !isRunning { log = "" } }

    private func append(_ s: String) {
        log += s
        if log.count > maxLogChars {
            log = "…\n" + String(log.suffix(maxLogChars))
        }
    }
}

// MARK: - Finding clips (mirrors tesla_dashcam's get_movie_files)

struct TeslaClip: Sendable, Equatable {
    let eventFolder: String
    let prefix: String  // e.g. 2026-11-06_17-10-54
    let files: [String]  // camera files present for this clip

    var cameraNames: [String] {
        files.compactMap { f in
            TeslaCam.cameras.first { f.hasSuffix("-\($0.suffix).mp4") }?.name
        }
    }

    /// "2026-11-06 17:10:54"
    var timeText: String {
        let parts = prefix.split(separator: "_", maxSplits: 1)
        guard parts.count == 2 else { return prefix }
        return "\(parts[0]) \(parts[1].replacingOccurrences(of: "-", with: ":"))"
    }
}

enum TeslaCam {
    static let cameras: [(suffix: String, name: String)] = [
        ("front", "Front"), ("back", "Rear"), ("left_repeater", "Left"),
        ("right_repeater", "Right"), ("left_pillar", "Left pillar"), ("right_pillar", "Right pillar"),
    ]

    private static let timestampPattern = try! NSRegularExpression(
        pattern: #"^\d{4}-\d{2}-\d{2}_\d{2}-\d{2}(-\d{2})?$"#)

    /// Every folder tesla_dashcam scans for a source: the folder and all its
    /// subfolders. (Its --exclude_subdirs flag has no effect on folders, so
    /// the app doesn't offer it.)
    static func folders(for source: String) -> [String] {
        let fm = FileManager.default
        let path = (source.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        guard !path.isEmpty, fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return [] }
        var result = [path]
        if let e = fm.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: [.isDirectoryKey]) {
            for case let u as URL in e where (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                result.append(u.path)
            }
        }
        return result
    }

    /// The clips in one folder, oldest first, with the camera files tesla_dashcam would use.
    static func clips(in folder: String) -> [TeslaClip] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        // Python's glob("*.mp4") skips hidden files such as macOS "._" files.
        let mp4s = Set(names.filter { $0.hasSuffix(".mp4") && !$0.hasPrefix(".") })
        var prefixes = Set<String>()
        for n in mp4s {
            if let r = n.range(of: "-", options: .backwards) { prefixes.insert(String(n[..<r.lowerBound])) }
        }
        return prefixes.sorted().compactMap { p in
            let range = NSRange(p.startIndex..., in: p)
            guard timestampPattern.firstMatch(in: p, range: range) != nil else { return nil }
            let files = cameras.map { "\(p)-\($0.suffix).mp4" }.filter { mp4s.contains($0) }
            return files.isEmpty ? nil : TeslaClip(eventFolder: folder, prefix: p, files: files)
        }
    }

    static func allFolders(_ sources: [String]) -> [String] {
        Array(Set(sources.flatMap(folders(for:)))).sorted()
    }

    /// Folders that tesla_dashcam will treat as events (they contain clips).
    static func eventFolders(sources: [String]) -> [String] {
        allFolders(sources).filter { !clips(in: $0).isEmpty }
    }

    /// The clip used for the preview: in the first event, the earliest clip
    /// that has the most cameras (so the preview shows every camera position).
    static func previewClip(sources: [String]) -> TeslaClip? {
        for folder in allFolders(sources) {
            let c = clips(in: folder)
            if let best = c.max(by: { a, b in
                a.files.count != b.files.count ? a.files.count < b.files.count : a.prefix > b.prefix
            }) {
                return best
            }
        }
        return nil
    }
}

// MARK: - Preview rendering

struct PreviewError: Error, Sendable {
    let message: String
    var detail: String? = nil
}

struct PreviewResult: Sendable {
    let frame: Data  // PNG
    let clip: TeslaClip
    let sampleOffset: Int  // seconds into the clip
    let log: String
}

enum PreviewRenderer {
    static let sampleSeconds = "2"

    static var cacheDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("local.tesla-dashcam.gui/preview")
    }

    /// Render a preview frame with tesla_dashcam using these settings.
    static func render(_ s: DashcamSettings) async throws -> PreviewResult {
        if let p = s.programProblem { throw PreviewError(message: p) }
        guard let ffmpeg = FFmpeg.find() else {
            throw PreviewError(message: "ffmpeg wasn't found. Install it with: brew install ffmpeg-full")
        }
        guard let clip = TeslaCam.previewClip(sources: s.sources) else {
            throw PreviewError(message: "No Tesla clips found in the input folders. Is the drive plugged in?")
        }

        let (sampleEvent, offset) = try await prepareSample(clip, ffmpeg: ffmpeg)

        let fm = FileManager.default
        let runDir = cacheDir.appendingPathComponent("render-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: runDir) }
        let out = runDir.appendingPathComponent("out")
        let tmp = runDir.appendingPathComponent("tmp")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)

        let l = s.launch(s.previewArguments(sampleFolder: sampleEvent.path, outputFolder: out.path, tempFolder: tmp.path))
        let (_, log) = try await Proc.run(l.executable, l.arguments, cwd: l.directory)

        let movies = ((try? fm.contentsOfDirectory(atPath: out.path)) ?? [])
            .filter { $0.hasSuffix(".mp4") && !$0.hasPrefix(".") }.sorted()
        guard let movie = movies.first else {
            throw PreviewError(message: "tesla_dashcam couldn't make a video with these settings.",
                               detail: tail(log))
        }

        // The first frame of footage. A map title screen, when tesla_dashcam can
        // make one, is exactly 3 seconds long, so footage then starts at 3.0 s.
        // (Not the sample's last frame: the cameras' cut points differ slightly,
        // so the very end can be missing a camera that the real video has.)
        let frame = runDir.appendingPathComponent("frame.png")
        let moviePath = out.appendingPathComponent(movie).path
        var flog = ""
        for start in (s.titleScreenMap ? ["3", "0"] : ["0"]) {
            try? fm.removeItem(at: frame)
            let (_, l) = try await Proc.run(ffmpeg, [
                "-hide_banner", "-loglevel", "error", "-ss", start, "-i", moviePath,
                "-frames:v", "1", "-y", frame.path,
            ])
            flog += l
            if fm.fileExists(atPath: frame.path) { break }
        }
        guard let data = try? Data(contentsOf: frame) else {
            throw PreviewError(message: "Couldn't read a frame from the preview video.", detail: tail(flog))
        }
        return PreviewResult(frame: data, clip: clip, sampleOffset: offset, log: log)
    }

    /// Seconds into the clip where the sample starts. Tesla cameras take a
    /// second or two to settle their colour when the car wakes, so the very
    /// first frames are often green and don't represent the video.
    static let sampleOffset = 3

    struct ProbeInfo { var duration: Double?; var creationTime: Date?; var codec: String? }

    static func probe(_ file: String, ffprobe: String) async throws -> ProbeInfo {
        let (_, out) = try await Proc.run(ffprobe, [
            "-v", "error", "-select_streams", "v:0",
            "-show_entries", "format=duration:format_tags=creation_time:stream=codec_name",
            "-of", "default=noprint_wrappers=1", file,
        ])
        var info = ProbeInfo()
        for line in out.split(separator: "\n") {
            let kv = line.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { continue }
            switch kv[0] {
            case "duration": info.duration = Double(kv[1])
            case "codec_name": info.codec = kv[1]
            case "TAG:creation_time": info.creationTime = isoFormatter.date(from: kv[1])
            default: break
            }
        }
        return info
    }

    nonisolated(unsafe) static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// tesla_dashcam parses creation_time as %Y-%m-%dT%H:%M:%S.%f%z.
    static func creationTimeString(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSSSS'Z'"
        return f.string(from: d)
    }

    /// The clip's file-name timestamp moved forward by `seconds` (Tesla names
    /// files in local time), or nil if it can't be parsed.
    static func shiftedPrefix(_ prefix: String, by seconds: Int) -> String? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        guard let d = f.date(from: prefix) else { return nil }
        return f.string(from: d.addingTimeInterval(TimeInterval(seconds)))
    }

    /// Make a short sample of the clip in a cached copy of its event folder
    /// (same folder name, plus event.json), for tesla_dashcam to render.
    ///
    /// Normally the sample starts `sampleOffset` seconds in: each camera is
    /// re-encoded nearly losslessly from exactly that moment (so the cameras
    /// stay in sync, which a keyframe-bound stream copy can't do), and its
    /// creation_time and file name move forward by the same amount, so
    /// tesla_dashcam draws the same timestamp the real video shows there.
    /// Clips too short for that are stream-copied from the start, unchanged.
    static func prepareSample(_ clip: TeslaClip, ffmpeg: String) async throws -> (folder: URL, offset: Int) {
        let fm = FileManager.default
        let samples = cacheDir.appendingPathComponent("samples")
        var identity = "v2|\(sampleOffset)|" + clip.eventFolder + "|" + clip.prefix
        for f in clip.files {
            let size = (try? fm.attributesOfItem(atPath: (clip.eventFolder as NSString).appendingPathComponent(f))[.size]) as? NSNumber
            identity += "|\(f):\(size?.int64Value ?? -1)"
        }
        let key = stableHash(identity)
        let keyDir = samples.appendingPathComponent(key)
        let eventDir = keyDir.appendingPathComponent((clip.eventFolder as NSString).lastPathComponent)
        let done = keyDir.appendingPathComponent(".complete")
        if let saved = try? String(contentsOf: done, encoding: .utf8), let offset = Int(saved) {
            return (eventDir, offset)
        }

        // Only keep the current sample around.
        for old in (try? fm.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent != key {
            try? fm.removeItem(at: old)
        }
        try? fm.removeItem(at: keyDir)
        try fm.createDirectory(at: eventDir, withIntermediateDirectories: true)

        // Decide where the sample starts: every camera must be long enough.
        let ffprobe = ((ffmpeg as NSString).deletingLastPathComponent as NSString).appendingPathComponent("ffprobe")
        var infos: [String: ProbeInfo] = [:]
        if fm.isExecutableFile(atPath: ffprobe) {
            for file in clip.files {
                infos[file] = try await probe((clip.eventFolder as NSString).appendingPathComponent(file), ffprobe: ffprobe)
            }
        }
        let shortest = clip.files.map { infos[$0]?.duration ?? 0 }.min() ?? 0
        let newPrefix = shiftedPrefix(clip.prefix, by: sampleOffset)
        let offset = (shortest >= Double(sampleOffset) + Double(sampleSeconds)! + 0.5 && newPrefix != nil)
            ? sampleOffset : 0

        for file in clip.files {
            let src = (clip.eventFolder as NSString).appendingPathComponent(file)
            var args = ["-hide_banner", "-loglevel", "error"]
            let dstName: String
            if offset > 0, let newPrefix {
                let info = infos[file]
                dstName = newPrefix + file.dropFirst(clip.prefix.count)
                let encoder = (info?.codec == "hevc") ? ["-c:v", "libx265", "-crf", "8", "-tag:v", "hvc1"]
                                                      : ["-c:v", "libx264", "-crf", "8"]
                args += ["-ss", "\(offset)", "-i", src, "-t", sampleSeconds, "-map", "0:v",
                         "-map_metadata", "0", "-fps_mode", "passthrough", "-preset", "veryfast"] + encoder
                if let ct = info?.creationTime {
                    let shifted = creationTimeString(ct.addingTimeInterval(TimeInterval(offset)))
                    args += ["-metadata", "creation_time=\(shifted)", "-metadata:s:v:0", "creation_time=\(shifted)"]
                }
            } else {
                dstName = file
                args += ["-i", src, "-t", sampleSeconds, "-map", "0:v", "-map_metadata", "0", "-c", "copy"]
            }
            args += ["-y", eventDir.appendingPathComponent(dstName).path]
            let (st, log) = try await Proc.run(ffmpeg, args)
            guard st == 0 else {
                throw PreviewError(message: "Couldn't read \(file) from the input folder.", detail: tail(log))
            }
        }
        let eventJSON = (clip.eventFolder as NSString).appendingPathComponent("event.json")
        if fm.fileExists(atPath: eventJSON) {
            try? fm.copyItem(atPath: eventJSON, toPath: eventDir.appendingPathComponent("event.json").path)
        }
        try "\(offset)".write(to: done, atomically: true, encoding: .utf8)
        return (eventDir, offset)
    }

    static func tail(_ s: String, lines: Int = 25) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false).suffix(lines).joined(separator: "\n")
    }

    /// FNV-1a, so cache folder names are stable between launches.
    static func stableHash(_ s: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        return String(h, radix: 16)
    }
}

@MainActor
final class PreviewModel: ObservableObject {
    @Published private(set) var image: NSImage?
    @Published private(set) var pixelSize: CGSize?
    @Published private(set) var result: PreviewResult?
    @Published private(set) var error: PreviewError?
    @Published private(set) var isUpdating = false

    private var task: Task<Void, Never>?
    private var lastKey: String?

    /// Re-render when anything that affects the picture changed (debounced),
    /// or right away when forced.
    func update(_ s: DashcamSettings, force: Bool = false) {
        let key = s.previewKey
        if !force && key == lastKey { return }
        lastKey = key
        task?.cancel()
        isUpdating = true
        task = Task { [weak self] in
            if !force { try? await Task.sleep(nanoseconds: 600_000_000) }
            if Task.isCancelled { return }
            do {
                let r = try await PreviewRenderer.render(s)
                if Task.isCancelled { return }
                self?.show(r)
            } catch is CancellationError {
                return
            } catch let e as PreviewError {
                if Task.isCancelled { return }
                self?.fail(e)
            } catch {
                if Task.isCancelled { return }
                self?.fail(PreviewError(message: error.localizedDescription))
            }
        }
    }

    private func show(_ r: PreviewResult) {
        let rep = NSBitmapImageRep(data: r.frame)
        image = NSImage(data: r.frame)
        pixelSize = rep.map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) }
        result = r
        error = nil
        isUpdating = false
    }

    private func fail(_ e: PreviewError) {
        image = nil
        pixelSize = nil
        result = nil
        error = e
        isUpdating = false
    }
}

// MARK: - Log view (NSTextView is much faster than SwiftUI Text for big logs)

struct LogView: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.isEditable = false
        tv.isSelectable = true
        tv.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        tv.textContainerInset = NSSize(width: 6, height: 6)
        tv.drawsBackground = true
        tv.backgroundColor = .textBackgroundColor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let tv = scroll.documentView as! NSTextView
        guard tv.string != text else { return }
        let atBottom = scroll.contentView.bounds.maxY >= tv.bounds.maxY - 20
        tv.string = text
        if atBottom || text.count < 200 { tv.scrollToEndOfDocument(nil) }
    }
}

// MARK: - File pickers

enum Picker2 {
    static func folders(multiple: Bool = true, startAt: String? = nil) -> [String] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = multiple
        panel.prompt = "Choose"
        if let s = startAt { panel.directoryURL = URL(fileURLWithPath: s) }
        return panel.runModal() == .OK ? panel.urls.map(\.path) : []
    }

    static func file(startAt: String? = nil) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        if let s = startAt { panel.directoryURL = URL(fileURLWithPath: s) }
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}

/// TeslaCam folders on any mounted volume, e.g. /Volumes/TESLADRIVE/TeslaCam/SavedClips.
func detectTeslaCamFolders() -> [String] {
    let fm = FileManager.default
    let vols = (try? fm.contentsOfDirectory(atPath: "/Volumes")) ?? []
    var found: [String] = []
    for v in vols.sorted() {
        for sub in ["SavedClips", "SentryClips", "RecentClips"] {
            let p = "/Volumes/\(v)/TeslaCam/\(sub)"
            if fm.fileExists(atPath: p) { found.append(p) }
        }
    }
    return found
}

func pathExists(_ p: String) -> Bool { FileManager.default.fileExists(atPath: p) }

/// The path itself if it exists, otherwise its nearest existing parent folder.
func nearestExisting(_ path: String) -> String {
    var p = path
    while !p.isEmpty && p != "/" && !pathExists(p) { p = (p as NSString).deletingLastPathComponent }
    return p.isEmpty ? "/" : p
}

// MARK: - Preview pane

struct PreviewPane: View {
    @ObservedObject var model: PreviewModel
    let settings: DashcamSettings
    let eventCount: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Color.black)
                if let img = model.image {
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .padding(4)
                        .opacity(model.isUpdating ? 0.35 : 1)
                }
                if model.isUpdating {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text("Rendering preview with tesla_dashcam…")
                            .font(.callout).foregroundStyle(.white)
                    }
                } else if let e = model.error {
                    errorView(e)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                GridRow {
                    label("Video size")
                    Text(model.pixelSize.map { "\(Int($0.width)) × \(Int($0.height)) pixels" } ?? "—")
                }
                GridRow {
                    label("Preview of")
                    Text(sampleText).lineLimit(2)
                }
                GridRow {
                    label("Saves to")
                    Text(settings.outputFolder).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                GridRow {
                    label("Will create")
                    Text(createText)
                }
            }
            .font(.callout)

            VStack(alignment: .leading, spacing: 2) {
                Text("Rendered by tesla_dashcam itself from a \(PreviewRenderer.sampleSeconds)-second sample of your footage, using exactly these settings.")
                Text("Refreshes on its own when you change a setting that affects the picture.")
                ForEach(notes, id: \.self) { Text($0) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func label(_ s: String) -> some View {
        Text(s).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
    }

    private func errorView(_ e: PreviewError) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(e.message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            if let d = e.detail, !d.isEmpty {
                ScrollView {
                    Text(d)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.8))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 160)
            }
        }
        .padding(14)
    }

    private var sampleText: String {
        guard let r = model.result else { return "—" }
        let c = r.clip
        let event = (c.eventFolder as NSString).pathComponents.suffix(2).joined(separator: "/")
        let at = r.sampleOffset > 0 ? "\(r.sampleOffset) s into the clip at \(c.timeText)" : "start of the clip at \(c.timeText)"
        return "\(event), \(at) · cameras: \(c.cameraNames.joined(separator: ", "))"
    }

    private var createText: String {
        guard let n = eventCount else { return "Counting events…" }
        if n == 0 { return "Nothing — no clips found" }
        let events = n == 1 ? "1 event" : "\(n) events"
        return settings.merge ? "1 merged video from \(events)" : (n == 1 ? "1 video" : "\(n) videos, one per event")
    }

    private var notes: [String] {
        var n: [String] = []
        if settings.motionOnly || !settings.speedup.trimmingCharacters(in: .whitespaces).isEmpty {
            n.append("Fast-forward and speed settings change playback, not how a frame looks.")
        }
        if settings.titleScreenMap {
            n.append("Shown after the map title screen that opens the video.")
        }
        if !settings.startTimestamp.isEmpty || !settings.endTimestamp.isEmpty
            || settings.extraArgs.contains("_offset") || settings.extraArgs.contains("_timestamp")
        {
            n.append("Time range and offset options aren't applied to the preview sample, so the real video may start at a later moment.")
        }
        return n
    }
}

// MARK: - Main view

enum OutputTab: Hashable { case preview, log }

struct ContentView: View {
    @State private var s = DashcamSettings.load()
    @StateObject private var runner = Runner()
    @StateObject private var preview = PreviewModel()
    @State private var detected: [String] = []
    @State private var tab: OutputTab = .preview
    @State private var eventCount: Int? = nil
    /// nil = not checked yet; otherwise whether the ffmpeg we'd use can draw the timestamp.
    @State private var ffmpegDrawtext: Bool? = nil

    var body: some View {
        HSplitView {
            settingsForm
                .frame(minWidth: 440, idealWidth: 480, maxWidth: 620)
            outputPane
                .frame(minWidth: 460)
        }
        .frame(minWidth: 940, minHeight: 680)
        .onChange(of: s) { _, new in
            new.save()
            if !runner.isRunning { preview.update(new) }
        }
        .onChange(of: s.sources) { _, _ in rescanEvents() }
        .onChange(of: runner.isRunning) { _, running in
            if !running { preview.update(s) }
        }
        .onAppear {
            detected = detectTeslaCamFolders()
            rescanEvents()
            preview.update(s, force: true)
        }
        .task { await checkFFmpeg() }
    }

    private func checkFFmpeg() async {
        let ok = await Task.detached { FFmpeg.find().map(FFmpeg.supportsDrawtext) ?? false }.value
        ffmpegDrawtext = ok
    }

    private func rescanEvents() {
        let sources = s.sources
        eventCount = nil
        Task {
            let n = await Task.detached { TeslaCam.eventFolders(sources: sources).count }.value
            if sources == s.sources { eventCount = n }
        }
    }

    // MARK: Settings form

    private var settingsForm: some View {
        Form {
            Section("Input clips") {
                if s.sources.isEmpty {
                    Text("No folders yet — add the TeslaCam folder(s) to process.")
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(s.sources.enumerated()), id: \.offset) { i, path in
                    HStack {
                        Image(systemName: pathExists(path) ? "folder.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(pathExists(path) ? Color.accentColor : .orange)
                            .help(pathExists(path) ? "Found" : "Not found — is the drive plugged in?")
                        Text(path).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        Spacer()
                        Button { s.sources.remove(at: i) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .help("Remove")
                    }
                }
                HStack {
                    Button("Add Folder…") {
                        let start = s.sources.last.map { ($0 as NSString).deletingLastPathComponent }
                        for f in Picker2.folders(startAt: start) where !s.sources.contains(f) {
                            s.sources.append(f)
                        }
                    }
                    Menu("Add TeslaCam Folder") {
                        if detected.isEmpty {
                            Text("No TeslaCam drive found")
                        }
                        ForEach(detected, id: \.self) { p in
                            Button(p) { if !s.sources.contains(p) { s.sources.append(p) } }
                        }
                        Divider()
                        Button("Rescan Drives") { detected = detectTeslaCamFolders() }
                    }
                    .fixedSize()
                }
            }

            Section("Output") {
                HStack {
                    TextField("Save to", text: $s.processedRoot)
                    Button("Choose…") {
                        if let f = Picker2.folders(multiple: false, startAt: nearestExisting(s.processedRoot)).first {
                            s.processedRoot = f
                        }
                    }
                }
                Toggle("Subfolder named after the input folder", isOn: $s.subfolderPerSource)
                LabeledContent("Videos go to") {
                    Text(s.outputFolder).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                if let p = s.outputProblem {
                    Label(p, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(.caption)
                }
                Toggle("Merge events into one video", isOn: $s.merge)
                if s.merge {
                    TextField("Merge grouping template", text: $s.mergeTemplate,
                              prompt: Text("optional, e.g. {start_timestamp}"))
                }
                Toggle("Fast-forward when there's no motion", isOn: $s.motionOnly)
                Toggle("Skip videos that already exist", isOn: $s.skipExisting)
                Toggle("Keep intermediate clip files", isOn: $s.keepIntermediate)
                TextField("Speed up ×", text: $s.speedup, prompt: Text("e.g. 2 (blank = normal)"))
            }

            Section("Layout") {
                Picker("Layout", selection: $s.layout) {
                    ForEach(["FULLSCREEN", "MOSAIC", "PERSPECTIVE", "CROSS", "DIAMOND", "HORIZONTAL", "WIDESCREEN"],
                            id: \.self) { Text($0.capitalized).tag($0) }
                }
                Text(layoutHelp).font(.caption).foregroundStyle(.secondary)
                Picker("Side & rear view", selection: $s.view) {
                    Text("Default").tag("default")
                    Text("Looking backwards (--rear)").tag("rear")
                    Text("As in mirror (--mirror)").tag("mirror")
                }
                Picker("Left/right cameras", selection: $s.swap) {
                    Text("Default").tag("default")
                    Text("Swap (--swap)").tag("swap")
                    Text("Don't swap (--no-swap)").tag("noswap")
                }
                Toggle("Swap front and rear", isOn: $s.swapFrontRear)
                Toggle("Swap pillar cameras", isOn: $s.swapPillar)
                Toggle("Show map title screen", isOn: $s.titleScreenMap)
            }

            Section("Cameras to include") {
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)]) {
                    Toggle("Front", isOn: inverted($s.noFront))
                    Toggle("Rear", isOn: inverted($s.noRear))
                    Toggle("Left repeater", isOn: inverted($s.noLeft))
                    Toggle("Right repeater", isOn: inverted($s.noRight))
                    Toggle("Left pillar", isOn: inverted($s.noLeftPillar))
                    Toggle("Right pillar", isOn: inverted($s.noRightPillar))
                }
            }

            Section("Encoding") {
                Picker("Quality", selection: $s.quality) {
                    ForEach(["LOWEST", "LOWER", "LOW", "MEDIUM", "HIGH"], id: \.self) { Text($0.capitalized).tag($0) }
                }
                Picker("Compression", selection: $s.compression) {
                    ForEach(["ultrafast", "superfast", "veryfast", "faster", "fast", "medium", "slow", "slower", "veryslow"],
                            id: \.self) { Text($0).tag($0) }
                }
                Text("Slower compression = smaller file, same quality, longer wait.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Timestamp overlay") {
                Toggle("Show timestamp", isOn: inverted($s.noTimestamp))
                if timestampUnsupported {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Your ffmpeg can't draw timestamps. Install the full version, or turn the timestamp off.",
                              systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange).font(.caption)
                        HStack {
                            Text("brew install ffmpeg-full")
                                .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            Spacer()
                            Button("Check Again") { Task { await checkFFmpeg() } }
                        }
                    }
                }
                HStack {
                    TextField("Font", text: $s.font, prompt: Text("default font"))
                    Button("Choose…") {
                        if let f = Picker2.file(startAt: "/Library/Fonts") { s.font = f }
                    }
                }
                TextField("Font size", text: $s.fontSize, prompt: Text("automatic"))
            }

            Section("Only clips between (optional)") {
                TextField("Start", text: $s.startTimestamp, prompt: Text("e.g. 2026-11-30T08:00"))
                TextField("End", text: $s.endTimestamp, prompt: Text("e.g. 2026-11-30T18:00"))
            }

            Section("Advanced") {
                Picker("Run tesla_dashcam", selection: $s.runMode) {
                    Text("From source code").tag("source")
                    Text("Installed program").tag("binary")
                }
                if s.runMode == "source" {
                    HStack {
                        TextField("Source folder", text: $s.sourceRepo)
                        Button("Choose…") {
                            if let f = Picker2.folders(multiple: false, startAt: s.sourceRepo).first {
                                s.sourceRepo = f
                            }
                        }
                    }
                    if s.sourceReady {
                        HStack {
                            Label("Python environment ready.", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green).font(.caption)
                            Spacer()
                            Button("Update Packages") { setUpSource() }
                                .disabled(runner.isRunning)
                        }
                    } else {
                        HStack {
                            Label("Python environment not set up yet.", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange).font(.caption)
                            Spacer()
                            Button("Set Up") { setUpSource() }
                                .disabled(runner.isRunning)
                        }
                    }
                } else {
                    HStack {
                        TextField("Program", text: $s.executable)
                        Button("Choose…") {
                            if let f = Picker2.file(startAt: "/Applications") { s.executable = f }
                        }
                    }
                    if !FileManager.default.isExecutableFile(atPath: s.executable) {
                        Label("No program found at this path.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange).font(.caption)
                    }
                }
                TextField("Extra arguments", text: $s.extraArgs, prompt: Text("e.g. --fps 30 --loglevel DEBUG"))
                Button("Reset All Settings to My Defaults") {
                    let (mode, repo, exe) = (s.runMode, s.sourceRepo, s.executable)
                    s = DashcamSettings()
                    (s.runMode, s.sourceRepo, s.executable) = (mode, repo, exe)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Command, preview and log

    private var outputPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Command").font(.headline)
            Text(s.commandLine)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))

            HStack {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(s.commandLine, forType: .string)
                } label: { Label("Copy Command", systemImage: "doc.on.doc") }
                Spacer()
                Button {
                    NSWorkspace.shared.open(URL(fileURLWithPath: nearestExisting(s.outputFolder)))
                } label: { Label("Show Output Folder", systemImage: "folder") }
            }

            HStack {
                Picker("", selection: $tab) {
                    Text("Preview").tag(OutputTab.preview)
                    Text("Log").tag(OutputTab.log)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                if runner.isRunning { ProgressView().controlSize(.small) }
                Spacer()
                if tab == .preview {
                    Button {
                        rescanEvents()
                        preview.update(s, force: true)
                    } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                        .disabled(runner.isRunning)
                } else {
                    Button("Clear") { runner.clear() }.disabled(runner.isRunning)
                }
            }

            Group {
                if tab == .preview {
                    PreviewPane(model: preview, settings: s, eventCount: eventCount)
                } else {
                    LogView(text: runner.log)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.25)))
                }
            }
            .frame(maxHeight: .infinity)

            HStack {
                if let problem = runProblem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(.callout)
                }
                Spacer()
                if runner.isRunning {
                    Button(role: .destructive) { runner.stop() } label: {
                        Label("Stop", systemImage: "stop.fill").frame(minWidth: 90)
                    }
                    .controlSize(.large)
                    .keyboardShortcut(".", modifiers: .command)
                } else {
                    Button {
                        tab = .log
                        let l = s.launch
                        runner.run(executable: l.executable, arguments: l.arguments, directory: l.directory,
                                   commandLine: s.commandLine)
                    } label: {
                        Label("Create Video", systemImage: "play.fill").frame(minWidth: 120)
                    }
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(runProblem != nil)
                }
            }
        }
        .padding(14)
    }

    private var runProblem: String? {
        if let p = s.programProblem { return p }
        if timestampUnsupported { return "ffmpeg can't draw timestamps — see Timestamp overlay." }
        if let p = s.outputProblem { return p }
        if s.sources.isEmpty { return "Add at least one input folder." }
        if !s.sources.contains(where: pathExists) { return "Input folder not found — is the drive plugged in?" }
        return nil
    }

    /// Only matters when running from source: a built tesla_dashcam bundles its own ffmpeg.
    private var timestampUnsupported: Bool {
        s.runMode == "source" && !s.noTimestamp && ffmpegDrawtext == false
    }

    private var layoutHelp: String {
        switch s.layout {
        case "FULLSCREEN": return "Front camera large on top, other cameras smaller underneath."
        case "MOSAIC": return "Front and rear on top, pillar and side cameras smaller underneath."
        case "PERSPECTIVE": return "Like Fullscreen, with pillar and side cameras shown in perspective."
        case "CROSS": return "Front on top, pillars then sides underneath, rear at the bottom."
        case "DIAMOND": return "Front top-center, pillars beside it, sides beside the rear at the bottom."
        case "HORIZONTAL": return "All cameras in one row: left, left pillar, front, rear, right pillar, right."
        case "WIDESCREEN": return "Wide layout."
        default: return ""
        }
    }

    /// Create (or refresh) <repo>/.venv and install tesla_dashcam's requirements into it.
    private func setUpSource() {
        tab = .log
        let repo = ShellWords.quote(s.sourceRepo)
        let script = """
            set -e
            cd \(repo)
            [ -x .venv/bin/python ] || python3 -m venv .venv
            .venv/bin/python -m pip install --upgrade pip
            .venv/bin/python -m pip install -r requirements.txt
            echo
            .venv/bin/python -m tesla_dashcam --version
            """
        // The "ready" status re-checks on its own when the run ends and the view refreshes.
        runner.run(executable: "/bin/zsh", arguments: ["-c", script],
                   commandLine: "Setting up Python environment in \(s.sourceRepo)/.venv")
    }

    private func inverted(_ b: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { !b.wrappedValue }, set: { b.wrappedValue = !$0 })
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct TeslaDashcamApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        Window("Tesla Dashcam", id: "main") {
            ContentView()
        }
        .defaultSize(width: 1180, height: 820)
    }
}
