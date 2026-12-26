import AppKit

// Fixed-size preferences window. Native controls handle keyboard and accessibility.
// Sections are built on demand and released with the window when it is put away.
final class Surface: NSView {
  override var isFlipped: Bool { true }
  var tint: NSColor? { didSet { needsDisplay = true } }
  var radius: CGFloat = 14
  override func draw(_ dirtyRect: NSRect) {
    let shape = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
    NSColor.controlBackgroundColor.setFill()
    shape.fill()
    (tint ?? .clear).withAlphaComponent(tint == nil ? 0 : 0.075).setFill()
    shape.fill()
    NSColor.labelColor.withAlphaComponent(
      NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.56 : 0.14
    ).setStroke()
    shape.stroke()
  }
}
extension NSView {
  @discardableResult fileprivate func place<T: NSView>(
    _ item: T, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat
  ) -> T {
    item.frame = NSRect(x: x, y: y, width: width, height: height)
    addSubview(item)
    return item
  }
  @discardableResult fileprivate func label(
    _ title: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ size: CGFloat = 13,
    _ weight: NSFont.Weight = .regular, _ color: NSColor = .labelColor
  ) -> NSTextField {
    let l = NSTextField(labelWithString: title)
    l.font = .systemFont(ofSize: size, weight: weight)
    l.textColor =
      color == .secondaryLabelColor ? NSColor.labelColor.withAlphaComponent(0.72) : color
    l.lineBreakMode = .byTruncatingTail
    return place(l, x, y, width, ceil(size * 1.6))
  }
  @discardableResult fileprivate func note(
    _ title: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat
  ) -> NSTextField {
    let l = NSTextField(wrappingLabelWithString: title)
    l.font = .systemFont(ofSize: 12)
    l.textColor = NSColor.labelColor.withAlphaComponent(0.72)
    l.maximumNumberOfLines = 2
    return place(l, x, y, width, 37)
  }
  @discardableResult fileprivate func symbol(
    _ name: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ size: CGFloat = 16
  ) -> NSImageView {
    let icon = NSImageView()
    icon.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
    icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
    icon.contentTintColor = .secondaryLabelColor
    return place(icon, x, y, w, w)
  }
  fileprivate func separator(_ y: CGFloat) {
    let b = NSBox()
    b.boxType = .separator
    place(b, 18, y, bounds.width - 36, 1)
  }
}

