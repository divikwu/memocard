import MemoCardCore
import SwiftUI

extension IOSEditSession.Attachment {
    func removeAction(disabled: Bool) -> NativeAction {
        NativeAction(id: "remove-image:" + path, title: "移除图片", imagePath: path, disabled: disabled)
    }
}

extension NativeHost {
    func render() {
        let available = vault != nil && !busy
        let destinations = [
            NativeAction(id: "tags", title: "标签", icon: "tag-01", selected: page == .tags),
            NativeAction(id: "calendar", title: "日历", icon: "calendar", selected: page == .calendar),
            NativeAction(id: "settings", title: "设置", icon: "tag-settings", selected: page == .settings),
        ]
        let current = destinations.first { $0.title == overflowPage.rawValue } ?? destinations[0]
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        let pages = [
            NativeAction(id: "home", title: phone ? "首页" : "主页", icon: "home", selected: page == .home),
            NativeAction(id: "notes", title: LibraryPage.notes.rawValue, icon: "notebook", selected: page == .notes),
            NativeAction(id: "search", title: "搜索", icon: "search", disabled: !available),
            NativeAction(id: "destinations", title: current.title, icon: current.icon, selected: current.selected),
        ]
        let quickCapture = NativeAction(id: "capture", title: capture?.nonempty == true ? "继续未完成的记录…" : "记下此刻的想法…",
                                        icon: "plus", badge: capture?.nonempty == true ? 1 : nil, disabled: !available)
        let refresh = NativeAction(id: "refresh", title: "刷新笔记库", icon: "arrow.clockwise", disabled: !available)
        let drafts = NativeAction(id: "drafts", title: "草稿", icon: "doc.badge.clock", disabled: !available)
        let settings = NativeAction(id: "settings", title: "设置", icon: "gearshape")
        let menu: [NativeAction]
        var sections = editor == nil ? [NativeSection(id: "tabs", actions: pages), NativeSection(id: "destinations", actions: destinations),
                                            NativeSection(id: "quick-capture", actions: [quickCapture])] : []
        if let editor {
            var noteActions: [NativeAction] = []
            if editor.hash != nil {
                let pinned = pins.pins[editor.id] != nil
                noteActions.append(NativeAction(id: "pin", title: pinned ? "取消置顶" : "置顶笔记",
                                                assetIcon: pinned ? "Editor-PinOff" : "Editor-Pin"))
            }
            menu = noteActions + [
                NativeAction(id: "delete", title: "删除笔记", assetIcon: "Editor-Delete02", disabled: editor.hash == nil, destructive: true),
            ]
        } else if [.home, .notes, .tags].contains(page) {
            sections.append(NativeSection(id: "library-menu", actions: [
                NativeAction(id: "vault", title: "切换笔记库", icon: "arrow.left.arrow.right"),
                refresh, settings, drafts,
                NativeAction(id: "trash", title: "垃圾箱", icon: "trash", disabled: !available),
            ]))
            menu = []
        } else {
            menu = [
                refresh, NativeAction(id: "vault", title: "笔记库", icon: "folder"),
                NativeAction(id: "trash", title: "回收站", icon: "trash", disabled: !available), settings,
            ]
        }
        let chrome = NativeSurface(
            id: "chrome", instance: "chrome", kind: "chrome", title: editor == nil ? page.rawValue : "笔记",
            theme: appearance["theme"], sections: sections,
            leading: editor == nil && page == .tags && directoryTag != nil ? nil : NativeAction(
                id: editor == nil ? "navigation" : "back", title: editor == nil ? "导航" : "返回",
                icon: editor == nil ? "sidebar.left" : "chevron.left"),
            menu: menu,
            bottom: editor != nil || [.tags, .settings, .trash, .drafts].contains(page)
                ? []
                : [
                    NativeAction(id: "search", title: "搜索全部笔记", icon: "magnifyingglass", disabled: !available),
                    quickCapture,
                ])
        var surfaces = [chrome]
        if page == .settings && editor == nil { surfaces.append(settingsSurface) }
        if let overlay {
            var surface = NativeSurface(id: overlay, instance: overlayInstance, kind: "list", title: "", presented: true)
            switch overlay {
            case "navigation":
                surface.sections = [
                    NativeSection(
                        id: "pages",
                        actions: [
                            pages[0], pages[1], NativeAction(id: "calendar", title: "日历", icon: "calendar", disabled: true),
                            destinations[0],
                        ]),
                    NativeSection(
                        id: "library",
                        actions: [
                            NativeAction(id: "vault", title: status?.vaultName ?? "笔记库", icon: "tag-folder"),
                            NativeAction(id: "settings", title: "设置", icon: "tag-settings"),
                        ]),
                ]
            case "vault":
                let entries = bookmarks
                surface = NativeSurface(
                    id: overlay, instance: overlayInstance, kind: "list", title: "笔记库", presented: true,
                    sections: [
                        NativeSection(
                            id: "vaults", title: entries.isEmpty ? nil : "已关联的笔记库",
                            actions: entries.map {
                                NativeAction(id: "vault:" + $0.id, title: $0.name, selected: status?.vaultId == $0.id)
                            }),
                        NativeSection(
                            id: "open", title: "笔记库操作",
                            actions: [
                                NativeAction(id: "create-vault", title: "新建笔记库", assetIcon: "Vault-add"),
                                NativeAction(id: "choose", title: "打开笔记库", assetIcon: "Sidebar-tag-folder"),
                                NativeAction(id: "settings", title: "笔记库设置", assetIcon: "Sidebar-tag-settings"),
                            ]),
                    ])
            case "collection-filters": surface = filterSurface
            case "search": surface = searchSurface
            case "capture": surface = captureSurface
            case "confirm-delete":
                surface = NativeSurface(
                    id: overlay, instance: overlayInstance, kind: "alert", title: "移入回收站？", presented: true,
                    sections: [
                        NativeSection(id: "delete", actions: [NativeAction(id: "confirm", title: "移入回收站", destructive: true)])
                    ])
            default: break
            }
            surfaces.append(surface)
        }
        for surface in nativeSurfaces.values where !surfaces.contains(where: { $0.id == surface.id }) {
            nativeSurfaceStore.remove(id: surface.id, instance: surface.instance)
        }
        for surface in surfaces { nativeSurfaceStore.update(surface) }
    }
    func tagAction(_ name: String) -> NativeAction {
        NativeAction(id: "tag:" + name, title: name, glyph: preferences.icons[name] ?? "", defaultIcon: "hash")
    }
    private var noteFilterFeatures: [NativeAction] {
        let types = [
            ("untagged", "无标签", "hash"), ("images", "有图片", "image"), ("links", "有链接", "link"),
        ]
        return types.filter { directoryTag == nil || $0.0 != "untagged" }.map {
            NativeAction(
                id: $0.0, title: $0.1, icon: $0.2, path: "features", badge: collectionMatchesSelection ? result.filterCounts[$0.0] : nil, selected: collectionFilters.features.contains($0.0))
        }
    }
    func selectNoteFeatures(_ filters: Set<String>) {
        guard filters != collectionFilters.features else { return }
        collectionFilters.features = filters
        reloadCollectionSelection()
    }

