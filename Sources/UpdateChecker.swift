import Foundation

enum UpdateCheckResult {
    case updateAvailable(ReleaseInfo)
    case upToDate(currentVersion: String)
    case failed(String)
}

struct ReleaseInfo: Equatable {
    let version: String
    let tagName: String
    let releaseURL: URL
    let notes: String
}

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Stop before downloading HTML; the 302 Location header already contains the latest tag.
        completionHandler(nil)
    }
}

/// Lightweight, zero-dependency GitHub Releases update checker.
/// Uses an ephemeral URLSession so no HTTP caches or cookies are ever written to disk.
final class UpdateChecker {
    static let releasesPageURL = URL(string: "https://github.com/yuanzhizhuu/wave/releases/latest")!
    private static let latestAPIURL = URL(string: "https://api.github.com/repos/yuanzhizhuu/wave/releases/latest")!
    private static let nextCheckKey = "wave.update.nextCheckTimestamp"
    private static let legacyLastSilentCheckKey = "wave.update.lastSilentCheckTimestamp"
    private static let skippedVersionKey = "wave.update.skippedVersion"
    private static let lastAutoPromptedVersionKey = "wave.update.lastAutoPromptedVersion"
    static let automaticCheckInterval: TimeInterval = 24 * 60 * 60
    static let failureRetryInterval: TimeInterval = 60 * 60
    /// Short freshness window so repeated clicks reuse a brand-new result instantly while stale caches re-check for newer releases.
    static let cachedReleaseFreshnessInterval: TimeInterval = 5 * 60
    private static let notesEnrichmentTimeout: TimeInterval = 2.0

    /// Invoked on the main thread whenever the next automatic check timer should be rescheduled.
    var onScheduleNextCheck: ((TimeInterval) -> Void)?

    /// Invoked on the main thread whenever checking state or cached release availability changes.
    var onCheckingStateChanged: ((Bool) -> Void)?

    private struct GitHubReleasePayload: Decodable {
        let tag_name: String
        let html_url: String
        let body: String?
        let draft: Bool?
        let prerelease: Bool?
    }