final class RepairPanel: NSView {
  override var isFlipped: Bool { true }
  private let m: Control
  private let hero = Surface()
  private let bodyCard = Surface()
  private var headline: NSTextField!, device: NSTextField!, hub: NSTextField!,
    keyboard: NSTextField!
  private var hint: NSTextField!, mark: NSImageView!, action: NSButton!, quitHub: NSButton!
  private var tabs: NSSegmentedControl!, hideButton: NSButton!, refresh: NSButton!
  private var sensitivity: NSSegmentedControl?, backup: NSPopUpButton?, profile: NSSwitch?
  private var levelHint: NSTextField?, backupHint: NSTextField?, total: NSTextField?
  private var rows = [(SideKey, NSTextField, NSTextField)]()
  private var testTitle: NSTextField?, testHint: NSTextField?
  private var counters = [NSTextField]()
  private var currentTab = -1
  private var lastPhaseIdentity = ""
  var putAway: (() -> Void)?
  init(model: Control) {
    m = model
    super.init(frame: NSRect(x: 0, y: 0, width: 514, height: 450))
    place(hero, 20, 8, 474, 119)
    mark = hero.symbol("checkmark.circle.fill", 15, 14, 44, 34)
    headline = hero.label("", 68, 13, 245, 21, .semibold)
    device = hero.label("", 69, 45, 239, 12, .regular, .secondaryLabelColor)
    action = hero.place(button("", #selector(primary)), 290, 19, 169, 40)
    action.controlSize = .large
    hero.separator(74)
    hub = hero.label("", 18, 87, 115, 12, .medium)
    quitHub = hero.place(button("仅退出 G HUB", #selector(onlyQuit)), 108, 80, 115, 31)
    quitHub.controlSize = .small
    quitHub.toolTip = "关闭罗技主窗口、托盘和 Agent，保留更新服务"
    hero.symbol("keyboard", 231, 84, 21, 13)
    keyboard = hero.label("", 257, 87, 162, 12, .regular, .secondaryLabelColor)
    refresh = hero.place(button("", #selector(refreshDevices)), 426, 80, 34, 31)
    refresh.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
    refresh.isBordered = false
    refresh.setAccessibilityLabel("刷新设备和权限")
    refresh.toolTip = "刷新鼠标、键盘与权限状态"
    tabs = place(
      segments(["防连击", "按键分配", "按键测试"], name: "页面", action: #selector(changeTab)), 19, 141, 476, 32)
    place(bodyCard, 20, 188, 474, 204)
    hint = note("", 23, 407, 343)
    hideButton = place(button("收起到菜单栏", #selector(hide)), 365, 401, 132, 33)
    hideButton.toolTip = "保持鼠标接管，关闭控制窗口"
    update()
  }
  required init?(coder: NSCoder) { fatalError("Programmatic view") }
  private func button(_ name: String, _ selector: Selector) -> NSButton {
    let b = NSButton(title: name, target: self, action: selector)
    b.bezelStyle = .rounded
    return b
  }
  private func segments(_ items: [String], name: String, action: Selector) -> NSSegmentedControl {
    let bar = NSSegmentedControl(
      labels: items, trackingMode: .selectOne, target: self, action: action)
    bar.segmentDistribution = .fillEqually
    bar.segmentStyle = .rounded
    bar.setAccessibilityLabel(name)
    return bar
  }
  private func buildTab() {
    for v in bodyCard.subviews { v.removeFromSuperview() }
    rows.removeAll()
    counters.removeAll()
    sensitivity = nil
    backup = nil
    profile = nil
    total = nil
    levelHint = nil
    backupHint = nil
    testTitle = nil
    testHint = nil
    currentTab = m.tab
    tabs.selectedSegment = m.tab
    switch m.tab {
    case 1:
      bodyCard.label("在「照片」中使用专用按键", 18, 14, 286, 13, .semibold)
      let sw = bodyCard.place(NSSwitch(), 407, 8, 48, 29)
      sw.setAccessibilityLabel("在照片中使用专用按键")
      sw.target = self
      sw.action = #selector(switchPhotos)
      profile = sw
      bodyCard.separator(44)
      for (x, title) in [(18, "按键"), (96, "常用"), (292, "照片")] {
        bodyCard.label(title, CGFloat(x), 52, 125, 11, .medium, .secondaryLabelColor)
      }
      for (index, key) in [SideKey.g11, .g10, .g9, .g6, .g5, .g4].enumerated() {
        let y = CGFloat(73 + index * 21)
        let keyLabel = bodyCard.label(key.label, 18, y, 68, 12, .semibold)
        keyLabel.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        rows.append((key, bodyCard.label("", 96, y, 183, 12), bodyCard.label("", 292, y, 160, 12)))
      }
    case 2:
      testTitle = bodyCard.label("", 18, 16, 345, 14, .semibold)
      bodyCard.place(button("清零", #selector(clearTest)), 381, 9, 79, 31)
      for (i, title) in ["按下信号", "已拦截", "已发出", "窗口收到"].enumerated() {
        let x = CGFloat(14 + i * 112)
        let number = bodyCard.label("0", x, 55, 104, 27, .semibold)
        number.textColor = [NSColor.labelColor, .systemOrange, .systemBlue, .systemGreen][i]
        number.font = .monospacedDigitSystemFont(ofSize: 27, weight: .semibold)
        number.alignment = .center
        number.setAccessibilityLabel(title)
        counters.append(number)
        bodyCard.label(title, x, 95, 104, 12, .regular, .secondaryLabelColor).alignment = .center
      }
      bodyCard.separator(128)
      testHint = bodyCard.note("", 18, 145, 438)
    default:
      bodyCard.label("G11 粘贴  ·  G10 复制", 18, 15, 250, 14, .semibold)
      total = bodyCard.label("", 263, 16, 191, 12, .medium, .secondaryLabelColor)
      total?.alignment = .right
      let labels = GuardLevel.allCases.map { "\($0.name)  \($0.rawValue) ms" }
      sensitivity = bodyCard.place(
        segments(labels, name: "松开后防连击间隔", action: #selector(changeLevel)), 16, 43, 442, 31)
      levelHint = bodyCard.note("", 18, 83, 438)
      bodyCard.separator(114)
      bodyCard.label("备用粘贴键", 18, 132, 177, 13, .semibold)
      let popup = bodyCard.place(NSPopUpButton(frame: .zero, pullsDown: false), 240, 122, 220, 33)
      popup.addItems(
        withTitles: ["关闭"]
          + SideKey.backups.map {
            "\($0.label)   ·   原为\($0.action(photos:false,backup:nil).rawValue)"
          })
      popup.target = self
      popup.action = #selector(changeBackup)
      popup.setAccessibilityLabel("备用粘贴键")
      backup = popup
      backupHint = bodyCard.note("", 18, 164, 438)
    }
    window?.recalculateKeyViewLoop()
  }
  func update() {
    if m.tab != currentTab { buildTab() }
    let active = m.phase == .active
    let waiting = m.phase == .waiting
    let busy = m.phase != .idle && !m.engaged
    let identity =
      "\(m.status)/\(m.hub)/\(m.access)/\(m.scanning)/\(m.devices.mouse)/\(m.devices.keyboard)/\(m.liveDPI)/\(m.needsPermission)"
    if lastPhaseIdentity != identity {
      lastPhaseIdentity = identity
      headline.stringValue = m.status
      let color: NSColor =
        m.dormant && active
        ? .systemOrange
        : active
          ? .systemGreen
          : ((m.warning || waiting || m.needsPermission) ? .systemOrange : .systemBlue)
      hero.tint = color
      mark.image = NSImage(
        systemSymbolName: m.dormant && active
          ? "moon.fill"
          : active
            ? "checkmark.circle.fill"
            : (waiting
              ? "antenna.radiowaves.left.and.right.slash"
              : (m.warning
                ? "exclamationmark.triangle.fill"
                : (m.needsPermission ? "lock.shield" : "computermouse"))),
        accessibilityDescription: nil)
      mark.contentTintColor = color
      let detail =
        active && m.dormant
        ? "休眠或未连接"
        : active
          ? "\(m.liveDPI) DPI"
          : (waiting
            ? "等待唤醒"
            : m.devices.mouse.replacingOccurrences(of: "板载第 ", with: "档 ").replacingOccurrences(
              of: " 档 ", with: " "))
      device.stringValue = active ? "G502 X LIGHTSPEED  ·  " + detail : "G502 X  ·  " + detail
      if m.scanning && !m.devices.available { device.stringValue = "正在检查 LIGHTSPEED 接收器" }
      action.isEnabled = !busy
      action.title =
        busy
        ? "请稍候…"
        : m.engaged
          ? "停止接管"
          : m.needsPermission
            ? "取消等待" : !m.access ? (m.hub ? "授权、退出并接管" : "授权并接管") : m.hub ? "退出 G HUB 并接管" : "开始接管"
      action.bezelColor = busy || m.engaged || m.needsPermission ? nil : .systemBlue
      action.toolTip = m.engaged ? "停止发送快捷键并恢复原板载档位" : "只接管 G502 X 的侧键和滚轮拨动，保留板载配置"
      hub.stringValue = m.hub ? "G HUB 运行中" : "G HUB 已退出"
      quitHub.isHidden = !m.hub || busy
      keyboard.stringValue =
        "G913  ·  " + (m.devices.keyboard.components(separatedBy: "  ·").first ?? "")
      keyboard.toolTip = "键盘继续使用原有板载配置，不改写 G 键"
      refresh.isEnabled = !m.scanning && !busy
      hideButton.isHidden = !m.engaged
    }
    let notice = footer()
    if notice != hint.stringValue { hint.stringValue = notice }
    hint.frame.size.width = m.engaged ? 337 : 467
    hint.textColor = m.warning ? .labelColor : NSColor.labelColor.withAlphaComponent(0.72)
    switch currentTab {
    case 1:
      profile?.state = m.photos ? .on : .off
      for (key, defaultText, photoText) in rows {
        defaultText.stringValue = key.action(photos: false, backup: m.backup).display
        photoText.stringValue =
          m.photos ? key.action(photos: true, backup: m.backup).display : "同常用"
      }
    case 2:
      testTitle?.stringValue = active ? m.lastKey : "开始接管后即可测试"
      for (label, value) in zip(
        counters, [m.sample.raw, m.sample.blocked, m.sample.submitted, m.sample.received])
      where label.stringValue != String(value) { label.stringValue = String(value) }
      testHint?.stringValue =
        m.sample.other > 0
        ? "另有 \(m.sample.other) 次来自其他来源的复制或粘贴。请只用鼠标重试。"
        : "在这里轻点 G11 或 G10。按几次，窗口就应收到几次。\n测试时不会读写剪贴板，离开窗口即结束测试。"
    default:
      let index = GuardLevel.allCases.firstIndex(of: m.level) ?? 0
      if sensitivity?.selectedSegment != index { sensitivity?.selectedSegment = index }
      let n = m.backup.flatMap { SideKey.backups.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
      if backup?.indexOfSelectedItem != n { backup?.selectItem(at: n) }
      total?.stringValue = m.engaged ? "本次已拦截 \(m.filtered) 次" : "首次按下立即响应"
      levelHint?.stringValue =
        m.level == .fast
        ? "适合快速连按。松开稳定 80 毫秒后可再次触发。"
        : m.level == .strong ? "适合长按时反复触发的情况，也会拦截快速连按。" : "过滤松开后 180 毫秒内的重复信号，复制和粘贴分别计时。"
      backupHint?.stringValue =
        m.backup.map { "接管时 \($0.label) 也会粘贴，关闭此项即可恢复原功能。" } ?? "G11 偶尔没反应时，可指定另一个键来粘贴。"
    }
  }
  private func footer() -> String {
    if let notice = m.notice { return notice }
    if m.needsPermission { return "在「辅助功能」中允许 G HUB 修复。授权后将自动接管。" }
    if m.dormant && m.phase == .active { return "移动鼠标后点刷新，或按一下侧键确认连接。" }
    if m.phase == .waiting { return "请移动鼠标或接回接收器，连接后会继续接管。" }
    if m.tab == 2 && m.testing { return "仅统计本窗口收到的快捷键。" }
    if m.tab == 1 { return "左右拨动滚轮可横向滚动。主键、右键和中键不变。" }
    if m.engaged { return "停止接管后恢复板载第 \(m.activeProfile) 档。" }
    if !m.access { return "辅助功能权限用于发送快捷键。仅退出 G HUB 无需授权。" }
    return "接管期间使用软件按键，保留鼠标和键盘的板载配置。"
  }
  @objc private func primary() {
    if m.engaged { m.stop() } else if m.needsPermission { m.cancelGrant() } else { m.start() }
  }
  @objc private func onlyQuit() { m.quitOnly() }
  @objc private func hide() { putAway?() }
  @objc private func changeTab() {
    m.tab = tabs.selectedSegment
    m.test(m.tab == 2 && m.phase == .active)
    update()
  }
  @objc private func changeLevel() {
    if let n = sensitivity?.selectedSegment, GuardLevel.allCases.indices.contains(n) {
      m.level = GuardLevel.allCases[n]
    }
  }
  @objc private func changeBackup() {
    if let n = backup?.indexOfSelectedItem { m.backup = n > 0 ? SideKey.backups[n - 1] : nil }
  }
  @objc private func clearTest() { m.resetStats() }
  @objc private func switchPhotos() { m.photos = profile?.state == .on }
  @objc private func refreshDevices() { m.refresh() }
}
