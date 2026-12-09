//
//  CodexBarUsage.swift
//  Clipy
//
//  Copyright © 2015-2026 Clipy Project.
//

import Foundation

enum AIUsageProvider: String, CaseIterable, Identifiable, Sendable, Equatable, Codable {
    case claude
    case codex
    case antigravity

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude:
            return "Claude"
        case .codex:
            return "Codex"
        case .antigravity:
            return "Antigravity"
        }
    }
}

struct AIUsageWindow: Identifiable, Equatable, Sendable, Codable {
    let id: String
    let label: String
    let usedPercent: Double
    let resetsAt: Date?

    var percentLeft: Double {
        Self.clampPercent(100 - usedPercent)
    }

    init(id: String, label: String, usedPercent: Double, resetsAt: Date?) {
        self.id = id
        self.label = label
        self.usedPercent = Self.clampPercent(usedPercent)
        self.resetsAt = resetsAt
    }

    func displayedPercent(showsUsed: Bool) -> Double {
        showsUsed ? usedPercent : percentLeft
    }

    func resetCountdownText(now: Date = Date()) -> String? {
        guard let resetsAt else { return nil }
        return CodexBarParser.formatResetCountdown(until: resetsAt, now: now)
    }

    private static func clampPercent(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 100)
    }
}

struct AIProviderUsage: Identifiable, Equatable, Sendable, Codable {
    let provider: AIUsageProvider
    let windows: [AIUsageWindow]
    let todayTokens: Int?
    let updatedAt: Date?
    let errorMessage: String?

    var id: AIUsageProvider { provider }

    var hasData: Bool {
        !windows.isEmpty || todayTokens != nil
    }

    var formattedTodayTokens: String? {
        todayTokens.map(CodexBarParser.formatTokenCount)
    }

    static func empty(provider: AIUsageProvider, errorMessage: String? = nil) -> AIProviderUsage {
        AIProviderUsage(
            provider: provider,
            windows: [],
            todayTokens: nil,
            updatedAt: nil,
            errorMessage: errorMessage
        )
    }
}

struct AIUsageSnapshot: Equatable, Sendable, Codable {
    let providers: [AIProviderUsage]
    let showsUsedPercent: Bool
    let updatedAt: Date?

    var hasAnyData: Bool {
        providers.contains { $0.hasData }
    }

    static func empty(showsUsedPercent: Bool = false) -> AIUsageSnapshot {
        AIUsageSnapshot(
            providers: AIUsageProvider.allCases.map { AIProviderUsage.empty(provider: $0) },
            showsUsedPercent: showsUsedPercent,
            updatedAt: nil
        )
    }

    func merging(
        cliResults: [AIUsageProvider: CodexBarCLIProviderUpdate],
        now: Date = Date()
    ) -> AIUsageSnapshot {
        let existingByProvider = Dictionary(uniqueKeysWithValues: providers.map { ($0.provider, $0) })
        let merged = AIUsageProvider.allCases.map { provider -> AIProviderUsage in
            let existing = existingByProvider[provider] ?? AIProviderUsage.empty(provider: provider)
            guard let update = cliResults[provider] else { return existing }
            let windows = update.windows ?? existing.windows
            let todayTokens = update.todayTokens ?? existing.todayTokens
            let updatedAt = update.updatedAt ?? (update.windows != nil || update.todayTokens != nil ? now : existing.updatedAt)
            let errorMessage = (update.windows == nil && update.todayTokens == nil) ? update.errorMessage : nil
            return AIProviderUsage(
                provider: provider,
                windows: windows,
                todayTokens: todayTokens,
                updatedAt: updatedAt,
                errorMessage: errorMessage
            )
        }
        let hasAnySuccess = cliResults.values.contains { $0.windows != nil || $0.todayTokens != nil }
        return AIUsageSnapshot(
            providers: merged,
            showsUsedPercent: showsUsedPercent,
            updatedAt: hasAnySuccess ? now : updatedAt
        )
    }
}

