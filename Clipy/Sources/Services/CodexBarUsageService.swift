//
//  CodexBarUsageService.swift
//  Clipy
//
//  Copyright © 2015-2026 Clipy Project.
//

import Foundation
import Observation

enum CodexBarUsageError: LocalizedError, Sendable {
    case cliNotFound
    case nonZeroExit(Int32, String)
    case timedOut

    var errorDescription: String? {
        switch self {
        case .cliNotFound:
            return "codexbar CLI not found"
        case let .nonZeroExit(status, stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "codexbar exited with status \(status)" : trimmed
        case .timedOut:
            return "codexbar timed out"
        }
    }
}

@MainActor
@Observable
final class CodexBarUsageStore {
    typealias CLIRunner = @Sendable (_ arguments: [String]) async throws -> Data

    nonisolated static let defaultSnapshotURL: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Group Containers/Y5PE65HELJ.com.steipete.codexbar/widget-snapshot.json")

    nonisolated static let defaultLocalCacheURL: URL = {
        let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "com.clipy-app.Clipy"
        return cachesDir
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("codexbar-usage-cache.json")
    }()

    nonisolated static let defaultCLIPaths: [String] = [
        "/opt/homebrew/bin/codexbar",
        "/usr/local/bin/codexbar",
        "/Applications/CodexBar.app/Contents/Helpers/CodexBarCLI"
    ]

    nonisolated private static let fallbackRefreshInterval: TimeInterval = 300

    private(set) var snapshot: AIUsageSnapshot = .empty()
    private(set) var isRefreshing = false
    private(set) var lastError: String?

    private let snapshotURL: URL
    private let localCacheURL: URL?
    private let cliRunner: CLIRunner
    private let now: @Sendable () -> Date

    init(
        snapshotURL: URL = CodexBarUsageStore.defaultSnapshotURL,
        localCacheURL: URL? = CodexBarUsageStore.defaultLocalCacheURL,
        cliRunner: @escaping CLIRunner = CodexBarCLIRunner.defaultRunner,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.snapshotURL = snapshotURL
        self.localCacheURL = localCacheURL
        self.cliRunner = cliRunner
        self.now = now
    }

    @discardableResult
    func loadCachedSnapshot() -> Bool {
        if let data = try? Data(contentsOf: snapshotURL),
           let cached = try? CodexBarParser.parseWidgetSnapshot(data) {
            applyIfNewer(cached)
            return true
        }
        if let localCacheURL,
           let data = try? Data(contentsOf: localCacheURL),
           let cached = try? makeLocalCacheDecoder().decode(AIUsageSnapshot.self, from: data) {
            applyIfNewer(cached)
        }
        return false
    }

    /// Loads cached data immediately and falls back to the CLI when the shared CodexBar snapshot is unreadable.
    func refreshIfNeeded(staleAfter: TimeInterval = CodexBarUsageStore.fallbackRefreshInterval) {
        let loadedSharedSnapshot = loadCachedSnapshot()
        guard !loadedSharedSnapshot else { return }
        let isStale: Bool
        if let updatedAt = snapshot.updatedAt {
            isStale = now().timeIntervalSince(updatedAt) >= staleAfter
        } else {
            isStale = true
        }
        guard !snapshot.hasAnyData || isStale else { return }
        Task {
            await refreshFromCLI()
        }
    }

    func refreshFromCLI() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        lastError = nil
        defer { isRefreshing = false }

        loadCachedSnapshot()

        let runner = cliRunner
        let results = await withTaskGroup(
            of: (AIUsageProvider, CodexBarCLIProviderUpdate).self,
            returning: [AIUsageProvider: CodexBarCLIProviderUpdate].self
        ) { group in
            for provider in AIUsageProvider.allCases {
                group.addTask {
                    let update = await Self.fetchProvider(provider, using: runner)
                    return (provider, update)
                }
            }
            var collected: [AIUsageProvider: CodexBarCLIProviderUpdate] = [:]
            for await (provider, update) in group {
                collected[provider] = update
            }
            return collected
        }

