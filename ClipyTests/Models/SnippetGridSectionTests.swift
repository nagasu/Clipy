//
//  SnippetGridSectionTests.swift
//  Clipy
//
//  Copyright © 2015-2026 Clipy Project.
//

import Foundation
import Testing
@testable import Clipy

@Suite
struct SnippetGridSectionTests {
    @Test
    func topLevelFolderComesFirstWithoutTitle() {
        let git = folderDetail("git", index: 0, snippets: ["commit"])
        let topLevel = folderDetail("_", index: 1, snippets: ["ok"])
        let review = folderDetail("review", index: 2, snippets: ["review"])

        let sections = SnippetGridSection.make(from: [git, topLevel, review], topLevelFolderTitle: "_")

        #expect(sections.map(\.title) == [nil, "git", "review"])
        #expect(sections.first?.snippets.map(\.title) == ["ok"])
    }

    @Test
    func excludesDisabledFoldersSnippetsAndEmptyFolders() {
        let disabledFolder = folderDetail("disabled", index: 0, isEnabled: false, snippets: ["hidden"])
        let mixed = folderDetail("mixed", index: 1, snippets: ["shown", "hidden"], disabledSnippets: ["hidden"])
        let allDisabled = folderDetail("empty", index: 2, snippets: ["hidden"], disabledSnippets: ["hidden"])

        let sections = SnippetGridSection.make(from: [disabledFolder, mixed, allDisabled], topLevelFolderTitle: "_")

        #expect(sections.map(\.title) == ["mixed"])
        #expect(sections.first?.snippets.map(\.title) == ["shown"])
    }

    private func folderDetail(
        _ title: String,
        index: Int,
        isEnabled: Bool = true,
        snippets titles: [String],
        disabledSnippets: Set<String> = []
    ) -> SnippetFolderDetail {
        let folder = SnippetFolder(id: .init(UUID()), title: title, index: index, isEnabled: isEnabled)
        let snippets = titles.enumerated().map { offset, title in
            Snippet(
                id: .init(UUID()),
                folderID: folder.id,
                title: title,
                content: title,
                index: offset,
                isEnabled: !disabledSnippets.contains(title)
            )
        }
        return SnippetFolderDetail(folder: folder, snippets: snippets)
    }
}