struct CodexBarCLIProviderUpdate: Equatable, Sendable {
    let windows: [AIUsageWindow]?
    let todayTokens: Int?
    let updatedAt: Date?
    let errorMessage: String?
}

enum CodexBarParser {
    private static let minimumValidResetTimestamp: TimeInterval = 86_400

    static func parseWidgetSnapshot(_ data: Data) throws -> AIUsageSnapshot {
        let decoded = try makeDecoder().decode(WidgetSnapshotPayload.self, from: data)
        let entriesByProvider = Dictionary(
            decoded.entries.compactMap { entry -> (AIUsageProvider, WidgetEntryPayload)? in
                guard let provider = AIUsageProvider(rawValue: entry.provider.lowercased()) else { return nil }
                return (provider, entry)
            },
            uniquingKeysWith: { first, _ in first }
        )
        let providers = AIUsageProvider.allCases.map { provider -> AIProviderUsage in
            guard let entry = entriesByProvider[provider] else {
                return AIProviderUsage.empty(provider: provider)
            }
            return makeProviderUsage(provider: provider, from: entry)
        }
        return AIUsageSnapshot(
            providers: providers,
            showsUsedPercent: decoded.usageBarsShowUsed ?? false,
            updatedAt: decoded.generatedAt ?? providers.compactMap(\.updatedAt).max()
        )
    }

    static func parseUsageCLI(
        _ data: Data,
        provider: AIUsageProvider
    ) throws -> (windows: [AIUsageWindow], updatedAt: Date?) {
        let entries = try makeDecoder().decode([CLIUsageEntryPayload].self, from: data)
        guard let entry = entries.first(where: { $0.provider.lowercased() == provider.rawValue }) ?? entries.first,
              let usage = entry.usage else {
            return ([], nil)
        }
        let windows = makeWindows(from: usage, provider: provider)
        return (windows, usage.updatedAt)
    }

    static func parseCostCLI(_ data: Data, provider: AIUsageProvider) throws -> Int? {
        let entries = try makeDecoder().decode([CLICostEntryPayload].self, from: data)
        let entry = entries.first { $0.provider?.lowercased() == provider.rawValue } ?? entries.first
        return entry?.sessionTokens
    }

    static func formatTokenCount(_ count: Int) -> String {
        let absCount = abs(Double(count))
        let sign = count < 0 ? "-" : ""
        switch absCount {
        case 1_000_000_000...:
            return "\(sign)\(formatScaled(absCount / 1_000_000_000))B"
        case 1_000_000...:
            return "\(sign)\(formatScaled(absCount / 1_000_000))M"
        case 1_000...:
            return "\(sign)\(formatScaled(absCount / 1_000))K"
        default:
            return "\(count)"
        }
    }

    static func formatResetCountdown(until date: Date, now: Date = Date()) -> String? {
        guard date.timeIntervalSince1970 > minimumValidResetTimestamp else { return nil }
        let remaining = date.timeIntervalSince(now)
        guard remaining > 0 else { return nil }
        let totalMinutes = Int(remaining / 60)
        if totalMinutes < 1 {
            return "<1m"
        }
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60
        if days > 0 {
            return hours > 0 ? "\(days)d \(hours)h" : "\(days)d"
        }
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        return "\(minutes)m"
    }