        let currentDate = now()
        snapshot = snapshot.merging(cliResults: results, now: currentDate)

        let succeeded = results.values.contains { $0.windows != nil || $0.todayTokens != nil }
        if succeeded {
            saveLocalCache(snapshot)
        } else {
            lastError = results.values.compactMap(\.errorMessage).first ?? "Failed to refresh usage"
        }
    }

    private func applyIfNewer(_ cached: AIUsageSnapshot) {
        if let currentUpdatedAt = snapshot.updatedAt,
           let cachedUpdatedAt = cached.updatedAt,
           cachedUpdatedAt < currentUpdatedAt {
            return
        }
        snapshot = cached
        lastError = nil
    }

    private func saveLocalCache(_ snapshot: AIUsageSnapshot) {
        guard let localCacheURL else { return }
        do {
            let directory = localCacheURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try makeLocalCacheEncoder().encode(snapshot)
            try data.write(to: localCacheURL, options: .atomic)
        } catch {
            return
        }
    }

    private func makeLocalCacheEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private func makeLocalCacheDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private nonisolated static func fetchProvider(
        _ provider: AIUsageProvider,
        using runner: @escaping CLIRunner
    ) async -> CodexBarCLIProviderUpdate {
        async let usageResult: Result<(windows: [AIUsageWindow], updatedAt: Date?), Error> = {
            await Self.fetchUsage(for: provider, using: runner)
        }()

        async let costResult: Result<Int?, Error> = {
            do {
                let data = try await runner(["cost", "--provider", provider.rawValue, "--format", "json"])
                let tokens = try CodexBarParser.parseCostCLI(data, provider: provider)
                return .success(tokens)
            } catch {
                return .failure(error)
            }
        }()

        let usage = await usageResult
        let cost = await costResult

        var windows: [AIUsageWindow]?
        var updatedAt: Date?
        var errorMessage: String?

        switch usage {
        case .success(let parsed):
            windows = parsed.windows.isEmpty ? nil : parsed.windows
            updatedAt = parsed.updatedAt
        case .failure(let error):
            errorMessage = error.localizedDescription
        }

        let todayTokens: Int?
        switch cost {
        case .success(let tokens):
            todayTokens = tokens
        case .failure(let error):
            todayTokens = nil
            if errorMessage == nil {
                errorMessage = error.localizedDescription
            }
        }

        return CodexBarCLIProviderUpdate(
            windows: windows,
            todayTokens: todayTokens,
            updatedAt: updatedAt,
            errorMessage: errorMessage
        )
    }

    private nonisolated static func fetchUsage(
        for provider: AIUsageProvider,
        using runner: @escaping CLIRunner
    ) async -> Result<(windows: [AIUsageWindow], updatedAt: Date?), Error> {
        // Antigravity's auto source may hit a local IDE language server that omits the 5h/Weekly summary;
        // prefer the CLI source so both Gemini 5h and Weekly windows are returned consistently.
        if provider == .antigravity {
            var cliPartial: (windows: [AIUsageWindow], updatedAt: Date?)?
            do {
                let cliData = try await runner(["usage", "--provider", provider.rawValue, "--source", "cli", "--format", "json"])
                let cliParsed = try CodexBarParser.parseUsageCLI(cliData, provider: provider)
                if cliParsed.windows.count >= 2 {
                    return .success(cliParsed)
                }
                if !cliParsed.windows.isEmpty {
                    cliPartial = cliParsed
                }
            } catch {
                // Fall back to auto source below.
            }
            do {
                let data = try await runner(["usage", "--provider", provider.rawValue, "--format", "json"])
                let parsed = try CodexBarParser.parseUsageCLI(data, provider: provider)
                if parsed.windows.count >= (cliPartial?.windows.count ?? 0) {
                    return .success(parsed)
                }
                if let cliPartial {
                    return .success(cliPartial)
                }
                return .success(parsed)
            } catch {
                if let cliPartial {
                    return .success(cliPartial)
                }
                return .failure(error)
            }
        }
        do {
            let data = try await runner(["usage", "--provider", provider.rawValue, "--format", "json"])
            let parsed = try CodexBarParser.parseUsageCLI(data, provider: provider)
            return .success(parsed)
        } catch {
            return .failure(error)
        }
    }
}

