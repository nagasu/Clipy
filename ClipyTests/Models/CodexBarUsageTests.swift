//
//  CodexBarUsageTests.swift
//  Clipy
//
//  Copyright © 2015-2026 Clipy Project.
//

import Foundation
import Testing
@testable import Clipy

@Suite
struct CodexBarUsageTests {
    @Test
    func parseWidgetSnapshotExtractsThreeProvidersInOrder() throws {
        let json = """
        {
          "usageBarsShowUsed": false,
          "generatedAt": "2026-12-08T13:34:50Z",
          "entries": [
            {
              "provider": "codex",
              "updatedAt": "2026-12-08T13:34:11Z",
              "primary": { "usedPercent": 0, "windowMinutes": 300, "resetsAt": "2026-12-08T18:34:11Z" },
              "secondary": { "usedPercent": 24, "windowMinutes": 10080, "resetsAt": "2026-12-10T08:42:00Z" },
              "usageRows": [
                {
                  "id": "session",
                  "title": "セッション",
                  "percentLeft": 100,
                  "window": { "usedPercent": 0, "windowMinutes": 300, "resetsAt": "2026-12-08T18:34:11Z" }
                },
                {
                  "id": "weekly",
                  "title": "週間",
                  "percentLeft": 76,
                  "window": { "usedPercent": 24, "windowMinutes": 10080, "resetsAt": "2026-12-10T08:42:00Z" }
                }
              ],
              "tokenUsage": { "sessionTokens": 0 }
            },
            {
              "provider": "claude",
              "updatedAt": "2026-12-08T13:34:13Z",
              "primary": { "usedPercent": 18, "windowMinutes": 300, "resetsAt": "2026-12-08T14:00:00Z" },
              "secondary": { "usedPercent": 22, "windowMinutes": 10080, "resetsAt": "2026-12-12T04:00:00Z" },
              "usageRows": [
                { "id": "primary", "title": "Session", "percentLeft": 82 },
                { "id": "secondary", "title": "Weekly", "percentLeft": 78 }
              ],
              "tokenUsage": { "sessionTokens": 76102307 }
            },
            {
              "provider": "cursor",
              "usageRows": [{ "id": "primary", "title": "Total", "percentLeft": 96 }]
            },
            {
              "provider": "antigravity",
              "updatedAt": "2026-12-08T13:34:16Z",
              "primary": { "usedPercent": 15.5, "windowMinutes": 10080, "resetsAt": "2026-12-13T05:26:56Z" },
              "secondary": { "usedPercent": 0, "windowMinutes": 300, "resetsAt": "1970-01-01T00:00:00Z" },
              "usageRows": [
                { "id": "antigravity-quota-summary-gemini-5h", "title": "Gemini 5-hour", "percentLeft": 96.2 },
                { "id": "antigravity-quota-summary-gemini-weekly", "title": "Gemini weekly", "percentLeft": 84.5 }
              ],
              "tokenUsage": { "sessionTokens": 4479839 }
            }
          ]
        }
        """

        let snapshot = try CodexBarParser.parseWidgetSnapshot(Data(json.utf8))

        #expect(snapshot.showsUsedPercent == false)
        #expect(snapshot.providers.map(\.provider) == [.claude, .codex, .antigravity])

        let claude = snapshot.providers[0]
        #expect(claude.todayTokens == 76_102_307)
        #expect(claude.formattedTodayTokens == "76.1M")
        #expect(claude.windows.map(\.label) == ["5h", "Weekly"])
        #expect(Int(claude.windows[0].percentLeft.rounded()) == 82)
        #expect(claude.windows[0].resetsAt != nil)
        #expect(claude.windows[1].resetsAt != nil)

        let codex = snapshot.providers[1]
        #expect(codex.todayTokens == 0)
        #expect(codex.formattedTodayTokens == "0")
        #expect(codex.windows.map(\.label) == ["5h", "Weekly"])
        #expect(Int(codex.windows[0].percentLeft.rounded()) == 100)
        #expect(Int(codex.windows[1].percentLeft.rounded()) == 76)

        let antigravity = snapshot.providers[2]
        #expect(antigravity.todayTokens == 4_479_839)
        #expect(antigravity.formattedTodayTokens == "4.5M")
        #expect(antigravity.windows.map(\.label) == ["5h", "Weekly"])
        // Keeps row percentLeft instead of overwriting with secondary.usedPercent (0).
        #expect(Int(antigravity.windows[0].percentLeft.rounded()) == 96)
        // Filters out epoch-0 placeholder reset timestamp.
        #expect(antigravity.windows[0].resetsAt == nil)
        #expect(Int(antigravity.windows[1].percentLeft.rounded()) == 85)
        #expect(antigravity.windows[1].resetsAt != nil)
    }

