import AppKit
import Combine

@MainActor
final class PulseUpdater: ObservableObject {
    @Published var repository = PulseRepository.defaultName {
        didSet {
            release = nil
            lastChecked = nil
            status = parsedRepository == nil ? "仅支持官方 Garmean 发布仓库" : "准备检查 GitHub Releases"
        }
    }
    @Published var automaticChecks = AppPreferences.shared.object(forKey: "automaticUpdateChecks") as? Bool ?? true {
        didSet { AppPreferences.shared.set(automaticChecks, forKey: "automaticUpdateChecks") }
    }
    @Published private(set) var release: PulseRelease?
    @Published private(set) var isChecking = false
    @Published private(set) var isInstalling = false
    @Published private(set) var downloadProgress: Double?
    @Published private(set) var downloadedBytes: Int64 = 0
    @Published private(set) var totalDownloadBytes: Int64 = 0
    private var downloadSession: URLSession?
    private var downloadCancelled = false
    private var downloadID = UUID()
    @Published private(set) var status = "准备检查 GitHub Releases"
    @Published private(set) var lastChecked = AppPreferences.shared.object(forKey: "lastUpdateCheck") as? Date
    var onConfirmation: (() -> Void)?
    var canInstall: (() -> Bool)?
    init() {
        // A successful launch acknowledges only our own single-use staging directory.
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--garmean-ota"), args.indices.contains(i+1),
              let id = UUID(uuidString: args[i+1]), Bundle.main.bundleIdentifier == PulseRepository.appID else { return }
        let stage = PulseUpdatePreparation.stageDirectory(for: Bundle.main.bundleURL, id: id)
        let marker = stage.appendingPathComponent("ready")
        let version = currentVersion
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard FileManager.default.fileExists(atPath: stage.appendingPathComponent("Previous.app").path) else { return }
            try? Data(version.utf8).write(to: marker, options: [.withoutOverwriting])
        }
    }
    var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0.0" }
    var displayVersion: String { currentVersion }
    var parsedRepository: PulseRepository? { PulseRepository(repository) }
    // No launch argument or Info.plist can substitute release metadata or binaries.
    var validationFixture: URL? { nil }
    var architecture: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }
    var available: Bool {
        guard let release, let version = release.version, let current = PulseVersion(currentVersion) else { return false }
        return version > current
    }
    var installable: Bool {
        available &&
        Bundle.main.bundleIdentifier == PulseRepository.appID &&
        Bundle.main.bundleURL.lastPathComponent == PulseRepository.appName &&
        parsedRepository.flatMap { release?.asset(repository: $0, architecture: architecture) } != nil
    }
    private var schedule=PulseUpdateSchedule()

    func networkChanged(_ online:Bool) async {
        schedule.network(online)
        if online {await check(automatic:true)}
    }
    func check(automatic: Bool = false) async {
        guard !isChecking, !isInstalling else {return}
        if automatic && !schedule.start(at:Date(),lastSuccess:lastChecked,enabled:automaticChecks,busy:false) {return}
        guard let repo = parsedRepository else { status = "仅支持官方 Garmean 发布仓库"; return }
        isChecking = true; status = "正在检查可用更新"
        defer { isChecking = false }
        do {
            var request = URLRequest(url: repo.latestURL); request.timeoutInterval = 20
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version")
            request.setValue("Garmean/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            let session = URLSession(configuration: .ephemeral, delegate: ReleaseMetadataDelegate(), delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            let (data, response) = try await session.data(for: request)
            guard repo == parsedRepository else { return }
            guard let http = response as? HTTPURLResponse, http.url == repo.latestURL else { throw UpdateError.invalidResponse }
            if [403,429].contains(http.statusCode) {
                let seconds=http.value(forHTTPHeaderField:"Retry-After").flatMap(TimeInterval.init) ?? 3600
                schedule.retry(at:Date(),after:seconds)
                status="稍后自动重试"
                return
            }
            if http.statusCode==404 {
                release=nil
                status="暂无正式版本"
            } else {
                guard http.statusCode==200, data.count<=2_000_000 else {throw UpdateError.invalidResponse}
                let candidate=try JSONDecoder().decode(PulseRelease.self,from:data)
                guard !candidate.draft,!candidate.prerelease,candidate.version != nil,
                      repo.permitsReleaseURL(candidate.htmlURL,tag:candidate.tagName) else {throw UpdateError.invalidResponse}
                release=candidate
                status=available ? "发现新版本 \(candidate.tagName)":"已是最新版本 \(currentVersion)"
            }
            lastChecked=Date()
            AppPreferences.shared.set(lastChecked,forKey:"lastUpdateCheck")
            schedule.succeeded()
            // Silent background discovery. Only the in-panel badge changes.
            // Download and replacement remain exclusive to installConfirmed().
        } catch {
            schedule.retry(at:Date(),after:180)
            status="检查更新失败，稍后重试"
        }
    }
    func requestUpgrade() { if installable && !isInstalling { onConfirmation?() } }
    func skipVersion() { if let release, let repo = parsedRepository { AppPreferences.shared.set(release.tagName, forKey: "skippedUpdateVersion.\(repo.slug)") } }
    func cancelDownload() {
        guard isInstalling, downloadProgress != nil else { return }
        downloadCancelled = true; downloadSession?.invalidateAndCancel()
    }
    func installConfirmed() async {
        guard installable, !isInstalling, canInstall?() != false, let release, let repo = parsedRepository,
              let asset = release.asset(repository: repo, architecture: architecture) else { status = "请等待文件同步结束后再升级"; return }
        let requestID = UUID(); downloadID = requestID
        isInstalling = true; downloadCancelled = false; downloadedBytes = 0; totalDownloadBytes = Int64(asset.size); downloadProgress = 0
        status = "正在下载更新，账户和数据会保留"
        defer { isInstalling = false; downloadProgress = nil; downloadSession = nil }
        var handedOff = false
        let directory = AppPaths.directory("Updates").appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var request = URLRequest(url: asset.browserDownloadURL); request.timeoutInterval = 120
            request.setValue("Garmean/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            let delegate = ReleaseDownloadDelegate(originalURL: asset.browserDownloadURL, maximumBytes: asset.size) { [weak self] bytes in
                Task { @MainActor [weak self] in
                    guard let self, self.isInstalling, self.downloadID == requestID, self.downloadProgress != nil, !self.downloadCancelled else { return }
                    self.downloadedBytes = bytes
                    self.downloadProgress = min(1, Double(bytes) / Double(max(1, asset.size)))
                }
            }
            let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
            downloadSession = session
            defer { session.invalidateAndCancel() }
            let (temporary, response) = try await session.download(for: request)
            guard !downloadCancelled else { throw CancellationError() }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let finalURL = http.url, PulseUpdatePolicy.permitsRedirect(finalURL, originalURL: asset.browserDownloadURL) else { throw UpdateError.invalidResponse }
            let archive = directory.appendingPathComponent("release.zip")
            try FileManager.default.moveItem(at: temporary, to: archive)
            let size = (try FileManager.default.attributesOfItem(atPath: archive.path)[.size] as? NSNumber)?.intValue
            guard size == asset.size else { throw UpdateError.invalidArchive }
            downloadProgress = nil; downloadedBytes = Int64(asset.size)
            status = "校验安装包与应用签名"
            let target = Bundle.main.bundleURL
            guard let digest = asset.sha256 else { throw UpdateError.checksum }
            let cpu = architecture
            let prepared = try await Task.detached(priority: .utility) {
                guard try PulseUpdatePolicy.fileDigest(archive) == digest else { throw UpdateError.checksum }
                return try PulseUpdatePreparation.prepare(archive: archive, directory: directory, target: target, version: release.tagName, architecture: cpu)
            }.value
            defer {
                if !handedOff { try? FileManager.default.removeItem(at: prepared.directory) }
            }
            guard canInstall?() != false else { throw UpdateError.busy }
            guard repo == parsedRepository, self.release?.tagName == release.tagName,
                  !Task.isCancelled, !downloadCancelled else { throw CancellationError() }
            try PulseUpdatePreparation.handoff(prepared, target: target)
            handedOff = true
            status = "更新已校验，即将重新启动"
            NSApplication.shared.terminate(nil)
        } catch {
            status = downloadCancelled || error is CancellationError ? "下载已取消，可稍后重试" : "升级未完成：\(error.localizedDescription)"
        }
    }
}