    var filterSurface: NativeSurface {
        let selected = Set(collectionFilters.tags)
        let colors = tagColors
        let usesScopedCounts = directoryTag != nil || !collectionFilters.features.isEmpty
        let scopedCounts: [String: Int]?
        // Tag counts depend on the directory and feature filters, even while a new tag selection loads.
        if usesScopedCounts, !isOpeningVault, case let .notes(filters, scopeTag) = resultQuery,
           scopeTag == directoryTag, filters.features == collectionFilters.features {
            scopedCounts = result.quickFilterTagCounts
        } else {
            scopedCounts = nil
        }
        func tagOption(_ name: String, count: Int? = nil) -> NativeAction {
            var action = tagAction(name)
            action.path = "tags"
            action.color = colors[name]
            action.badge = count
            action.selected = selected.contains(name)
            return action
        }
        var matching = tags.filter {
            $0.name != directoryTag && (!usesScopedCounts || scopedCounts?[$0.name] != nil || selected.contains($0.name))
        }
        let missing = selected.subtracting(matching.lazy.map(\.name))
        if !missing.isEmpty {
            matching += missing.map { IOSTag(name: $0, count: 0) }
            matching.sort { $0.name < $1.name }
        }
        let groups = Dictionary(grouping: matching) { String($0.sortKey.prefix(1)).uppercased() }
        let sections = groups.keys.sorted().map { key in
            NativeSection(
                id: "group:" + key, title: key,
                actions: groups[key]?.map { tagOption($0.name, count: usesScopedCounts ? scopedCounts?[$0.name] : $0.count) })
        }
        let categories = [
            NativeSection(id: "tags", title: "标签", message: tags.isEmpty ? "暂无标签" : "当前筛选下没有可选标签", icon: "hash"),
            NativeSection(id: "features", title: "内容类型", actions: noteFilterFeatures, icon: "tag-layers"),
        ] + filterProperties.map { field in
            let options = (field.options ?? []).map { option in
                NativeAction(id: field.optionID(option.name), title: option.name, icon: field.icon, path: field.categoryID,
                             color: option.color, selected: collectionFilters.properties[field.name]?.contains(option.name) == true)
            }
            return NativeSection(id: field.categoryID, title: field.label, message: "暂无选项", actions: options, icon: "tag-" + field.icon)
        }
        let applied = collectionFilters.tags.map { tagOption($0) } + categories.flatMap { ($0.actions ?? []).filter { $0.selected == true } }
        return NativeSurface(
            id: "collection-filters", instance: overlayInstance, kind: "list", title: "筛选笔记", presented: true,
            error: filterPropertiesError,
            sections: [NativeSection(id: "applied", actions: applied)] + categories + sections)
    }
    var searchSurface: NativeSurface {
        let query = searchPageQuery ?? searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        var sections = [
            NativeSection(id: "query", fields: [
                NativeField(id: "query", title: searchScope.prompt, value: searchQuery),
                NativeField(id: "scope", title: "搜索范围", value: searchScope.rawValue),
            ])
        ]
        if query.isEmpty && searchScope != .tags {
            let today = Calendar.current.startOfDay(for: .now)
            for (index, note) in searchPage.notes.enumerated() {
                let day = recentSearchGroup(note.updatedAt, today: today)
                let action = NativeAction(id: "note:" + note.id, title: note.displayTitle, selected: index == searchIndex)
                if sections.last?.id == day {
                    sections[sections.count - 1].actions?.append(action)
                } else {
                    sections.append(NativeSection(id: day, title: day, actions: [action]))
                }
            }
        } else {
            let showTags = searchScope == .tags || (searchScope == .all && (!searchLoading || searchPageQuery != nil))
            let rankedTags = (showTags ? tags : []).compactMap { tag in
                (query.isEmpty ? 0 : tag.searchRank(query, includeLatinAliases: searchScope == .tags)).map { (tag: tag, rank: $0) }
            }.sorted {
                if $0.rank != $1.rank { return $0.rank < $1.rank }
                if $0.tag.count != $1.tag.count { return $0.tag.count > $1.tag.count }
                return $0.tag.name.localizedStandardCompare($1.tag.name) == .orderedAscending
            }
            var hits = rankedTags.enumerated().map { (rank: $0.element.rank, position: $0.offset, action: tagAction($0.element.tag.name)) }
            for (position, note) in searchPage.notes.enumerated() where searchScope != .tags {
                let title = note.displayTitle
                let rank = title.caseInsensitiveCompare(query) == .orderedSame ? 0 : title.localizedCaseInsensitiveContains(query) ? 2 : 3
                hits.append((rank, position, NativeAction(id: "note:" + note.id, title: title)))
            }
            hits.sort { ($0.rank, $0.position) < ($1.rank, $1.position) }
            let actions = hits.enumerated().map { index, hit in
                var action = hit.action
                action.selected = index == searchIndex
                return action
            }
            sections.append(NativeSection(id: "results", actions: actions))
        }
        let empty = sections.allSatisfy { $0.actions?.isEmpty != false }
        sections.append(
            NativeSection(
                id: "more",
                actions: searchError != nil
                    ? [NativeAction(id: "retry", title: "重试")]
                    : searchLoading || searchPage.nextCursor == nil ? [] : [NativeAction(id: "more", title: "加载更多结果")]))
        let emptyMessage: String
        switch searchScope {
        case .tags: emptyMessage = query.isEmpty ? "还没有标签" : "没有找到相关标签"
        case .notes: emptyMessage = query.isEmpty ? "笔记库中还没有笔记" : "没有找到相关笔记"
        case .all: emptyMessage = query.isEmpty ? "笔记库中还没有笔记" : "没有找到相关笔记或标签"
        }
        return NativeSurface(
            id: "search", instance: overlayInstance, kind: "search", title: "搜索", presented: true,
            loading: searchLoading, searchResultQuery: searchScope == .tags ? query : searchPageQuery,
            message: empty && searchError == nil ? emptyMessage : nil,
            error: searchError, sections: sections)
    }
    var captureSurface: NativeSurface {
        let images = capture?.attachments ?? []
        return NativeSurface(
            id: "capture", instance: overlayInstance, kind: "capture", title: "快速记录", presented: true, busy: busy,
            error: capture?.failure,
            sections: [
                NativeSection(
                    id: "text",
                    fields: [
                        NativeField(
                            id: "text", title: "记下此刻的想法…", value: capture?.body ?? "", kind: "multiline",
                            disabled: busy)
                    ]),
                NativeSection(
                    id: "images",
                    actions: [NativeAction(id: "image", title: "添加图片", disabled: busy)]
                        + images.map { $0.removeAction(disabled: busy) }),
                NativeSection(
                    id: "more",
                    actions: [NativeAction(id: "continue", title: "切换为页面"), NativeAction(id: "drafts", title: "保留草稿")]
                        + (capture?.nonempty == true || capture?.isImportingPhotos == true
                            ? [NativeAction(id: "new", title: "另建笔记", icon: "square.and.pencil")] : [])),
            ],
            primary: NativeAction(id: "record", title: "记录", disabled: busy || capture?.canRecord != true))
    }

