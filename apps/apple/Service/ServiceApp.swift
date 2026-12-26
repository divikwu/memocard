import AppKit
import MemoCardLocalWeb
import ServiceManagement

@MainActor
@main
final class ServiceApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var host: ServiceHost!
    private var pendingOpenURLs: [URL] = []

    static func main() {
        let application = NSApplication.shared
        let delegate = ServiceApp()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        application.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do { host = try ServiceHost() }
        catch {
            let alert = NSAlert(error: error)
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        host.stateChanged = { [weak self] in self?.rebuildMenu() }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = Self.menuBarIcon()
        statusItem.button?.toolTip = "MemoCard 本机服务"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        rebuildMenu()
        run { try await self.host.startWeb() }
        let urls = pendingOpenURLs
        pendingOpenURLs.removeAll()
        application(NSApplication.shared, open: urls)
    }

    func applicationWillTerminate(_ notification: Notification) { host?.shutdown() }

    private static func menuBarIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: true) { _ in
            NSColor.black.setStroke()
            let note = NSBezierPath()
            note.move(to: NSPoint(x: 2, y: 7.2))
            note.line(to: NSPoint(x: 2, y: 4))
            note.curve(to: NSPoint(x: 4.5, y: 1.5), controlPoint1: NSPoint(x: 2, y: 2.6), controlPoint2: NSPoint(x: 3.1, y: 1.5))
            note.line(to: NSPoint(x: 13.2, y: 1.5))
            note.line(to: NSPoint(x: 18, y: 6.3))
            note.line(to: NSPoint(x: 18, y: 7.2))
            note.move(to: NSPoint(x: 13.2, y: 1.5))
            note.line(to: NSPoint(x: 13.2, y: 5.2))
            note.curve(to: NSPoint(x: 14.3, y: 6.3), controlPoint1: NSPoint(x: 13.2, y: 5.8), controlPoint2: NSPoint(x: 13.7, y: 6.3))
            note.line(to: NSPoint(x: 18, y: 6.3))

            let glasses = NSBezierPath()
            glasses.appendOval(in: NSRect(x: 1.45, y: 9.1, width: 7.3, height: 7.3))
            glasses.appendOval(in: NSRect(x: 11.25, y: 9.1, width: 7.3, height: 7.3))
            glasses.move(to: NSPoint(x: 8.75, y: 12.75))
            glasses.curve(to: NSPoint(x: 11.25, y: 12.75), controlPoint1: NSPoint(x: 9.4, y: 12.1), controlPoint2: NSPoint(x: 10.6, y: 12.1))
            for path in [note, glasses] {
                path.lineWidth = 1.5
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.stroke()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "MemoCard"
        return image
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard host != nil else { pendingOpenURLs.append(contentsOf: urls); return }
        for url in urls {
            switch (url.scheme, url.host) {
            case ("memocard-service", "open-web"): run { try await self.host.openWeb() }
            case ("memocard-service", "configure-mcp"): run { try await self.host.enableMCP() }
            case ("memocard", "note"): run(failureTitle: "无法打开笔记") { try await self.host.openNote(url) }
            default: break
            }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) { rebuildMenu() }

    private func rebuildMenu() {
        guard let menu = statusItem?.menu, let host else { return }
        menu.removeAllItems()
        let vault = NSMenuItem(title: host.currentVaultName, action: nil, keyEquivalent: "")
        vault.isEnabled = false
        menu.addItem(vault)
        let webStatus = NSMenuItem(title: host.webRunning ? "本机 Web：运行中" : "本机 Web：已停止", action: nil, keyEquivalent: "")
        webStatus.isEnabled = false
        menu.addItem(webStatus)
        menu.addItem(.separator())
        let vaults = host.registeredVaults
        let removal = NSMenu()
        for (index, vault) in vaults.enumerated() {
            let duplicate = vaults.contains { $0.name == vault.name && $0.id != vault.id }
            let name = duplicate ? "\(vault.name) (\(vault.id.prefix(8)))" : vault.name
            let entry = item(name, #selector(activateVault(_:)), enabled: !vault.active)
            if index < 9 {
                entry.keyEquivalent = String(index + 1)
                entry.keyEquivalentModifierMask = [.option]
            }
            entry.state = vault.active ? .on : .off
            entry.representedObject = vault.id
            menu.addItem(entry)
            if !vault.active {
                let option = item(name, #selector(removeVaultRecord(_:)))
                option.representedObject = vault.id
                removal.addItem(option)
            }
        }
        if !vaults.isEmpty { menu.addItem(.separator()) }
        menu.addItem(item(host.currentVaultName == "未选择笔记库" ? "打开已有笔记库…" : "切换笔记库…", #selector(selectVault)))
        menu.addItem(item("创建新笔记库…", #selector(createVault)))
        if removal.numberOfItems > 0 {
            menu.addItem(withTitle: "从列表移除", action: nil, keyEquivalent: "").submenu = removal
        }
        menu.addItem(.separator())
        menu.addItem(item("打开 Web", #selector(openWeb), enabled: true))
        menu.addItem(item("复制访问链接", #selector(copyLink), enabled: true))
        menu.addItem(item("停止 Web", #selector(stopWeb), enabled: host.webRunning))
        menu.addItem(.separator())
        let summary = host.mcpGrantCount == 0 ? "已停止" : "\(host.mcpOnlineCount) / \(host.mcpGrantCount) 个笔记库已连接"
        let mcpStatus = NSMenuItem(title: "MCP：\(summary)", action: nil, keyEquivalent: "")
        mcpStatus.isEnabled = false
        menu.addItem(mcpStatus)
        menu.addItem(mcpPermissions(host))
        menu.addItem(item("复制 MCP 配置路径", #selector(copyMCPPath), enabled: host.mcpRunning))
        menu.addItem(item("停用 MCP 并撤销全部授权", #selector(disableMCP), enabled: host.mcpEnabled))
        menu.addItem(.separator())
        let login = item("登录时启动", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        if SMAppService.mainApp.status == .requiresApproval {
            menu.addItem(item("在系统设置中批准…", #selector(openLoginSettings)))
        }
        menu.addItem(.separator())
        menu.addItem(item("退出 MemoCard 服务", #selector(quit), key: "q"))
    }

    private func mcpPermissions(_ host: ServiceHost) -> NSMenuItem {
        let entry = NSMenuItem(title: "MCP 笔记库权限", action: nil, keyEquivalent: "")
        let list = NSMenu()
        let vaults = host.mcpVaults
        if vaults.isEmpty { list.addItem(withTitle: "请先打开或创建笔记库", action: nil, keyEquivalent: "") }
        for vault in vaults {
            let current = host.mcpAccess(for: vault.id)
            let offline = current != .off && !host.mcpOnline(vault.id)
            let duplicate = vaults.contains { $0.name == vault.name && $0.id != vault.id }
            let name = duplicate ? "\(vault.name) (\(vault.id.prefix(8)))" : vault.name
            let scoped = !host.mcpRules(for: vault.id).isEmpty
            let title = "\(name) · \(current.title)" + (scoped ? " · 已设规则" : "") + (offline ? "（未连接）" : "")
            let row = list.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let choices = NSMenu()
            choices.autoenablesItems = false
            for access in MCPAccess.allCases {
                let pick = access != .off && host.mcpDirectory == nil
                let option = item(access.title + (pick ? "…" : ""), #selector(changeMCPAccess(_:)),
                                  enabled: current != access || offline)
                option.state = current == access ? .on : .off
                option.representedObject = (vault.id, access)
                choices.addItem(option)
            }
            let rules = item("笔记范围与属性…", #selector(editMCPRules(_:)))
            rules.representedObject = (vault.id, name)
            choices.addItem(.separator())
            choices.addItem(rules)
            row.submenu = choices
        }
        entry.submenu = list
        return entry
    }

    private func item(_ title: String, _ action: Selector, enabled: Bool = true, key: String = "") -> NSMenuItem {
        let value = NSMenuItem(title: title, action: action, keyEquivalent: key)
        value.target = self
        value.isEnabled = enabled
        return value
    }

    private func run(failureTitle: String? = nil, _ operation: @escaping @MainActor () async throws -> Void) {
        Task { @MainActor in
            do { try await operation() }
            catch {
                if let failureTitle {
                    let alert = NSAlert()
                    alert.alertStyle = .warning
                    alert.messageText = failureTitle
                    alert.informativeText = error.localizedDescription
                    alert.addButton(withTitle: "好")
                    alert.runModal()
                } else {
                    NSAlert(error: error).runModal()
                }
            }
            rebuildMenu()
        }
    }

    @objc private func selectVault() { run(failureTitle: "无法打开笔记库") { try await self.host.chooseVault(create: false) } }
    @objc private func activateVault(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        run(failureTitle: "无法切换笔记库") { try await self.host.chooseRegisteredVault(id: id) }
    }
    @objc private func removeVaultRecord(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        let alert = NSAlert()
        alert.messageText = "从列表移除「\(sender.title)」？"
        alert.informativeText = "只移除此 Mac 上的记录。笔记库文件和草稿都会保留，MCP 权限不变。以后可以重新打开该文件夹。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "移除")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        run(failureTitle: "无法移除笔记库记录") { try self.host.removeVaultRecord(id: id) }
    }
    @objc private func createVault() { run { try await self.host.chooseVault(create: true) } }
    @objc private func openWeb() { run { try await self.host.openWeb() } }
    @objc private func copyLink() { run { try await self.host.copyWebLink() } }
    @objc private func stopWeb() { host.stopWeb(); rebuildMenu() }
    @objc private func editMCPRules(_ sender: NSMenuItem) {
        guard let (id, name) = sender.representedObject as? (String, String) else { return }
        let alert = NSAlert()
        alert.messageText = name + " · MCP 范围"
        alert.informativeText = """
        关闭访问时也能预设规则，保存不会开启访问。重新授权沿用已存规则。
        每行一条规则，后面的匹配优先。无范围规则时沿用整库权限。有范围规则时，未匹配笔记不可见，禁止新建和改名。只读库不能写入。
        read *（只读全部）
        hide 私人/（隐藏目录）
        write 项目/草案.md（允许修改，路径也可换成 id:笔记UUID）
        属性修改需另加 field mc_project 等规则。可选 mc_kind、mc_project、mc_source、mc_stage、mc_review。输入时省略括号说明。
        """
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 390, height: 162))
        scroll.hasVerticalScroller = true
        let text = NSTextView(frame: scroll.bounds)
        text.isRichText = false
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        text.string = host.mcpRules(for: id)
        scroll.documentView = text
        alert.accessoryView = scroll
        alert.addButton(withTitle: host.mcpAccess(for: id) == .off ? "保存规则" : "确认更新授权")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = text
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let rules = text.string
        run(failureTitle: "无法更新笔记范围") { try await self.host.setMCPRules(for: id, rules: rules) }
    }

    @objc private func changeMCPAccess(_ sender: NSMenuItem) {
        guard let (id, access) = sender.representedObject as? (String, MCPAccess) else { return }
        run(failureTitle: "无法更新 MCP 权限") {
            do { try await self.host.setMCPAccess(for: id, to: access) }
            catch let error as NSError where error.domain == "CANCELLED" { return }
        }
    }
    @objc private func copyMCPPath() { host.copyMCPConfigurationPath() }
    @objc private func disableMCP() { host.disableMCP(); rebuildMenu() }
    @objc private func quit() { host.stopWeb(); NSApp.terminate(nil) }
    @objc private func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }

    @objc private func toggleLogin() {
        do {
            switch loginItemDecision(for: SMAppService.mainApp.status) {
            case .unregister:
                try SMAppService.mainApp.unregister()
            case .register:
                try SMAppService.mainApp.register()
            case .openApprovalSettings:
                SMAppService.openSystemSettingsLoginItems()
            case .missingApplication:
                throw NSError(domain: "dev.memocard.service.login", code: 1, userInfo: [NSLocalizedDescriptionKey: "系统找不到已安装的 MemoCard 服务，请重新安装后再试。"])
            }
        } catch { NSAlert(error: error).runModal() }
        rebuildMenu()
    }
}

private extension MCPAccess {
    var title: String {
        switch self {
        case .off: return "关闭"
        case .readOnly: return "只读"
        case .readWrite: return "读写"
        }
    }
}