    @Test
    func parseUsageCLIPrefersAntigravityExtraRateWindows() throws {
        let json = """
        [
          {
            "provider": "antigravity",
            "usage": {
              "primary": { "usedPercent": 15.6, "windowMinutes": 10080, "resetsAt": "2026-12-13T05:26:56Z" },
              "secondary": { "usedPercent": 0, "windowMinutes": 300 },
              "extraRateWindows": [
                {
                  "id": "antigravity-quota-summary-gemini-5h",
                  "title": "Gemini 5-hour",
                  "window": { "usedPercent": 4.1, "windowMinutes": 300, "resetsAt": "2026-12-08T14:20:46Z" }
                },
                {
                  "id": "antigravity-quota-summary-gemini-weekly",
                  "title": "Gemini weekly",
                  "window": { "usedPercent": 15.6, "windowMinutes": 10080, "resetsAt": "2026-12-13T05:26:56Z" }
                }
              ],
              "updatedAt": "2026-12-08T13:38:39Z"
            }
          }
        ]
        """

        let parsed = try CodexBarParser.parseUsageCLI(Data(json.utf8), provider: .antigravity)

        #expect(parsed.windows.map(\.label) == ["5h", "Weekly"])
        #expect(Int(parsed.windows[0].percentLeft.rounded()) == 96)
        #expect(parsed.windows[0].resetsAt != nil)
        #expect(Int(parsed.windows[1].percentLeft.rounded()) == 84)
        #expect(parsed.windows[1].resetsAt != nil)
    }

    @Test
    func parseUsageCLIInfers5hLabelFromShortResetWhenWindowMinutesMissing() throws {
        let json = """
        [
          {
            "provider": "antigravity",
            "usage": {
              "primary": null,
              "secondary": { "usedPercent": 0, "resetsAt": "2026-12-08T19:34:12Z" },
              "updatedAt": "2026-12-08T14:39:03Z"
            }
          }
        ]
        """

        let parsed = try CodexBarParser.parseUsageCLI(Data(json.utf8), provider: .antigravity)

        #expect(parsed.windows.map(\.label) == ["5h"])
        #expect(Int(parsed.windows[0].percentLeft.rounded()) == 100)
    }

    @Test
    func parseCostCLIExtractsSessionTokens() throws {
        let json = """
        [
          {
            "provider": "claude",
            "sessionTokens": 76663156
          }
        ]
        """

        let tokens = try CodexBarParser.parseCostCLI(Data(json.utf8), provider: .claude)

        #expect(tokens == 76_663_156)
    }