private final class ReleaseMetadataDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private final class ReleaseDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let originalURL: URL
    let maximumBytes: Int
    private let progress: (Int64) -> Void
    // Only accessed on the session’s serial delegate queue.
    private var lastPercent = -1
    init(originalURL: URL, maximumBytes: Int, progress: @escaping (Int64) -> Void) {
        self.originalURL = originalURL; self.maximumBytes = maximumBytes; self.progress = progress
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map { PulseUpdatePolicy.permitsRedirect($0, originalURL: originalURL) } == true ? request : nil)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > maximumBytes || totalBytesExpectedToWrite > maximumBytes { downloadTask.cancel(); return }
        let percent = Int(Double(totalBytesWritten) / Double(max(1, maximumBytes)) * 100)
        if percent != lastPercent { lastPercent = percent; progress(totalBytesWritten) }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}

enum UpdateError: LocalizedError {
    case invalidResponse, invalidArchive, checksum, installLocation, identity, busy
    var errorDescription: String? {
        let text: String
        switch self {
        case .invalidResponse: text = "GitHub 返回的版本信息或下载地址无效"
        case .invalidArchive: text = "安装包大小、目录或格式不符合要求"
        case .checksum: text = "安装包 SHA-256 校验失败"
        case .installLocation: text = "无法替换当前应用，请先将软件放在可写的 Applications 文件夹"
        case .identity: text = "应用身份、版本、架构或签名校验失败"
        case .busy: text = "文件仍在同步，请完成后重试"
        }
        return L10n.text(text)
    }
}

