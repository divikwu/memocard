import SwiftUI

extension NativeHost {
    func render() {
        let available = vault != nil && !busy
        let destinations = [
            NativeAction(id: "tags", title: "标签", icon: "hash", selected: page == .tags),
            NativeAction(id: "calendar", title: "日历", icon: "calendar", selected: page == .calendar),
            NativeAction(id: "settings", title: "设置", icon: "tag-settings", selected: page == .settings),
        ]
        let current = destinations.first { $0.title == overflowPage.rawValue } ?? destinations[0]
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        let pages = [
            NativeAction(id: "home", title: phone ? "首页" : "主页", icon: "home", selected: page == .home),
            NativeAction(id: "notes", title: phone ? "全部笔记" : "所有笔记", icon: "notebook", selected: page == .notes),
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
        if editor != nil {
            menu = [
                NativeAction(id: "save", title: "保存笔记", icon: "checkmark"),
                NativeAction(id: "delete", title: "删除笔记", icon: "trash", disabled: editor?.hash == nil, destructive: true),
            ]
        } else if [.home, .notes, .tags].contains(page) {
            sections.append(NativeSection(id: "library-menu", actions: [
                NativeAction(id: "vault", title: "切换笔记库", icon: "arrow.left.arrow.right"),
                refresh, settings, drafts,
                NativeAction(id: "trash", title: "垃圾箱", icon: "trash", disabled: !available),
            ]))
            if page == .tags {
                menu = [layout == "cards"
                    ? NativeAction(id: "list", title: "以列表形式查看", icon: "list.bullet")
                    : NativeAction(id: "cards", title: "以标签形式显示", icon: "tag")]
            } else {
                menu = []
            }
        } else {
            menu = [
                refresh, NativeAction(id: "vault", title: "笔记库", icon: "folder"),
                NativeAction(id: "trash", title: "回收站", icon: "trash", disabled: !available), settings,
            ]
        }
        let chrome = NativeSurface(
            id: "chrome", instance: "chrome", kind: "chrome", title: editor == nil ? page.rawValue : "笔记",
            theme: appearance["theme"], sections: sections,
            leading: NativeAction(
                id: editor == nil ? "navigation" : "back", title: editor == nil ? "导航" : "返回",
                icon: editor == nil ? "sidebar.left" : "chevron.left"),
            pin: editor.flatMap { e in
                e.hash == nil
                    ? nil
                    : NativeAction(
                        id: "pin", title: pins.pins[e.id] == nil ? "固定到主页" : "取消固定",
                        icon: pins.pins[e.id] == nil ? "pin" : "pin.fill")
            },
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
                    NativeSection(id: "pinned-tags", title: "置顶标签", actions: preferences.pinned.map { tagAction($0) }),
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
        let glyph = preferences.icons[name]
        return NativeAction(
            id: "tag:" + name, title: name, icon: glyph?.hasPrefix("icon:") == true ? String(glyph!.dropFirst(5)) : "hash",
            emoji: glyph?.hasPrefix("icon:") == false ? glyph : nil)
    }
    var noteTypes: [NativeAction] {
        let types = [
            ("all", "全部类型", "layers"), ("untagged", "无标签", "hash"), ("images", "有图片", "image"), ("links", "有链接", "link"),
        ]
        return types.map {
            NativeAction(
                id: $0.0, title: $0.1, icon: $0.2, badge: result.filterCounts[$0.0], selected: $0.0 == (quickFilter ?? "all"))
        }
    }
    func selectNoteType(_ id: String) {
        let next = id == "all" ? nil : id
        guard next != quickFilter else { return }
        let animate = page == .notes && overlay == nil && !UIAccessibility.isReduceMotionEnabled
        let origins = animate ? collectionScroll.departureFrames() : nil
        quickFilter = next
        reloadCollectionSelection(keepingResults: page == .notes)
        if let origins { collectionScroll.prepareArrival(from: origins) }
    }

    var filterSurface: NativeSurface {
        let matching = tags.filter {
            $0.matches(filterQuery)
                && (quickFilter == nil || result.quickFilterTagCounts[$0.name] != nil || selectedTags.contains($0.name))
        }
        let groups = Dictionary(grouping: matching) { String($0.sortKey.prefix(1)).uppercased() }
        let sections = groups.keys.sorted().map { key in
            NativeSection(
                id: "group:" + key, title: key,
                actions: groups[key]?.map { tag in
                    var action = tagAction(tag.name)
                    action.badge = quickFilter == nil ? tag.count : result.quickFilterTagCounts[tag.name]
                    action.selected = selectedTags.contains(tag.name)
                    return action
                })
        }
        return NativeSurface(
            id: "collection-filters", instance: overlayInstance, kind: "list", title: "筛选笔记", presented: true,
            sections: [
                NativeSection(id: "types", title: "类型", actions: noteTypes),
                NativeSection(
                    id: "tags", title: "标签", message: matching.isEmpty ? (filterQuery.isEmpty ? "暂无标签" : "没有匹配的标签") : nil),
            ] + sections,
            primary: NativeAction(id: "clear", title: "清除筛选", disabled: selectedTags.isEmpty && quickFilter == nil))
    }
    var searchSurface: NativeSurface {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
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
            let rankedTags = (searchScope == .notes ? [] : tags).compactMap { tag in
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
                    : searchPage.nextCursor == nil ? [] : [NativeAction(id: "more", title: "加载更多结果")]))
        let emptyMessage: String
        switch searchScope {
        case .tags: emptyMessage = query.isEmpty ? "还没有标签" : "没有找到相关标签"
        case .notes: emptyMessage = query.isEmpty ? "笔记库中还没有笔记" : "没有找到相关笔记"
        case .all: emptyMessage = query.isEmpty ? "笔记库中还没有笔记" : "没有找到相关笔记或标签"
        }
        return NativeSurface(
            id: "search", instance: overlayInstance, kind: "search", title: "搜索", presented: true,
            loading: searchLoading, message: empty && searchError == nil ? (searchLoading ? "正在搜索笔记…" : emptyMessage) : nil,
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
                            id: "text", title: "记下此刻的想法…", value: capture?.body ?? "", kind: "multiline", disabled: busy)
                    ]),
                NativeSection(
                    id: "images",
                    actions: [NativeAction(id: "image", title: "添加图片", disabled: busy)]
                        + images.map { NativeAction(id: "remove-image:" + $0.path, title: "移除图片", imagePath: $0.path) }),
                NativeSection(
                    id: "more",
                    actions: [NativeAction(id: "continue", title: "切换为页面"), NativeAction(id: "drafts", title: "保留草稿")]
                        + (capture?.nonempty == true ? [NativeAction(id: "new", title: "另建笔记", icon: "square.and.pencil")] : [])),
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
        guard nativeSurfaces[surface.id]?.instance == surface.instance, !busy else { return }
        if surface.id == "collection-filters" {
            switch action {
            case "close":
                present(nil)
                return
            case "query":
                filterQuery = value ?? ""
                render()
                return
            case "clear":
                selectedTags = []
                quickFilter = nil
                filterQuery = ""
            case "all", "untagged", "images", "links":
                selectNoteType(action)
                return
            default:
                guard action.hasPrefix("tag:") else { return }
                let tag = String(action.dropFirst(4))
                if selectedTags.contains(tag) { selectedTags.removeAll { $0 == tag } } else { selectedTags.append(tag) }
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
        if surface.id == "settings", value != nil || action.hasPrefix("reset") {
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
        case "save":
            run {
                try await self.editor?.flush()
                self.render()
            }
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
                if self.editor === editor { self.exitEditor() }
            }
        default:
            if action.hasPrefix("tag:") {
                navigate(.notes, tag: String(action.dropFirst(4)))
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
            busy = true
            render()
            run {
                defer {
                    self.busy = false
                    self.render()
                }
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
                    if self.page == .notes, session.inheritedTags.isEmpty { session.inheritedTags = self.selectedTags }
                    session.integrateAttachments()
                    session.autoCommit = true
                    self.editor = session
                    self.finishCapture()
                }
                self.present(nil)
                if action == "drafts" { self.navigate(.drafts) }
                self.refresh()
            }
        default:
            if action.hasPrefix("remove-image:") {
                session.attachments.removeAll { "remove-image:" + $0.path == action }
            }
        }
        render()
    }
}