    @Test
    func formatsTokenCountsAndResetCountdowns() {
        #expect(CodexBarParser.formatTokenCount(0) == "0")
        #expect(CodexBarParser.formatTokenCount(850) == "850")
        #expect(CodexBarParser.formatTokenCount(12_400) == "12.4K")
        #expect(CodexBarParser.formatTokenCount(4_479_839) == "4.5M")
        #expect(CodexBarParser.formatTokenCount(76_102_307) == "76.1M")
        #expect(CodexBarParser.formatTokenCount(2_321_985_815) == "2.3B")

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(CodexBarParser.formatResetCountdown(until: now.addingTimeInterval(30), now: now) == "<1m")
        #expect(CodexBarParser.formatResetCountdown(until: now.addingTimeInterval(42 * 60), now: now) == "42m")
        #expect(CodexBarParser.formatResetCountdown(until: now.addingTimeInterval((3 * 60 + 15) * 60), now: now) == "3h 15m")
        #expect(CodexBarParser.formatResetCountdown(until: now.addingTimeInterval((24 + 19) * 3600), now: now) == "1d 19h")
        #expect(CodexBarParser.formatResetCountdown(until: now.addingTimeInterval(-60), now: now) == nil)
        #expect(CodexBarParser.formatResetCountdown(until: Date(timeIntervalSince1970: 0), now: now) == nil)
    }

    @Test
    @MainActor
    func storeLoadsCacheRefreshesViaCLIAndDoesNotRevertToStaleCache() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let snapshotURL = tempDir.appendingPathComponent("widget-snapshot.json")
        let cachedJSON = """
        {
          "usageBarsShowUsed": false,
          "generatedAt": "2026-12-08T13:00:00Z",
          "entries": [
            {
              "provider": "claude",
              "primary": { "usedPercent": 10, "windowMinutes": 300, "resetsAt": "2026-12-08T15:00:00Z" },
              "tokenUsage": { "sessionTokens": 1000 }
            }
          ]
        }
        """
        try Data(cachedJSON.utf8).write(to: snapshotURL)

        let localCacheURL = tempDir.appendingPathComponent("local-cache.json")
        let refreshDate = ISO8601DateFormatter().date(from: "2026-12-08T13:10:00Z") ?? Date()
        let store = CodexBarUsageStore(
            snapshotURL: snapshotURL,
            localCacheURL: localCacheURL,
            cliRunner: { arguments in
                if arguments.first == "usage", arguments.contains("claude") {
                    return Data("""
                    [{"provider":"claude","usage":{"primary":{"usedPercent":25,"windowMinutes":300,"resetsAt":"2026-12-08T15:00:00Z"},"updatedAt":"2026-12-08T13:10:00Z"}}]
                    """.utf8)
                }
                if arguments.first == "cost", arguments.contains("claude") {
                    return Data("""
                    [{"provider":"claude","sessionTokens":5000}]
                    """.utf8)
                }
                throw CodexBarUsageError.nonZeroExit(1, "unavailable")
            },
            now: { refreshDate }
        )

        store.loadCachedSnapshot()
        #expect(store.snapshot.providers[0].todayTokens == 1000)
        #expect(Int(store.snapshot.providers[0].windows[0].percentLeft.rounded()) == 90)

        await store.refreshFromCLI()
        #expect(store.isRefreshing == false)
        #expect(store.snapshot.providers[0].todayTokens == 5000)
        #expect(Int(store.snapshot.providers[0].windows[0].percentLeft.rounded()) == 75)
        #expect(store.lastError == nil)

        // Older cache file must not overwrite the fresher CLI refresh result.
        store.loadCachedSnapshot()
        #expect(store.snapshot.providers[0].todayTokens == 5000)
        #expect(Int(store.snapshot.providers[0].windows[0].percentLeft.rounded()) == 75)

        // A new store without access to the shared snapshot restores from the local cache.
        let missingSnapshotURL = tempDir.appendingPathComponent("missing-snapshot.json")
        let restoredStore = CodexBarUsageStore(
            snapshotURL: missingSnapshotURL,
            localCacheURL: localCacheURL,
            cliRunner: { _ in throw CodexBarUsageError.cliNotFound },
            now: { refreshDate }
        )
        #expect(restoredStore.loadCachedSnapshot() == false)
        #expect(restoredStore.snapshot.providers[0].todayTokens == 5000)
        #expect(Int(restoredStore.snapshot.providers[0].windows[0].percentLeft.rounded()) == 75)
    }
}
