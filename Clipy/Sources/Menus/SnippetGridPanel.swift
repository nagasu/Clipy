//
//  SnippetGridPanel.swift
//  Clipy
//
//  Copyright © 2015-2026 Clipy Project.
//

import AppKit
import SwiftUI
import Tagged

/// Shows snippets as a grid of buttons without activating Clipy, so the paste goes to the frontmost app.
@MainActor
final class SnippetGridPanel: NSPanel {
    /// Snippets in a folder with this title are listed first, without a folder heading.
    static let topLevelFolderTitle = "_"

    private static let panelWidth: CGFloat = 720
    private static let screenEdgeInset: CGFloat = 8

    private let onSelect: (Snippet.ID) -> Void
    private var outsideClickMonitor: Any?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(onSelect: @escaping (Snippet.ID) -> Void) {
        self.onSelect = onSelect
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        // Setting isFloatingPanel resets the level; keep the panel above other menus like AlternativeMenuPanel.
        level = .popUpMenu
        collectionBehavior = [.auxiliary, .stationary, .canJoinAllSpaces, .fullScreenAuxiliary]
        animationBehavior = .none
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovable = false
        isExcludedFromWindowsMenu = true
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = false
        // Card hover highlights need mouse-moved events while Clipy is inactive.
        acceptsMouseMovedEvents = true
    }

    func present(folders: [SnippetFolderDetail], at point: NSPoint = NSEvent.mouseLocation) {
        let sections = SnippetGridSection.make(from: folders, topLevelFolderTitle: Self.topLevelFolderTitle)
        guard !sections.isEmpty,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main else {
            NSSound.beep()
            return
        }
        let bounds = screen.visibleFrame.insetBy(dx: Self.screenEdgeInset, dy: Self.screenEdgeInset)
        let width = min(Self.panelWidth, bounds.width)
        let content = SnippetGridView(sections: sections) { [weak self] id in self?.select(id) }
        // A ScrollView reports no intrinsic height, so measure the content alone at the panel width.
        let contentHeight = NSHostingView(rootView: content.frame(width: width)).fittingSize.height
        let height = min(ceil(contentHeight), bounds.height * 0.8)

        let hostingView = NSHostingView(rootView: SnippetGridContainer(content: content))
        // By default the hosting view resizes the panel to the ScrollView's narrow ideal size; keep the size computed here.
        hostingView.sizingOptions = []
        contentView = hostingView
        let origin = NSPoint(
            x: min(max(point.x, bounds.minX), bounds.maxX - width),
            y: min(max(point.y - height, bounds.minY), bounds.maxY - height)
        )
        setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)
        makeKeyAndOrderFront(nil)
        startMonitoringOutsideClicks()
    }

    func dismiss() {
        stopMonitoringOutsideClicks()
        guard isVisible else { return }
        orderOut(nil)
        contentView = nil
    }

    override func cancelOperation(_ sender: Any?) {
        dismiss()
    }

    override func resignKey() {
        super.resignKey()
        dismiss()
    }

    private func select(_ id: Snippet.ID) {
        // Hide first so keyboard focus returns to the frontmost app before the paste shortcut is posted.
        dismiss()
        onSelect(id)
    }

    private func startMonitoringOutsideClicks() {
        stopMonitoringOutsideClicks()
        // Clicks in other apps do not always take key status from a non-activating panel.
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
    }

    private func stopMonitoringOutsideClicks() {
        guard let outsideClickMonitor else { return }
        NSEvent.removeMonitor(outsideClickMonitor)
        self.outsideClickMonitor = nil
    }
}

struct SnippetGridSection: Identifiable, Equatable {
    let id: SnippetFolder.ID
    /// nil for the top-level folder, whose snippets are shown without a heading.
    let title: String?
    let snippets: [Snippet]

    static func make(from folders: [SnippetFolderDetail], topLevelFolderTitle: String) -> [SnippetGridSection] {
        let sections = folders
            .filter(\.folder.isEnabled)
            .map { detail in
                let isTopLevel = detail.folder.title == topLevelFolderTitle
                return SnippetGridSection(
                    id: detail.folder.id,
                    title: isTopLevel ? nil : detail.folder.title,
                    snippets: detail.snippets.filter(\.isEnabled)
                )
            }
            .filter { !$0.snippets.isEmpty }
        // Keep the folders' own order otherwise; only the top-level folder moves to the front.
        return sections.filter { $0.title == nil } + sections.filter { $0.title != nil }
    }
}

private struct SnippetGridContainer: View {
    let content: SnippetGridView

    var body: some View {
        ScrollView {
            content
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

private struct SnippetGridView: View {
    let sections: [SnippetGridSection]
    let onSelect: (Snippet.ID) -> Void

    private static let palette: [Color] = [.blue, .purple, .pink, .orange, .green, .teal, .indigo, .mint]
    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 8, alignment: .leading)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(sections.enumerated()), id: \.element.id) { offset, section in
                let tint = section.title == nil ? Color.accentColor : Self.palette[offset % Self.palette.count]
                VStack(alignment: .leading, spacing: 6) {
                    if let title = section.title {
                        SnippetGridSectionHeader(title: title, tint: tint)
                    }
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                        ForEach(section.snippets) { snippet in
                            SnippetGridCard(snippet: snippet, tint: tint) { onSelect(snippet.id) }
                        }
                    }
                }
            }
        }
        .padding(14)
    }
}

private struct SnippetGridSectionHeader: View {
    let title: String
    let tint: Color

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder.fill")
                .foregroundStyle(tint)
            Text(title)
                .font(.subheadline.weight(.semibold))
        }
    }
}

private struct SnippetGridCard: View {
    let snippet: Snippet
    let tint: Color
    let action: () -> Void

    @State private var isHovered = false

    /// The first line of the content, shown only when it adds something to the title.
    private var preview: String? {
        let firstLine = snippet.content
            .split(whereSeparator: \.isNewline)
            .first
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let firstLine, !firstLine.isEmpty, firstLine != snippet.title else { return nil }
        return firstLine
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(tint)
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(snippet.title)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    if let preview {
                        Text(preview)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .background(tint.opacity(isHovered ? 0.22 : 0.09), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tint.opacity(isHovered ? 0.6 : 0.22)))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .help(snippet.toolTip ?? "")
    }
}