    private static func formatScaled(_ value: Double) -> String {
        if value >= 100 {
            return String(format: "%.0f", value)
        }
        let rounded = (value * 10).rounded() / 10
        if rounded.truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.0f", rounded)
        }
        return String(format: "%.1f", rounded)
    }

    private static func makeProviderUsage(
        provider: AIUsageProvider,
        from entry: WidgetEntryPayload
    ) -> AIProviderUsage {
        let windows = makeWindows(from: entry)
        return AIProviderUsage(
            provider: provider,
            windows: windows,
            todayTokens: entry.tokenUsage?.sessionTokens,
            updatedAt: entry.updatedAt ?? entry.tokenUsage?.updatedAt,
            errorMessage: nil
        )
    }

    private static func makeWindows(from entry: WidgetEntryPayload) -> [AIUsageWindow] {
        var candidates: [(sortOrder: Int, window: AIUsageWindow)] = []
        if let rows = entry.usageRows, !rows.isEmpty {
            for (index, row) in rows.prefix(2).enumerated() {
                let matchedWindow = row.window ?? fallbackWindow(for: row, entry: entry)
                let usedPercent = row.window?.usedPercent
                    ?? row.percentLeft.map { 100 - $0 }
                    ?? matchedWindow?.usedPercent
                    ?? 0
                let resetsAt = sanitizeResetDate(matchedWindow?.resetsAt)
                let normalized = normalizeWindowLabel(
                    id: row.id,
                    title: row.title,
                    windowMinutes: matchedWindow?.windowMinutes,
                    resetsAt: resetsAt,
                    referenceDate: entry.updatedAt
                )
                candidates.append((
                    normalized.sortOrder ?? index,
                    AIUsageWindow(id: row.id, label: normalized.label, usedPercent: usedPercent, resetsAt: resetsAt)
                ))
            }
        } else {
            appendRateWindows(
                primary: entry.primary,
                secondary: entry.secondary,
                referenceDate: entry.updatedAt,
                to: &candidates
            )
        }
        return candidates.sorted { $0.sortOrder < $1.sortOrder }.map(\.window)
    }

    private static func makeWindows(
        from usage: CLIUsagePayload,
        provider: AIUsageProvider
    ) -> [AIUsageWindow] {
        var candidates: [(sortOrder: Int, window: AIUsageWindow)] = []
        if provider == .antigravity, let extras = usage.extraRateWindows, !extras.isEmpty {
            let preferredIDs = [
                "antigravity-quota-summary-gemini-5h",
                "antigravity-quota-summary-gemini-weekly"
            ]
            let selected = preferredIDs.compactMap { targetID in extras.first { $0.id == targetID } }
            let sourceRows = selected.isEmpty ? Array(extras.prefix(2)) : selected
            for item in sourceRows {
                appendWindow(
                    id: item.id,
                    title: item.title,
                    payload: item.window,
                    referenceDate: usage.updatedAt,
                    to: &candidates
                )
            }
        }
        // Fill any missing primary/secondary windows (e.g. if Antigravity only exposed one extraRateWindow).
        if candidates.count < 2 {
            appendRateWindows(
                primary: usage.primary,
                secondary: usage.secondary,
                referenceDate: usage.updatedAt,
                to: &candidates
            )
        }
        return candidates.sorted { $0.sortOrder < $1.sortOrder }.map(\.window)
    }

    private static func appendRateWindows(
        primary: RateWindowPayload?,
        secondary: RateWindowPayload?,
        referenceDate: Date?,
        to candidates: inout [(sortOrder: Int, window: AIUsageWindow)]
    ) {
        if let primary {
            appendWindow(id: "primary", title: nil, payload: primary, referenceDate: referenceDate, to: &candidates)
        }
        if let secondary {
            appendWindow(id: "secondary", title: nil, payload: secondary, referenceDate: referenceDate, to: &candidates)
        }
    }

    private static func appendWindow(
        id: String,
        title: String?,
        payload: RateWindowPayload,
        referenceDate: Date?,
        to candidates: inout [(sortOrder: Int, window: AIUsageWindow)]
    ) {
        let resetsAt = sanitizeResetDate(payload.resetsAt)
        let normalized = normalizeWindowLabel(
            id: id,
            title: title,
            windowMinutes: payload.windowMinutes,
            resetsAt: resetsAt,
            referenceDate: referenceDate
        )
        guard !candidates.contains(where: { $0.window.label == normalized.label }) else { return }
        candidates.append((
            normalized.sortOrder ?? candidates.count,
            AIUsageWindow(id: id, label: normalized.label, usedPercent: payload.usedPercent, resetsAt: resetsAt)
        ))
    }

    private static func fallbackWindow(
        for row: WidgetUsageRowPayload,
        entry: WidgetEntryPayload
    ) -> RateWindowPayload? {
        let key = "\(row.id) \(row.title ?? "")".lowercased()
        if row.id == "primary" {
            return entry.primary
        }
        if row.id == "secondary" {
            return entry.secondary
        }
        if key.contains("weekly") || key.contains("week") || key.contains("週間") {
            return [entry.primary, entry.secondary].compactMap { $0 }.first { $0.windowMinutes == 10_080 } ?? entry.secondary
        }
        if key.contains("5h") || key.contains("5-hour") || key.contains("session") || key.contains("セッション") {
            return [entry.primary, entry.secondary].compactMap { $0 }.first { $0.windowMinutes == 300 } ?? entry.primary
        }
        return nil
    }

    private static func normalizeWindowLabel(
        id: String,
        title: String?,
        windowMinutes: Int?,
        resetsAt: Date? = nil,
        referenceDate: Date? = nil
    ) -> (label: String, sortOrder: Int?) {
        let lowered = "\(id) \(title ?? "")".lowercased()
        if windowMinutes == 300
            || lowered.contains("5-hour")
            || lowered.contains("5h")
            || lowered.contains("session")
            || lowered.contains("セッション") {
            return ("5h", 0)
        }
        if windowMinutes == 10_080
            || lowered.contains("weekly")
            || lowered.contains("week")
            || lowered.contains("週間") {
            return ("Weekly", 1)
        }
        if let title, !title.isEmpty {
            return (title, nil)
        }
        if let resetsAt {
            let base = referenceDate ?? Date()
            let remaining = resetsAt.timeIntervalSince(base)
            if remaining > 0 && remaining <= 6 * 3600 {
                return ("5h", 0)
            }
            if remaining > 6 * 3600 {
                return ("Weekly", 1)
            }
        }
        return (id == "secondary" ? "Weekly" : "5h", id == "secondary" ? 1 : 0)
    }

    private static func sanitizeResetDate(_ date: Date?) -> Date? {
        guard let date, date.timeIntervalSince1970 > minimumValidResetTimestamp else { return nil }
        return date
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = parseISO8601Date(string) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO8601 date: \(string)")
        }
        return decoder
    }

    private static func parseISO8601Date(_ string: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: string)
    }
}