    private let defaults: UserDefaults
    private let nowProvider: () -> TimeInterval
    private let customCheckRunner: ((String, @escaping (UpdateCheckResult) -> Void) -> Void)?
    private(set) var isChecking = false
    private(set) var availableRelease: ReleaseInfo?
    private var availableReleaseCheckedAt: TimeInterval?
    private var pendingCompletions: [(UpdateCheckResult) -> Void] = []

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0"
    }

    var skippedVersion: String? {
        get { defaults.string(forKey: Self.skippedVersionKey) }
        set {
            if let newValue, !newValue.isEmpty {
                defaults.set(newValue, forKey: Self.skippedVersionKey)
            } else {
                defaults.removeObject(forKey: Self.skippedVersionKey)
            }
        }
    }

    /// Marks a version as skipped so automatic checks won't auto-prompt for it again.
    func skipVersion(_ version: String) {
        skippedVersion = version
    }

    /// Returns true if an automatic check should present the update window for this release.
    func shouldAutoPrompt(for release: ReleaseInfo) -> Bool {
        if skippedVersion == release.version {
            return false
        }
        return defaults.string(forKey: Self.lastAutoPromptedVersionKey) != release.version
    }

    func markAutoPrompted(version: String) {
        defaults.set(version, forKey: Self.lastAutoPromptedVersionKey)
    }

    /// Returns the cached available release only when it is unskipped and still within `cachedReleaseFreshnessInterval`.
    /// Older cached entries return `nil` so explicit user clicks re-check GitHub for an even newer release.
    func freshAvailableRelease(now: TimeInterval? = nil) -> ReleaseInfo? {
        let currentTime = now ?? nowProvider()
        guard let release = availableRelease,
              skippedVersion != release.version,
              let checkedAt = availableReleaseCheckedAt,
              currentTime >= checkedAt,
              (currentTime - checkedAt) < Self.cachedReleaseFreshnessInterval else {
            return nil
        }
        return release
    }

    init(
        defaults: UserDefaults = .standard,
        nowProvider: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 },
        customCheckRunner: ((String, @escaping (UpdateCheckResult) -> Void) -> Void)? = nil
    ) {
        self.defaults = defaults
        self.nowProvider = nowProvider
        self.customCheckRunner = customCheckRunner
    }

    private static func makeEphemeralConfiguration(
        requestTimeout: TimeInterval = 10,
        resourceTimeout: TimeInterval = 15
    ) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = resourceTimeout
        return config
    }

    /// Computes remaining seconds until the next scheduled update check (normal 24h cycle or 1h failure retry) is due,
    /// handling system clock rollbacks and legacy timestamp migration safely.
    func remainingIntervalUntilNextCheck(now: TimeInterval? = nil) -> TimeInterval {
        let currentTime = now ?? nowProvider()
        let storedNext = defaults.double(forKey: Self.nextCheckKey)
        if storedNext > 0 {
            let remaining = storedNext - currentTime
            if remaining > Self.automaticCheckInterval {
                // System clock rolled back; re-anchor to a fresh interval rather than waiting indefinitely.
                defaults.set(currentTime + Self.automaticCheckInterval, forKey: Self.nextCheckKey)
                return Self.automaticCheckInterval
            }
            return max(0, remaining)
        }

        // Backward-compatible read path for upgrades from versions that stored lastSilentCheckTimestamp.
        let legacyLastCheck = defaults.double(forKey: Self.legacyLastSilentCheckKey)
        guard legacyLastCheck > 0 else { return 0 }
        if legacyLastCheck > currentTime {
            defaults.set(currentTime + Self.automaticCheckInterval, forKey: Self.nextCheckKey)
            defaults.removeObject(forKey: Self.legacyLastSilentCheckKey)
            return Self.automaticCheckInterval
        }
        let elapsed = currentTime - legacyLastCheck
        return max(0, Self.automaticCheckInterval - elapsed)
    }

    /// Performs a silent background check (on app launch when `force == true`, or once every 24 hours).
    /// Never surfaces errors; invokes `onUpdateFound` on the main thread only when a newer release exists.
    func checkAutomatically(force: Bool = false, onUpdateFound: @escaping (ReleaseInfo) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if !force {
                let remaining = self.remainingIntervalUntilNextCheck()
                if remaining > 0 {
                    // Triggered early (e.g., timer drift or wake before due); reschedule for exact remaining time.
                    self.onScheduleNextCheck?(remaining)
                    return
                }
            }
            guard !self.isChecking else { return }

            self.enqueueCheck { result in
                if case .updateAvailable(let release) = result {
                    onUpdateFound(release)
                }
            }
        }
    }

    /// Performs an explicit user-initiated update check.
    /// If a background check is already in flight, coalesces onto it so the user always gets a response.
    func checkManually(completion: @escaping (UpdateCheckResult) -> Void) {
        if Thread.isMainThread {
            enqueueCheck(completion: completion)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.enqueueCheck(completion: completion)
            }
        }
    }

    private func enqueueCheck(completion: @escaping (UpdateCheckResult) -> Void) {
        pendingCompletions.append(completion)
        guard !isChecking else { return }
        performCheck()
    }

    private func performCheck() {
        isChecking = true
        onCheckingStateChanged?(true)
        let current = currentVersion

        if let customCheckRunner {
            customCheckRunner(current) { [weak self] result in
                self?.finishCheck(with: result)
            }
            return
        }

        // Primary: fast, non-rate-limited HEAD request to /releases/latest (302 Location -> /releases/tag/vX.Y.Z).
        var request = URLRequest(url: Self.releasesPageURL)
        request.httpMethod = "HEAD"
        request.setValue("Wave/\(current)", forHTTPHeaderField: "User-Agent")

        let redirectSession = URLSession(
            configuration: Self.makeEphemeralConfiguration(),
            delegate: NoRedirectDelegate(),
            delegateQueue: nil
        )
        let task = redirectSession.dataTask(with: request) { [weak self] _, response, error in
            guard let self else { return }

            if let error {
                self.finishCheck(with: .failed(error.localizedDescription))
                return
            }

            guard let http = response as? HTTPURLResponse else {
                self.finishCheck(with: .failed("Empty response"))
                return
            }

            if (300...399).contains(http.statusCode),
               let location = http.value(forHTTPHeaderField: "Location") {
                let parsed = Self.parseRedirectLocation(location, currentVersion: current)
                switch parsed {
                case .updateAvailable(let release):
                    // Enrich with release notes from GitHub API if not rate-limited; never fail if API is unavailable.
                    self.enrichWithReleaseNotes(for: release)
                case .upToDate, .failed:
                    self.finishCheck(with: parsed)
                }
                return
            }

            // Fallback to GitHub API if redirect header was not returned.
            self.performAPIFallback(currentVersion: current)
        }
        task.resume()
        redirectSession.finishTasksAndInvalidate()
    }

    private func enrichWithReleaseNotes(for release: ReleaseInfo) {
        var request = URLRequest(url: Self.latestAPIURL)
        request.timeoutInterval = Self.notesEnrichmentTimeout
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Wave/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let apiSession = URLSession(
            configuration: Self.makeEphemeralConfiguration(
                requestTimeout: Self.notesEnrichmentTimeout,
                resourceTimeout: Self.notesEnrichmentTimeout + 0.5
            )
        )
        let task = apiSession.dataTask(with: request) { [weak self] data, response, _ in
            guard let self else { return }
            if let http = response as? HTTPURLResponse,
               http.statusCode == 200,
               let data,
               let payload = try? JSONDecoder().decode(GitHubReleasePayload.self, from: data),
               Self.normalizeVersion(payload.tag_name) == release.version {
                let enriched = ReleaseInfo(
                    version: release.version,
                    tagName: release.tagName,
                    releaseURL: release.releaseURL,
                    notes: Self.summarizeNotes(payload.body ?? "")
                )
                self.finishCheck(with: .updateAvailable(enriched))
            } else {
                self.finishCheck(with: .updateAvailable(release))
            }
        }
        task.resume()
        apiSession.finishTasksAndInvalidate()
    }

    private func performAPIFallback(currentVersion: String) {
        var request = URLRequest(url: Self.latestAPIURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Wave/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let apiSession = URLSession(configuration: Self.makeEphemeralConfiguration())
        let task = apiSession.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            let result: UpdateCheckResult
            if let error {
                result = .failed(error.localizedDescription)
            } else if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                result = .failed("HTTP \(http.statusCode)")
            } else if let data {
                result = Self.parseRelease(data: data, currentVersion: currentVersion)
            } else {
                result = .failed("Empty response")
            }
            self.finishCheck(with: result)
        }
        task.resume()
        apiSession.finishTasksAndInvalidate()
    }

    private func finishCheck(with result: UpdateCheckResult) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isChecking = false
            let now = self.nowProvider()
            let nextDelay: TimeInterval
            switch result {
            case .updateAvailable(let release):
                self.availableRelease = release
                self.availableReleaseCheckedAt = now
                nextDelay = Self.automaticCheckInterval
            case .upToDate:
                self.availableRelease = nil
                self.availableReleaseCheckedAt = nil
                nextDelay = Self.automaticCheckInterval
            case .failed:
                nextDelay = Self.failureRetryInterval
            }
            self.defaults.set(now + nextDelay, forKey: Self.nextCheckKey)
            self.defaults.removeObject(forKey: Self.legacyLastSilentCheckKey)
            self.onScheduleNextCheck?(nextDelay)
            self.onCheckingStateChanged?(false)
            let completions = self.pendingCompletions
            self.pendingCompletions.removeAll()
            for handler in completions {
                handler(result)
            }
        }
    }

    static func parseRedirectLocation(_ location: String, currentVersion: String) -> UpdateCheckResult {
        let marker = "/releases/tag/"
        guard let range = location.range(of: marker) else {
            return .failed("No release tag in redirect")
        }
        let rawTag = String(location[range.upperBound...])
            .split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
        let decodedTag = rawTag.removingPercentEncoding ?? rawTag
        if isPrereleaseTag(decodedTag) {
            return .upToDate(currentVersion: currentVersion)
        }
        let remoteVersion = normalizeVersion(decodedTag)
        guard let comparison = compareVersions(remoteVersion, currentVersion) else {
            return .failed("Unrecognized version format")
        }

        if comparison > 0 {
            let safeURL: URL
            if let parsed = URL(string: location, relativeTo: Self.releasesPageURL)?.absoluteURL,
               parsed.scheme == "https",
               parsed.host == "github.com",
               parsed.path.hasPrefix("/yuanzhizhuu/wave/") {
                safeURL = parsed
            } else {
                safeURL = releasesPageURL
            }

            let release = ReleaseInfo(
                version: remoteVersion,
                tagName: decodedTag,
                releaseURL: safeURL,
                notes: ""
            )
            return .updateAvailable(release)
        }

        return .upToDate(currentVersion: currentVersion)
    }

    private static func parseRelease(data: Data, currentVersion: String) -> UpdateCheckResult {
        guard let payload = try? JSONDecoder().decode(GitHubReleasePayload.self, from: data) else {
            return .failed("Invalid response")
        }

        if payload.draft == true || payload.prerelease == true {
            return .upToDate(currentVersion: currentVersion)
        }

        let remoteVersion = normalizeVersion(payload.tag_name)
        guard let comparison = compareVersions(remoteVersion, currentVersion) else {
            return .failed("Unrecognized version format")
        }

        if comparison > 0 {
            let safeURL: URL
            if let parsed = URL(string: payload.html_url),
               parsed.scheme == "https",
               parsed.host == "github.com",
               parsed.path.hasPrefix("/yuanzhizhuu/wave/") {
                safeURL = parsed
            } else {
                safeURL = releasesPageURL
            }

            let release = ReleaseInfo(
                version: remoteVersion,
                tagName: payload.tag_name,
                releaseURL: safeURL,
                notes: summarizeNotes(payload.body ?? "")
            )
            return .updateAvailable(release)
        }

        return .upToDate(currentVersion: currentVersion)
    }

    static func isPrereleaseTag(_ raw: String) -> Bool {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        guard let dashIndex = s.firstIndex(of: "-"), dashIndex > s.startIndex else {
            return false
        }
        return true
    }

    static func normalizeVersion(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        if let dashIndex = s.firstIndex(of: "-") {
            s = String(s[..<dashIndex])
        }
        return s
    }

    /// Compares two dot-separated numeric semantic versions.
    /// Returns > 0 if `lhs > rhs`, < 0 if `lhs < rhs`, 0 if equal, or `nil` if invalid.
    static func compareVersions(_ lhs: String, _ rhs: String) -> Int? {
        let leftRaw = normalizeVersion(lhs).split(separator: ".", omittingEmptySubsequences: false)
        let rightRaw = normalizeVersion(rhs).split(separator: ".", omittingEmptySubsequences: false)
        let leftParts = leftRaw.compactMap { Int($0) }
        let rightParts = rightRaw.compactMap { Int($0) }
        guard !leftParts.isEmpty, !rightParts.isEmpty,
              leftParts.count == leftRaw.count,
              rightParts.count == rightRaw.count,
              leftParts.allSatisfy({ $0 >= 0 }),
              rightParts.allSatisfy({ $0 >= 0 }) else {
            return nil
        }

        let count = max(leftParts.count, rightParts.count)
        for i in 0..<count {
            let l = i < leftParts.count ? leftParts[i] : 0
            let r = i < rightParts.count ? rightParts[i] : 0
            if l != r {
                return l > r ? 1 : -1
            }
        }
        return 0
    }

    static func summarizeNotes(_ raw: String) -> String {
        let linkRegex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^\)]+\)"#)
        let lines = raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                !line.isEmpty &&
                !line.hasPrefix("#") &&
                !line.hasPrefix(">")
            }
            .prefix(5)
            .map { line -> String in
                var cleaned = line
                    .replacingOccurrences(of: "**", with: "")
                    .replacingOccurrences(of: "`", with: "")
                if let linkRegex {
                    let fullRange = NSRange(cleaned.startIndex..., in: cleaned)
                    cleaned = linkRegex.stringByReplacingMatches(
                        in: cleaned,
                        range: fullRange,
                        withTemplate: "$1"
                    )
                }
                if cleaned.hasPrefix("- ") {
                    cleaned = "• " + cleaned.dropFirst(2)
                }
                return cleaned
            }

        return lines.joined(separator: "\n")
    }
}