enum CodexBarCLIRunner {
    private static let defaultTimeoutSeconds: TimeInterval = 15

    static let defaultRunner: CodexBarUsageStore.CLIRunner = { arguments in
        try await run(arguments: arguments, candidatePaths: CodexBarUsageStore.defaultCLIPaths, timeout: defaultTimeoutSeconds)
    }

    static func resolveExecutableURL(candidatePaths: [String] = CodexBarUsageStore.defaultCLIPaths) -> URL? {
        for path in candidatePaths where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    static func run(
        arguments: [String],
        candidatePaths: [String] = CodexBarUsageStore.defaultCLIPaths,
        timeout: TimeInterval = defaultTimeoutSeconds
    ) async throws -> Data {
        guard let executableURL = resolveExecutableURL(candidatePaths: candidatePaths) else {
            throw CodexBarUsageError.cliNotFound
        }
        return try await runProcess(executableURL: executableURL, arguments: arguments, timeout: timeout)
    }

    private static func runProcess(
        executableURL: URL,
        arguments: [String],
        timeout: TimeInterval
    ) async throws -> Data {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments

        var environment = ProcessInfo.processInfo.environment
        let localBin = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path
        let extraPaths = "\(localBin):/opt/homebrew/bin:/usr/local/bin"
        if let existingPath = environment["PATH"], !existingPath.isEmpty {
            environment["PATH"] = "\(extraPaths):\(existingPath)"
        } else {
            environment["PATH"] = "\(extraPaths):/usr/bin:/bin"
        }
        process.environment = environment

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let state = ProcessCompletionState()
                let stdoutBox = DataBox()
                let stderrBox = DataBox()
                let readGroup = DispatchGroup()

                let finish: @Sendable (Result<Data, Error>) -> Void = { result in
                    guard state.tryComplete() else { return }
                    continuation.resume(with: result)
                }

                let timeoutWorkItem = DispatchWorkItem {
                    guard !state.isCompleted else { return }
                    if process.isRunning {
                        process.terminate()
                    }
                    finish(.failure(CodexBarUsageError.timedOut))
                }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: timeoutWorkItem)

                // Enter before starting the process so terminationHandler never observes an empty group.
                readGroup.enter()
                readGroup.enter()

                process.terminationHandler = { terminated in
                    readGroup.notify(queue: .global(qos: .userInitiated)) {
                        timeoutWorkItem.cancel()
                        if terminated.terminationStatus == 0 {
                            finish(.success(stdoutBox.value))
                        } else {
                            let message = String(data: stderrBox.value, encoding: .utf8) ?? ""
                            finish(.failure(CodexBarUsageError.nonZeroExit(terminated.terminationStatus, message)))
                        }
                    }
                }

                do {
                    try process.run()
                } catch {
                    timeoutWorkItem.cancel()
                    readGroup.leave()
                    readGroup.leave()
                    finish(.failure(error))
                    return
                }

                // Drain both pipes concurrently so large outputs cannot deadlock the child process.
                DispatchQueue.global(qos: .userInitiated).async {
                    stdoutBox.value = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    readGroup.leave()
                }
                DispatchQueue.global(qos: .userInitiated).async {
                    stderrBox.value = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    readGroup.leave()
                }
            }
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }
    }
}

private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()

    var value: Data {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            storage = newValue
            lock.unlock()
        }
    }
}

private final class ProcessCompletionState: @unchecked Sendable {
    private let lock = NSLock()
    private var completed = false

    var isCompleted: Bool {
        lock.lock()
        defer { lock.unlock() }
        return completed
    }

    func tryComplete() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !completed else { return false }
        completed = true
        return true
    }
}
