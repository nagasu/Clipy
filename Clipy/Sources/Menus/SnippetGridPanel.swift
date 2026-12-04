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

    private let columns = [GridItem(.adaptive(minimum: 130), spacing: 6, alignment: .leading)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 4) {
                    if let title = section.title {
                        Text(title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
                        ForEach(section.snippets) { snippet in
                            SnippetGridButton(snippet: snippet) { onSelect(snippet.id) }
                        }
                    }
                }
            }
        }
        .padding(12)
    }
}

private struct SnippetGridButton: View {
    let snippet: Snippet
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(snippet.title)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .help(snippet.toolTip ?? "")
    }
}
