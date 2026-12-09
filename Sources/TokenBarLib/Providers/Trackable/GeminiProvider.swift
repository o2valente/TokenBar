import Foundation

/// Tracks Gemini / Antigravity quota usage via `agy usage --json`
/// (or T3 Code's bundled `antigravity usage --json` CLI).
struct GeminiProvider: UsageProvider {
    let id: String
    let name: String
    let iconSymbol = "diamond"
    let dashboardURL: URL? = URL(string: "https://antigravity.google/docs/plans")

    private let executablePathOverride: String?

    init(instanceId: String = "gemini", label: String = "Gemini", executablePath: String? = nil) {
        self.id = instanceId
        self.name = label
        self.executablePathOverride = executablePath
    }

    func isAvailable() async -> Bool {
        resolveExecutable() != nil
    }

    func fetchUsage() async throws -> UsageSnapshot {
        guard let executable = resolveExecutable() else {
            throw ProviderError.executionFailed("Antigravity CLI (agy) not found")
        }

        let data = try await executeUsageCommand(executable: executable)
        return try Self.parseUsageJSON(data, providerId: id)
    }

    // MARK: - CLI Resolution

    private func resolveExecutable() -> String? {
        if let override = executablePathOverride, !override.isEmpty {
            let expanded = NSString(string: override).expandingTildeInPath
            if FileManager.default.isExecutableFile(atPath: expanded) {
                return expanded
            }
            return nil
        }
        return Self.defaultExecutablePath()
    }

    static func defaultExecutablePath() -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let envPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let agyDirs = envPath.split(separator: ":").map(String.init) + [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.local/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.bun/bin"
        ]

        for dir in agyDirs where !dir.isEmpty {
            let candidate = "\(dir)/agy"
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }

        // Fall back to T3 Code's bundled Antigravity ACP binary
        let t3Base = "\(home)/.t3/tools/antigravity-acp"
        for platform in ["darwin-arm64", "darwin-x64"] {
            let platformDir = "\(t3Base)/\(platform)"
            let activeFile = "\(platformDir)/active.json"
            if let activeData = try? Data(contentsOf: URL(fileURLWithPath: activeFile)),
               let activeJson = try? JSONSerialization.jsonObject(with: activeData) as? [String: Any],
               let releaseId = activeJson["releaseId"] as? String {
                let candidate = "\(platformDir)/versions/\(releaseId)/antigravity"
                if fm.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }

            let versionsDir = "\(platformDir)/versions"
            if let entries = try? fm.contentsOfDirectory(atPath: versionsDir) {
                let candidates = entries.compactMap { entry -> (String, Date)? in
                    let candidate = "\(versionsDir)/\(entry)/antigravity"
                    guard fm.isExecutableFile(atPath: candidate),
                          let attrs = try? fm.attributesOfItem(atPath: candidate),
                          let modDate = attrs[.modificationDate] as? Date else { return nil }
                    return (candidate, modDate)
                }.sorted { $0.1 > $1.1 }

                if let newest = candidates.first {
                    return newest.0
                }
            }
        }