    func nativeAction(_ surface: NativeSurface, _ action: String, value: String? = nil) {
        #if DEBUG
            if isPreview {
                guard let current = nativeSurfaces[surface.id], current.instance == surface.instance else { return }
                if action != "close" {
                    guard current.presented == true || current.kind == "chrome" else { return }
                    if value != nil {
                        guard
                            current.sections?.flatMap({ $0.fields ?? [] }).contains(where: {
                                $0.id == action && $0.disabled != true
                            }) == true
                        else { return }
                    } else {
                        let menu = (current.menu ?? []) + (current.titleMenu ?? []) + (current.bottom ?? [])
                        let buttons =
                            (current.sections?.flatMap { $0.actions ?? [] } ?? []) + menu
                            + [current.primary, current.leading, current.pin].compactMap { $0 }
                        guard buttons.contains(where: { $0.id == action && $0.disabled != true }) else { return }
                    }
                }
                previewAction?(current, action, value)
                return
            }
        #endif
        let openingTab = isOpeningVault && surface.id == "chrome" && (action == "home" || action == "notes")
        let openingSearch = isOpeningVault && surface.id == "search" && ["query", "scope", "close"].contains(action)
        guard nativeSurfaces[surface.id]?.instance == surface.instance, !busy || openingTab || openingSearch else { return }
        if surface.id == "collection-filters" {
            switch action {
            case "close":
                present(nil)
                return
            case "all", "clear:features":
                selectNoteFeatures([])
                return
            case "untagged", "images", "links":
                selectNoteFeatures(collectionFilters.features.symmetricDifference([action]))
                return
            case "clear:tags":
                collectionFilters.tags.removeAll()
            case let id where id.hasPrefix("clear:property:"):
                guard let field = filterProperties.first(where: { "clear:" + $0.categoryID == id }) else { return }
                collectionFilters.properties.removeValue(forKey: field.name)
            case let id where id.hasPrefix("choice:"):
                guard let option = surface.sections?.lazy.compactMap({ $0.actions?.first { $0.id == id } }).first,
                      let field = filterProperties.first(where: { $0.categoryID == option.path }),
                      field.options?.contains(where: { $0.name == option.title }) == true else { return }
                var values = collectionFilters.properties[field.name] ?? []
                values.formSymmetricDifference([option.title])
                collectionFilters.properties[field.name] = values.isEmpty ? nil : values
            case let id where id.hasPrefix("tag:"):
                let tag = String(id.dropFirst("tag:".count))
                if collectionFilters.tags.contains(tag) { collectionFilters.tags.removeAll { $0 == tag } } else { collectionFilters.tags.append(tag) }
            default: return
            }
            reloadCollectionSelection()
            return
        }
        if surface.id == "capture", let capture {
            captureAction(action, value, session: capture)
            return
        }
        if surface.id == "search" {
            switch action {
            case "up", "down":
                let count = (surface.sections ?? []).filter { $0.id != "more" }.reduce(0) { $0 + ($1.actions?.count ?? 0) }
                searchIndex = max(0, min(count - 1, searchIndex + (action == "up" ? -1 : 1)))
                render()
                return
            case "scope":
                if let value, let scope = IOSSearchScope(rawValue: value) { selectSearchScope(scope) }
                return
            case "query":
                updateSearchQuery(value ?? "")
                return
            case "more", "retry":
                Task { await loadSearch(more: action == "more") }
                return
            default: break
            }
        }
        if surface.id == "settings", value != nil || action == "resetAppearance" {
            if action == "resetAppearance" { run { try await self.appIcon.select(.standard) } }
            appearance.change(action, value)
            render()
            return
        }
        switch action {
        case "close":
            let back = surface.id == "vault" && returnToNavigation
            returnToNavigation = false
            present(back ? "navigation" : nil)
        case "choose": pickVault()
        case "create-vault": pickVault(create: true)
        case "remove-vault":
            guard surface.id == "vault", let value, value.hasPrefix("vault:") else { return }
            run { try await self.removeBookmark(String(value.dropFirst("vault:".count))) }
        case "vault":
            returnToNavigation = overlay == "navigation"
            present("vault")
        case "navigation", "search", "collection-filters": present(action)
        case "capture":
            guard let vault else { return }
            if capture == nil {
                capture = IOSEditSession(vault: vault, autoCommit: false)
                UserDefaults.standard.set(capture?.draftKey, forKey: captureKey)
            }
            present("capture")
        case "home": navigate(.home)
        case "notes": navigate(.notes, keepNotesFilters: surface.id == "chrome")
        case "tags": navigate(.tags)
        case "calendar": navigate(.calendar)
        case "settings": navigate(.settings)
        case "drafts": navigate(.drafts)
        case "trash": navigate(.trash)
        case "refresh": refresh()
        case "cards", "list":
            layout = action
            UserDefaults.standard.set(action, forKey: "ios.collection.layout")
            render()
        case "back": run { try await self.closeEditor() }
        case "pin": if let id = editor?.id { setPinned(id) }
        case "delete": present("confirm-delete")
        case "confirm":
            guard let editor else { return }
            busy = true
            present(nil)
            run {
                defer {
                    self.busy = false
                    self.render()
                }
                try await editor.flush()
                guard let hash = editor.hash else { return }
                _ = try await editor.vault.object("deleteNote", ["id": editor.id, "baseHash": hash])
                guard self.vault === editor.vault else { return }
                self.removeDeletedNoteFromLists(editor.id)
                if self.editor === editor { self.exitEditor(deleted: true) }
                else { self.refresh() }
            }
        default:
            if action.hasPrefix("tag:") {
                openTag(String(action.dropFirst(4)))
            } else if action.hasPrefix("note:") {
                run { try await self.edit(String(action.dropFirst(5))) }
            } else if action.hasPrefix("vault:"), let entry = bookmarks.first(where: { "vault:" + $0.id == action }) {
                Task {
                    present(nil)
                    await restore(entry.data, expected: entry.id)
                }
            }
        }
    }
    private func captureAction(_ action: String, _ value: String?, session: IOSEditSession) {
        switch action {
        case "text": session.body = value ?? ""
        case "close", "drafts", "continue", "record", "new":
            if action == "record", !session.canRecord { return }
            busy = true
            render()
            run {
                defer {
                    self.busy = false
                    self.render()
                }
                if let task = session.photoImportTask, await !task.value { return }
                guard self.capture === session, self.vault === session.vault, self.overlay == "capture" else { return }
                if action == "record" {
                    try await session.flush()
                    self.finishCapture()
                } else {
                    try await session.protect()
                }
                if action == "new" {
                    guard self.capture === session, self.vault === session.vault else { return }
                    try await self.edit()
                    return
                }
                if action == "continue" {
                    if session.inheritedTags.isEmpty { session.inheritedTags = self.collectionTags }
                    session.continueCaptureAsPage()
                    self.editor = session
                    self.finishCapture()
                }
                self.present(nil)
                if action == "drafts" { self.navigate(.drafts) }
                self.refresh()
            }
        default:
            if action.hasPrefix("remove-image:") {
                session.removeAttachment(at: String(action.dropFirst("remove-image:".count)))
            }
        }
        render()
    }
}