// MARK: - Raw JSON Payloads

private struct WidgetSnapshotPayload: Decodable {
    let usageBarsShowUsed: Bool?
    let generatedAt: Date?
    let entries: [WidgetEntryPayload]
}

private struct WidgetEntryPayload: Decodable {
    let provider: String
    let updatedAt: Date?
    let primary: RateWindowPayload?
    let secondary: RateWindowPayload?
    let usageRows: [WidgetUsageRowPayload]?
    let tokenUsage: WidgetTokenUsagePayload?
}

private struct WidgetUsageRowPayload: Decodable {
    let id: String
    let title: String?
    let percentLeft: Double?
    let window: RateWindowPayload?
}

private struct WidgetTokenUsagePayload: Decodable {
    let sessionTokens: Int?
    let updatedAt: Date?
}

private struct RateWindowPayload: Decodable {
    let usedPercent: Double
    let windowMinutes: Int?
    let resetsAt: Date?
}

private struct CLIUsageEntryPayload: Decodable {
    let provider: String
    let usage: CLIUsagePayload?
}

private struct CLIUsagePayload: Decodable {
    let primary: RateWindowPayload?
    let secondary: RateWindowPayload?
    let extraRateWindows: [CLIExtraRateWindowPayload]?
    let updatedAt: Date?
}

private struct CLIExtraRateWindowPayload: Decodable {
    let id: String
    let title: String?
    let window: RateWindowPayload
}

private struct CLICostEntryPayload: Decodable {
    let provider: String?
    let sessionTokens: Int?
}