enum PulseUpdatePreparation {
    static func command(_ executable: String, _ arguments: [String]) throws -> String {
        let process = Process(); process.executableURL = URL(fileURLWithPath: executable); process.arguments = arguments
        process.environment = ["LC_ALL": "C", "PATH": "/usr/bin:/bin"]
        let pipe = Pipe(); process.standardOutput = pipe; process.standardError = pipe
        try process.run(); let data = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError.identity }
        return String(decoding: data, as: UTF8.self)
    }
    static func prepare(archive: URL, directory: URL, target: URL, version: String, architecture: String) throws -> Staged {
        let paths = try command("/usr/bin/zipinfo", ["-1", archive.path]).split(separator: "\n").map(String.init)
        guard !paths.isEmpty, paths.count <= 10_000, paths.allSatisfy(PulseUpdatePolicy.archivePathIsSafe) else { throw UpdateError.invalidArchive }
        let listing = try command("/usr/bin/zipinfo", ["-l", archive.path])
        guard !listing.split(separator: "\n").contains(where: { $0.hasPrefix("l") }) else { throw UpdateError.invalidArchive }
        let totals = try command("/usr/bin/zipinfo", ["-t", archive.path])
        let expression = try NSRegularExpression(pattern: "([0-9]+) bytes uncompressed")
        guard let match = expression.firstMatch(in: totals, range: NSRange(totals.startIndex..., in: totals)),
              let range = Range(match.range(at: 1), in: totals), let expandedSize = Int(totals[range]), expandedSize < 500_000_000 else { throw UpdateError.invalidArchive }
        guard target.lastPathComponent == PulseRepository.appName else { throw UpdateError.installLocation }
        let expanded = directory.appendingPathComponent("Expanded", isDirectory: true)
        try FileManager.default.createDirectory(at: expanded, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: expanded) }
        _ = try command("/usr/bin/ditto", ["-x", "-k", archive.path, expanded.path])
        let app = expanded.appendingPathComponent(PulseRepository.appName, isDirectory: true)
        let manager = FileManager.default
        let parent = target.deletingLastPathComponent()
        guard target.resolvingSymlinksInPath().path == target.standardizedFileURL.path,
              manager.isWritableFile(atPath: parent.path) else { throw UpdateError.installLocation }
        // The release format has a single root. Allow only actual files and directories.
        guard try manager.contentsOfDirectory(atPath: expanded.path) == [PulseRepository.appName],
              let walk = manager.enumerator(atPath: expanded.path) else { throw UpdateError.invalidArchive }
        var bytes = 0
        for case let relative as String in walk {
            let info = try manager.attributesOfItem(atPath: expanded.appendingPathComponent(relative).path)
            let kind = info[.type] as? FileAttributeType
            guard kind == .typeDirectory || kind == .typeRegular else { throw UpdateError.invalidArchive }
            if kind == .typeRegular {
                bytes += (info[.size] as? NSNumber)?.intValue ?? 0
                guard bytes < 500_000_000 else { throw UpdateError.invalidArchive }
            }
        }
        let installed = try identity(of: target)
        let next = try identity(of: app)
        let expectedVersion = version.hasPrefix("v") ? String(version.dropFirst()) : version
        guard next.version == expectedVersion, next.numeric > installed.numeric,
              architecture == "arm64", let required = next.minimum else { throw UpdateError.identity }
        let system = ProcessInfo.processInfo.operatingSystemVersion
        guard required <= PulseVersion("\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)")! else { throw UpdateError.identity }
        let binary = app.appendingPathComponent("Contents/MacOS/Garmean")
        guard manager.isExecutableFile(atPath: binary.path) else { throw UpdateError.identity }
        _ = try command("/usr/bin/lipo", [binary.path, "-verify_arch", architecture])
        let current = try signature(of: target)
        let candidate = try signature(of: app)
        #if GARMEAN_OTA_LOCAL_FIXTURE
        guard current.team == nil && candidate.team == nil else {throw UpdateError.identity}
        #else
        guard let team=current.team,team==candidate.team else {throw UpdateError.identity}
        _ = try command("/usr/sbin/spctl",["--assess","--type","execute",app.path])
        #endif
        let id = UUID()
        let folder = stageDirectory(for: target, id: id)
        let stage = folder.appendingPathComponent(PulseRepository.appName, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            try manager.copyItem(at: app, to: stage)
            guard try signature(of: stage).hash == candidate.hash else { throw UpdateError.identity }
            return Staged(id: id, directory: folder, original: current.hash, replacement: candidate.hash, version: next.version)
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
    }

    static func identity(of app: URL) throws -> (version: String, numeric: PulseVersion, minimum: PulseVersion?) {
        let data = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == PulseRepository.appID,
              info["CFBundleExecutable"] as? String == "Garmean",
              info["CFBundlePackageType"] as? String == "APPL",
              let version = info["CFBundleShortVersionString"] as? String,
              let numeric = PulseVersion(version) else { throw UpdateError.identity }
        return (version, numeric, (info["LSMinimumSystemVersion"] as? String).flatMap(PulseVersion.init))
    }

    // Local ad hoc signatures are supported only by the inert fixture.
    // Production requires two validated Developer ID signatures and a matching team.
    static func signature(of app: URL) throws -> (hash: String, team: String?) {
        _ = try command("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        let lines = try command("/usr/bin/codesign", ["-d", "--verbose=4", app.path]).components(separatedBy: "\n")
        guard lines.contains("Identifier=" + PulseRepository.appID),
              let hash = lines.first(where: { $0.hasPrefix("CDHash=") }).map({ String($0.dropFirst(7)) }),
              hash.count == 40, hash.allSatisfy(\.isHexDigit) else { throw UpdateError.identity }
        #if GARMEAN_OTA_LOCAL_FIXTURE
        if lines.contains("Signature=adhoc") { return (hash, nil) }
        #endif
        guard let team = lines.first(where: { $0.hasPrefix("TeamIdentifier=") }).map({ String($0.dropFirst(15)) }),
              PulseUpdatePolicy.productionSignature(lines, team:team) else { throw UpdateError.identity }
        _ = try command("/usr/bin/codesign", ["--verify", "--strict", "-R=anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"\(team)\"", app.path])
        return (hash, team)
    }

    struct Staged {
        let id: UUID
        let directory: URL
        let original: String
        let replacement: String
        let version: String
    }
    static func stageDirectory(for target: URL, id: UUID) -> URL {
        target.deletingLastPathComponent().appendingPathComponent(".Garmean-update-" + id.uuidString, isDirectory: true)
    }

    // The helper is sealed into this executable. No downloaded script is executed.
    // Both app moves stay on the same volume. Keep the old copy until a live
    // event loop in the replacement acknowledges the exact expected version.
    static let helper = #"""
    set -eu
    umask 077
    pid=$1 target=$2 stage=$3 oldhash=$4 newhash=$5 nonce=$6 version=$7
    old="$stage/Previous.app"
    new="$stage/Garmean.app"
    valid() {
        /usr/bin/codesign --verify --deep --strict "$1" &&
        /usr/bin/codesign -d --verbose=4 "$1" 2>&1 | /usr/bin/grep -Fxq "CDHash=$2"
    }
    restore() {
        trap - EXIT HUP INT TERM
        if [ -d "$old" ]; then
            if [ -e "$target" ]; then
                /bin/mv "$target" "$stage/Failed.app" || exit 1
            fi
            /bin/mv "$old" "$target" || exit 1
        fi
        if valid "$target" "$oldhash"; then
            /usr/bin/open "$target" || true
        fi
        exit 1
    }
    count=0
    while kill -0 "$pid" 2>/dev/null; do
        count=$((count+1))
        [ "$count" -le 60 ] || exit 1
        /bin/sleep 1
    done
    trap restore EXIT HUP INT TERM
    valid "$target" "$oldhash"
    valid "$new" "$newhash"
    /bin/mv "$target" "$old"
    /bin/mv "$new" "$target"
    valid "$target" "$newhash"
    /usr/bin/open -n "$target" --args --garmean-ota "$nonce"
    count=0
    while [ ! -s "$stage/ready" ]; do
        count=$((count+1))
        [ "$count" -le 60 ] || exit 1
        /bin/sleep 1
    done
    [ "$(/bin/cat "$stage/ready")" = "$version" ]
    trap - EXIT HUP INT TERM
    /bin/rm -rf "$old"
    /bin/rm -f "$stage/ready"
    /bin/rmdir "$stage"
    """#

    static func handoff(_ staged: Staged, target: URL) throws {
        let helperProcess = Process()
        helperProcess.executableURL = URL(fileURLWithPath: "/bin/sh")
        helperProcess.arguments = ["-c", helper, "Garmean-updater", String(ProcessInfo.processInfo.processIdentifier),
                                   target.path, staged.directory.path, staged.original, staged.replacement,
                                   staged.id.uuidString, staged.version]
        helperProcess.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "C"]
        helperProcess.currentDirectoryURL = staged.directory.deletingLastPathComponent()
        helperProcess.standardInput = FileHandle.nullDevice
        helperProcess.standardOutput = FileHandle.nullDevice
        helperProcess.standardError = FileHandle.nullDevice
        try helperProcess.run()
    }
}
