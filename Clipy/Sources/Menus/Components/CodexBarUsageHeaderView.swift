//
//  CodexBarUsageHeaderView.swift
//  Clipy
//
//  Copyright © 2015-2026 Clipy Project.
//

import SwiftUI

struct CodexBarUsageHeaderView: View {
    let store: CodexBarUsageStore
    let referenceDate: Date

    @State private var isRefreshHovered = false

    init(store: CodexBarUsageStore, referenceDate: Date = Date()) {
        self.store = store
        self.referenceDate = referenceDate
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerBar
            HStack(alignment: .top, spacing: 8) {
                ForEach(store.snapshot.providers) { usage in
                    ProviderUsageCard(
                        usage: usage,
                        showsUsedPercent: store.snapshot.showsUsedPercent,
                        isRefreshing: store.isRefreshing,
                        referenceDate: referenceDate
                    )
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "chart.bar.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("Usage")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if let updatedAt = store.snapshot.updatedAt {
                Text(updatedAt, format: .dateTime.hour().minute())
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            if let error = store.lastError {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
            refreshButton
        }
    }

    private var refreshButton: some View {
        Button {
            Task {
                await store.refreshFromCLI()
            }
        } label: {
            HStack(spacing: 4) {
                if store.isRefreshing {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 12, height: 12)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                }
                Text(store.isRefreshing ? "Updating" : "Refresh")
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(isRefreshHovered ? .primary : .secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(isRefreshHovered ? 0.1 : 0.05), in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(store.isRefreshing)
        .onHover { isRefreshHovered = $0 }
        .help("Refresh usage via codexbar CLI")
        .accessibilityLabel("Refresh AI usage")
    }
}

private struct ProviderUsageCard: View {
    let usage: AIProviderUsage
    let showsUsedPercent: Bool
    let isRefreshing: Bool
    let referenceDate: Date

    private var tint: Color {
        switch usage.provider {
        case .claude:
            return Color(red: 0.85, green: 0.47, blue: 0.34)
        case .codex:
            return Color(red: 0.16, green: 0.65, blue: 0.48)
        case .antigravity:
            return Color(red: 0.26, green: 0.52, blue: 0.96)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            cardHeader
            if usage.windows.isEmpty {
                emptyState
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(usage.windows) { window in
                        UsageMeterRow(
                            window: window,
                            showsUsedPercent: showsUsedPercent,
                            tint: tint,
                            referenceDate: referenceDate
                        )
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tint.opacity(0.24)))
    }

    private var cardHeader: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 7, height: 7)
            Text(usage.provider.displayName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 4)
            if let tokens = usage.formattedTodayTokens {
                Text("Today \(tokens)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var emptyState: some View {
        Text(isRefreshing ? "Loading..." : (usage.errorMessage ?? "No data"))
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
    }
}

private struct UsageMeterRow: View {
    let window: AIUsageWindow
    let showsUsedPercent: Bool
    let tint: Color
    let referenceDate: Date

    private var displayedPercent: Double {
        window.displayedPercent(showsUsed: showsUsedPercent)
    }

    private var barColor: Color {
        if window.percentLeft <= 10 {
            return .red
        }
        if window.percentLeft <= 25 {
            return .orange
        }
        return tint
    }

    private var percentText: String {
        let rounded = Int(displayedPercent.rounded())
        return showsUsedPercent ? "\(rounded)% used" : "\(rounded)% left"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(window.label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                if let countdown = window.resetCountdownText(now: referenceDate) {
                    Text(countdown)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                Text(percentText)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(window.percentLeft <= 10 ? .red : .primary)
                    .lineLimit(1)
            }
            GeometryReader { geometry in
                let fraction = min(max(displayedPercent / 100, 0), 1)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.12))
                    Capsule()
                        .fill(barColor)
                        .frame(width: geometry.size.width * fraction)
                }
            }
            .frame(height: 5)
        }
    }
}