        return nil
    }

    // MARK: - Command Execution

    private func executeUsageCommand(executable: String) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = ["usage", "--json"]

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: ProviderError.executionFailed("Failed to run antigravity usage: \(error.localizedDescription)"))
                    return
                }

                let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()

                guard process.terminationStatus == 0 else {
                    let errMsg = String(data: stderrData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let outMsg = String(data: stdoutData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let detail = (errMsg?.isEmpty == false ? errMsg : outMsg) ?? "exit code \(process.terminationStatus)"
                    continuation.resume(throwing: ProviderError.executionFailed("antigravity usage failed: \(detail)"))
                    return
                }

                continuation.resume(returning: stdoutData)
            }
        }
    }

    // MARK: - Parsing

    static func parseUsageJSON(_ data: Data, providerId: String) throws -> UsageSnapshot {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ProviderError.parseFailed("Invalid JSON from antigravity usage")
        }

        if let status = root["status"] as? String, status.uppercased() != "SUCCESS" {
            let responseMsg = (root["response"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw ProviderError.executionFailed(responseMsg?.isEmpty == false ? responseMsg! : "Usage command status: \(status)")
        }

        guard let command = root["command"] as? [String: Any],
              let cmdData = command["data"] as? [String: Any],
              let groups = cmdData["groups"] as? [[String: Any]] else {
            throw ProviderError.parseFailed("Missing command.data.groups in usage output")
        }

        let isoFormatter = ISO8601DateFormatter()
        let isoFractionalFormatter = ISO8601DateFormatter()
        isoFractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        var quotas: [UsageQuota] = []
        let multiGroup = groups.count > 1

        for group in groups {
            let groupName = group["name"] as? String ?? "Gemini"
            let buckets = group["buckets"] as? [[String: Any]] ?? []

            for bucket in buckets {
                guard let remainingFraction = parseDouble(bucket["remaining_fraction"]) else { continue }
                let clampedRemaining = max(0, min(1, remainingFraction))
                let usedPercent = max(0, min(100, (1.0 - clampedRemaining) * 100.0))

                let windowRaw = bucket["window"] as? String
                let bucketName = bucket["name"] as? String
                let windowLabel = labelForWindow(windowRaw, fallback: bucketName)
                let label = multiGroup ? "\(shortGroupName(groupName)) \(windowLabel)" : windowLabel

                let resetsAt: Date? = {
                    guard let resetStr = bucket["reset_time"] as? String else { return nil }
                    return isoFormatter.date(from: resetStr) ?? isoFractionalFormatter.date(from: resetStr)
                }()

                quotas.append(UsageQuota(
                    percentUsed: usedPercent,
                    label: label,
                    detailText: "\(Int(usedPercent.rounded()))% used",
                    resetsAt: resetsAt
                ))
            }
        }

        guard !quotas.isEmpty else {
            throw ProviderError.parseFailed("No quota buckets found in antigravity usage")
        }

        return UsageSnapshot(
            providerId: providerId,
            quotas: quotas,
            capturedAt: Date(),
            accountTier: nil
        )
    }

    private static func parseDouble(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber { return n.doubleValue }
        return nil
    }

    private static func labelForWindow(_ window: String?, fallback: String?) -> String {
        switch window?.lowercased() {
        case "weekly": return "Weekly"
        case "daily": return "Daily"
        case "5h", "five_hour", "fivehour": return "5h Window"
        case let w? where !w.isEmpty: return w.capitalized
        default: return fallback ?? "Quota"
        }
    }

    private static func shortGroupName(_ name: String) -> String {
        name.replacingOccurrences(of: " Models", with: "")
    }
}

// MARK: - RegisteredProvider Conformance

enum GeminiProviderDef: RegisteredProvider {
    static let typeId = "gemini"
    static let defaultName = "Gemini"
    static let iconSymbol = "diamond"
    static let dashboardURL: URL? = URL(string: "https://antigravity.google/docs/plans")
    static let category: ProviderCategory = .trackable
    static let supportsMultipleInstances: Bool = false
    static let dataSourceDescription: String? = "Antigravity CLI (usage --json)"

    static let detection = DetectionSpec(
        paths: [
            "/Applications/Gemini.app",
            "/Applications/Antigravity.app",
            "~/.t3/tools/antigravity-acp"
        ],
        commands: ["agy", "gemini"]
    )

    static let iconSpec = IconSpec(
        appBundlePaths: ["/Applications/Gemini.app", "/Applications/Antigravity.app"],
        faviconDomain: "gemini.google.com"
    )

    static let configFields: [ConfigFieldDescriptor] = [
        ConfigFieldDescriptor(
            id: "antigravityPath",
            label: "CLI Path (optional)",
            fieldType: .text,
            placeholder: "Auto-detected (agy / T3 Antigravity)",
            helpText: "Optional override path to agy or antigravity CLI binary"
        )
    ]

    static func create(instanceId: String, label: String, config: ProviderConfig) -> any UsageProvider {
        GeminiProvider(
            instanceId: instanceId,
            label: label,
            executablePath: config.string("antigravityPath")
        )
    }
}
