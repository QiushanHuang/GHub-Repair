import AppKit
import Combine

#if FIXTURE
  let result = (try? quitHub()) ?? ("无法检查 G HUB 进程", false)
  print(result.0)
  exit(result.1 ? 0 : 1)
#else
  if CommandLine.arguments.dropFirst().first == "--mouse-session" {
    Worker.run()
    exit(0)
  }

  final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let model = Control()
    var window: NSWindow?
    var panel: RepairPanel?
    var statusItem: NSStatusItem?
    var closing = false
    var redrawQueued = false
    var lastStatus = ""
    var observe: AnyCancellable?
    var compact: Bool = UserDefaults.standard.bool(forKey: "iconOnly")
    var initialFrame: NSPoint?
    var menuSession = false

    func applicationDidFinishLaunching(_ notification: Notification) {
      let menu = NSMenu()
      let root = NSMenuItem()
      menu.addItem(root)
      let actions = NSMenu()
      actions.addItem(withTitle: "显示控制窗口", action: #selector(show), keyEquivalent: "0").target =
        self
      actions.addItem(
        withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
      actions.addItem(.separator())
      actions.addItem(
        withTitle: "退出 G HUB 修复", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"
      )
      root.submenu = actions
      NSApp.mainMenu = menu
      model.windowActive = { [weak self] in self?.window?.isKeyWindow == true }
      model.onExit = { NSApp.reply(toApplicationShouldTerminate: true) }
      model.onChange = { [weak self] in self?.syncStatus() }
      observe = model.objectWillChange.sink { [weak self] _ in self?.scheduleRender() }
      #if MOCK
        model.devices = DeviceStatus(
          mouse: "板载第 4 档  ·  1650 DPI", keyboard: "板载 M1  ·  保持原有按键", available: true,
          hasKeyboard: true)
        model.access = true
        model.activeProfile = 4
        model.liveDPI = 1650
        model.phase = .active
        model.filtered = 9
        if CommandLine.arguments.contains("idle") {
          model.phase = .idle
          model.hub = true
        }
        if CommandLine.arguments.contains("permission") {
          model.phase = .idle
          model.access = false
          model.hub = true
        }
        if CommandLine.arguments.contains("mapping") { model.tab = 1 }
        if CommandLine.arguments.contains("test") {
          model.tab = 2
          model.sample = Sample(raw: 19, blocked: 9, submitted: 10, received: 10)
        }
        if CommandLine.arguments.contains("dark") {
          NSApp.appearance = NSAppearance(named: .darkAqua)
        }
      #else
        model.launch()
      #endif
      show()
    }
    func scheduleRender() {
      guard !closing, panel != nil, !redrawQueued else { return }
      redrawQueued = true
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.redrawQueued = false
        if self.model.tab == 2 && self.model.phase == .active && self.model.windowActive()
          && !self.model.testing
        {
          self.model.test(true)
        }
        self.panel?.update()
      }
    }
    private func makeWindow() {
      let view = RepairPanel(model: model)
      let win = NSWindow(
        contentRect: view.bounds, styleMask: [.titled, .closable, .miniaturizable],
        backing: .buffered, defer: false)
      win.title = "G HUB 修复"
      win.titlebarAppearsTransparent = true
      win.isReleasedWhenClosed = false
      win.delegate = self
      win.contentView = view
      win.center()
      if let point = initialFrame,
        NSScreen.screens.contains(where: { $0.visibleFrame.contains(point) })
      {
        win.setFrameOrigin(point)
      }
      window = win
      panel = view
      view.putAway = { [weak self] in self?.collapse() }
    }
    private func syncStatus() {
      if model.engaged { menuSession = true }
      guard menuSession else { return }
      if statusItem == nil {
        let s = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        s.menu = menu
        statusItem = s
      }
      let status = model.status
      guard status != lastStatus else { return }
      lastStatus = status
      let symbol = model.phase == .active ? "computermouse.fill" : "computermouse"
      let statusLabel =
        model.phase == .active
        ? (model.dormant ? "待唤醒" : "已接管")
        : model.phase == .idle ? "未接管" : model.phase == .waiting ? "待连接" : "切换中"
      let b = statusItem?.button
      b?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "G HUB 修复")
      b?.imagePosition = compact ? .imageOnly : .imageLeading
      b?.font = NSFont.systemFont(ofSize: 12, weight: .medium)
      b?.title = compact ? "" : " " + statusLabel
      b?.toolTip = "G HUB 修复 · " + status
      b?.setAccessibilityLabel("G HUB 修复，" + status)
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
      menu.removeAllItems()
      menu.addItem(withTitle: "G HUB 修复 · " + model.status, action: nil, keyEquivalent: "")
      if model.phase == .active {
        menu.addItem(
          withTitle: "G502 X  ·  已拦截 \(model.filtered) 次", action: nil, keyEquivalent: "")
      }
      menu.addItem(.separator())
      menu.addItem(withTitle: "显示控制窗口", action: #selector(show), keyEquivalent: "").target = self
      if model.engaged {
        menu.addItem(withTitle: "停止接管", action: #selector(stop), keyEquivalent: "").target = self
      } else if model.phase == .idle && !model.needsPermission {
        menu.addItem(
          withTitle: model.hub ? "退出 G HUB 并接管" : "开始接管", action: #selector(resume),
          keyEquivalent: ""
        ).target = self
      }
      if model.phase == .idle && model.hub {
        menu.addItem(withTitle: "仅退出 G HUB", action: #selector(quitOnly), keyEquivalent: "")
          .target = self
      }
      let guardMenu = NSMenu()
      for level in GuardLevel.allCases {
        let item = guardMenu.addItem(
          withTitle: "\(level.name)   \(level.rawValue) ms", action: #selector(selectLevel(_:)),
          keyEquivalent: "")
        item.target = self
        item.state = model.level == level ? .on : .off
        item.tag = level.rawValue
      }
      let sub = menu.addItem(withTitle: "防连击", action: nil, keyEquivalent: "")
      sub.submenu = guardMenu
      let label = menu.addItem(
        withTitle: "显示状态文字", action: #selector(toggleText), keyEquivalent: "")
      label.target = self
      label.state = compact ? .off : .on
      menu.addItem(.separator())
      menu.addItem(withTitle: "退出 G HUB 修复", action: #selector(quitApp), keyEquivalent: "").target =
        self
    }
    @objc func selectLevel(_ item: NSMenuItem) {
      if let l = GuardLevel(rawValue: item.tag) { model.level = l }
    }
    @objc func toggleText() {
      compact.toggle()
      UserDefaults.standard.set(compact, forKey: "iconOnly")
      lastStatus = ""
      syncStatus()
    }
    @objc func quitApp() { NSApp.terminate(nil) }
    @objc func stop() { model.stop() }
    @objc func resume() { if !CGPreflightPostEventAccess() { show() } else { model.start() } }
    @objc func quitOnly() { model.quitOnly() }
    @objc func show() {
      #if MOCK
        if window == nil { makeWindow() }
        window?.orderBack(nil)
      #else
        NSApp.setActivationPolicy(.regular)
        if window == nil { makeWindow() }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        model.refresh()
      #endif
    }
    func applicationDidBecomeActive(_ notification: Notification) {
      #if !MOCK
        model.checkAccess()
      #endif
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool)
      -> Bool
    {
      show()
      return true
    }
    func windowDidResignKey(_ notification: Notification) {
      if model.testing {
        model.test(false)
        model.tab = 0
      }
    }
    private func collapse() {
      guard menuSession, let old = window else { return }
      model.test(false)
      if model.tab == 2 { model.tab = 0 }
      initialFrame = old.frame.origin
      old.orderOut(nil)
      old.delegate = nil
      window = nil
      panel = nil
      NSApp.setActivationPolicy(.accessory)
      DispatchQueue.main.async { old.close() }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
      if menuSession { collapse() } else { NSApp.terminate(nil) }
      return false
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
      if model.canClose { return .terminateNow }
      if !closing {
        closing = true
        DispatchQueue.main.async { self.model.exitGracefully() }
      }
      return .terminateLater
    }
  }
  let app = NSApplication.shared
  let delegate = Delegate()
  #if MOCK
    app.setActivationPolicy(.accessory)
  #else
    app.setActivationPolicy(.regular)
  #endif
  app.delegate = delegate
  app.run()
#endif
