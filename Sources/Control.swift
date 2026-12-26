import AppKit
import Combine

enum Phase: String {
  case idle = "板载待机"
  case stoppingHub = "正在退出 G HUB"
  case starting = "正在连接鼠标"
  case active = "接管中"
  case restoring = "正在恢复板载模式"
  case waiting = "等待鼠标连接"
}
struct Sample {
  var raw = 0, blocked = 0, submitted = 0, received = 0, other = 0
}
final class Control: ObservableObject {
  @Published var phase: Phase = .idle { didSet { onChange?() } }
  @Published var hub = false { didSet { if hub != oldValue { onChange?() } } }
  @Published var access = CGPreflightPostEventAccess()
  @Published var devices = DeviceStatus()
  @Published var scanning = false
  @Published var notice: String?
  @Published var warning = false
  @Published var needsPermission = false
  @Published var level =
    GuardLevel(rawValue: UserDefaults.standard.integer(forKey: "guardMS")) ?? .fast
  {
    didSet { UserDefaults.standard.set(level.rawValue, forKey: "guardMS") }
  }
  @Published var backup: SideKey? = SideKey.backups.first {
    $0.rawValue == UserDefaults.standard.integer(forKey: "backupKey")
  }
  {
    didSet { UserDefaults.standard.set(backup?.rawValue ?? 0, forKey: "backupKey") }
  }
  @Published var photos = UserDefaults.standard.object(forKey: "enablePhotos") as? Bool ?? true {
    didSet { UserDefaults.standard.set(photos, forKey: "enablePhotos") }
  }
  @Published var sample = Sample()
  @Published var testing = false
  @Published var tab = 0
  @Published var lastKey = "等待按键"
  @Published var liveDPI = 0
  @Published var dormant = false { didSet { if dormant != oldValue { onChange?() } } }
  @Published var activeProfile = 0
  @Published var filtered = 0
  var onChange: (() -> Void)?
  var onExit: (() -> Void)?
  var windowActive: () -> Bool = { false }
  private var worker: Process?
  private var pipe: Pipe?
  private var quitAfter = false
  private var retry: Timer?
  private var retryIndex = 0
  private var resuming = false
  private var failure: String?
  private var offline = false
  private var handoff = false
  private var restored = false
  private var gate = ButtonGate()
  private var tilt: Timer?
  private var tiltTarget: pid_t?
  private let output = Output()
  private var observers = [NSObjectProtocol]()
  private var monitor: Any?
  private var grantTimeout: Timer?
  private var appObservation: NSKeyValueObservation?
  private var channel: Messages?
  private var registeredApplicationsChanged = false
  private var scanID = 0
  private var lastClock: Double = 0
  var engaged: Bool { phase == .active || phase == .waiting }
  var canClose: Bool { phase == .idle && worker == nil }
  var status: String {
    if phase == .idle {
      if needsPermission { return "等待授权" }
      if warning { return "需要检查" }
      return "未接管鼠标"
    }
    if phase == .active { return dormant ? "等待鼠标唤醒" : "已接管鼠标" }
    return phase.rawValue
  }
  func launch() {
    refresh()
    let center = NSWorkspace.shared.notificationCenter
    appObservation = NSWorkspace.shared.observe(\.runningApplications, options: []) {
      [weak self] _, _ in
      // Application launch is infrequent. Coalesce KVO bursts, also for agents.
      DispatchQueue.main.async { self?.workspaceChanged() }
    }
    for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification]
    {
      observers.append(
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
          guard let self, self.engaged || self.phase == .starting else { return }
          self.stop()
          self.resuming = true
        })
    }
    for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
      observers.append(
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
          DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { self?.wake() }
        })
    }
    // Local, test-window-only count. Do not read pasteboard or global keystrokes.
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
      guard let self, self.testing, self.windowActive(), [8, 9].contains(event.keyCode),
        event.modifierFlags.contains(.command)
      else { return event }
      if event.type == .keyDown {
        if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == Output.tag
          || event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid())
        {
          self.sample.received += 1
          self.lastKey = event.keyCode == 9 ? "收到 ⌘V" : "收到 ⌘C"
        } else {
          self.sample.other += 1
          self.lastKey = "检测到其他来源的快捷键"
        }
      }
      return nil
    }
  }
  private func workspaceChanged() {
    guard !registeredApplicationsChanged else { return }
    registeredApplicationsChanged = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.registeredApplicationsChanged = false
      let active = visibleHubProcess()
      if active == self.hub { return }
      self.hub = active
      if active && (self.engaged || self.phase == .starting) {
        self.handBack()
      } else if self.phase == .idle {
        self.refresh()
      }
    }
  }
  private func wake() {
    guard resuming else { return }
    if phase == .restoring {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.wake() }
      return
    }
    resuming = false
    if phase == .idle && !visibleHubProcess() { beginWorker() }
  }
  func note(_ text: String?, bad: Bool = false) {
    notice = text
    warning = bad
  }
  func checkAccess() {
    let allowed = CGPreflightPostEventAccess()
    if access != allowed { access = allowed }
    if allowed && needsPermission {
      needsPermission = false
      grantTimeout?.invalidate()
      guard !quitAfter else { return }
      note("已授权，正在开始接管。")
      DispatchQueue.main.async { [weak self] in self?.start() }
    }
    if !allowed && phase == .active {
      failure = "辅助功能权限已关闭，接管已停止。"
      stop()
    }
  }
  func showPermission() {
    if CGPreflightPostEventAccess() {
      checkAccess()
      return
    }
    needsPermission = true
    note(nil)
    grantTimeout?.invalidate()
    let end = ProcessInfo.processInfo.systemUptime + 90
    grantTimeout = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] t in
      guard let self, self.needsPermission else {
        t.invalidate()
        return
      }
      self.checkAccess()
      if self.needsPermission && ProcessInfo.processInfo.systemUptime >= end {
        self.cancelGrant()
        self.note("授权等待已结束。若已开启权限，请重新打开修复软件。", bad: true)
      }
    }
    _ = CGRequestPostEventAccess()
    checkAccess()
    if !access,
      let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    {
      NSWorkspace.shared.open(url)
    }
  }
  func cancelGrant() {
    needsPermission = false
    grantTimeout?.invalidate()
    grantTimeout = nil
  }
  func refresh() {
    checkAccess()
    if phase == .waiting {
      retryIndex = 0
      beginWorker()
      return
    }
    guard phase == .idle || phase == .active, !scanning else { return }
    let initialPhase = phase
    scanID += 1
    let token = scanID
    scanning = true
    DispatchQueue.global(qos: .utility).async {
      let h = hubBusy()
      let info = DeviceStatus.scan()
      DispatchQueue.main.async {
        guard token == self.scanID else { return }
        self.scanning = false
        guard self.phase == initialPhase else { return }
        self.devices = info
        self.hub = h || visibleHubProcess()
        if self.phase == .active {
          if self.hub {
            self.handBack()
          } else if info.mouseMode == 1 {
            self.failure = "鼠标已切换回板载档位，请重新接管。"
            self.stop()
          } else {
            self.dormant = !info.available
          }
        }
      }
    }
  }
  func start() {
    guard phase == .idle else { return }
    checkAccess()
    guard access else {
      showPermission()
      return
    }
    retryIndex = 0
    filtered = 0
    resetStats()
    if hub || visibleHubProcess() {
      quitOnly(takeOver: true)
    } else {
      hub = false
      beginWorker()
    }
  }
  func quitOnly(takeOver: Bool = false) {
    guard phase == .idle else { return }
    cancelGrant()
    phase = .stoppingHub
    note(nil)
    DispatchQueue.global(qos: .userInitiated).async {
      let result = (try? quitHub()) ?? ("无法检查 G HUB 进程。", false)
      let stillRunning = hubBusy()
      DispatchQueue.main.async {
        self.hub = stillRunning || visibleHubProcess()
        self.phase = .idle
        if self.quitAfter {
          self.onExit?()
          return
        }
        if takeOver && result.1 && !self.hub {
          self.beginWorker()
        } else {
          self.note(result.0, bad: !result.1)
          self.refresh()
        }
      }
    }
  }
  private func beginWorker() {
    retry?.invalidate()
    guard worker == nil, !quitAfter else { return }
    resuming = false
    guard CGPreflightPostEventAccess(), !visibleHubProcess() else {
      phase = .idle
      refresh()
      note("接管未启动，请检查权限和 G HUB 状态。", bad: true)
      return
    }
    handoff = false
    failure = nil
    offline = false
    restored = false
    scanID += 1
    scanning = false
    dormant = false
    activeProfile = 0
    note(nil)
    phase = .starting
    gate = ButtonGate()
    let child = Process()
    let input = Pipe()
    let lines = Pipe()
    child.executableURL = Bundle.main.executableURL
    child.arguments = ["--mouse-session"]
    child.standardInput = input
    child.standardOutput = lines
    do { try child.run() } catch {
      phase = .idle
      note("无法启动接管进程。", bad: true)
      return
    }
    worker = child
    pipe = input
    channel = Messages(
      file: lines.fileHandleForReading,
      onLine: { [weak self, weak child] line in
        guard let self, let child, self.worker === child else { return }
        self.receive(line)
      },
      finished: { [weak self, weak child] in
        guard let self, let child, self.worker === child else { return }
        self.finished()
      })
  }
  private func receive(_ text: String) {
    let words = text.split(separator: " ")
    switch words.first {
    case "active":
      guard phase == .starting, words.count == 3 else { return }
      if visibleHubProcess() {
        handBack()
        return
      }
      liveDPI = Int(words[2]) ?? 0
      activeProfile = Int(words[1]) ?? 0
      retryIndex = 0
      hub = false
      phase = .active
      lastClock = 0
    case "pause":
      if phase == .active {
        stopTilt()
        gate = ButtonGate()
        phase = .starting
      }
    case "buttons":
      guard phase == .active, words.count == 3, let t = Double(words[1]), let v = UInt16(words[2])
      else { return }
      handle(v, time: t)
    case "restored":
      restored = true
      if words.count >= 2 { activeProfile = Int(words[1]) ?? 0 }
    case "offline": offline = true
    case "handoff": handoff = true
    case "error": failure = String(text.dropFirst(6))
    default: break
    }
  }
  private func finished() {
    channel = nil
    pipe = nil
    worker = nil
    stopTilt()
    if quitAfter {
      onExit?()
      return
    }
    let requested = phase == .restoring
    let wasTesting = testing
    phase = .idle
    if handoff || visibleHubProcess() {
      note("G HUB 已启动，接管已停止。")
    } else if let error = failure {
      note(error, bad: true)
    } else if offline && !requested {
      phase = .waiting
      if retryIndex >= 4 {
        phase = .idle
        note("没有找到鼠标。请唤醒 G502 X 或重新连接接收器，再开始接管。", bad: true)
        refresh()
        return
      }
      let delay = [1.5, 3, 8, 20][retryIndex]
      retryIndex += 1
      retry = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
        guard let self, self.phase == .waiting else { return }
        self.beginWorker()
      }
      return
    } else if restored {
      note(activeProfile > 0 ? "已恢复板载第 \(activeProfile) 档。" : "已恢复板载模式。")
    } else if requested && offline {
      note("鼠标已断开，重新连接后请检查档位。", bad: true)
    } else {
      note("未确认板载状态。请重新开关鼠标并刷新。", bad: true)
    }
    if wasTesting { testing = false }
    refresh()
  }
  private func handBack() {
    handoff = true
    stop()
    note("G HUB 已启动，接管已停止。")
  }
  func stop() {
    resuming = false
    retry?.invalidate()
    stopTilt()
    testing = false
    if worker != nil {
      phase = .restoring
      try? pipe?.fileHandleForWriting.close()
      pipe = nil
    } else if phase == .waiting {
      phase = .idle
      refresh()
    }
  }
  func exitGracefully() {
    quitAfter = true
    stop()
    if worker == nil && phase != .stoppingHub { onExit?() }
  }
  func resetStats() {
    sample = Sample()
    lastKey = "等待按键"
  }
  func test(_ value: Bool) {
    testing = value
    if value { resetStats() }
    stopTilt()
  }
  private func stopTilt() {
    tilt?.invalidate()
    tilt = nil
    tiltTarget = nil
  }
  private func handle(_ bits: UInt16, time: Double) {
    if dormant { dormant = false }
    let actions = gate.update(bits, at: time * 1000, level: level, backup: backup)
    let now = ProcessInfo.processInfo.systemUptime
    if bits & (SideKey.left.bit | SideKey.right.bit) == 0 { stopTilt() }
    guard now - time < 0.35, time >= lastClock, !actions.isEmpty else { return }
    lastClock = time
    guard let front = NSWorkspace.shared.frontmostApplication else { return }
    if front.bundleIdentifier?.hasPrefix("com.logi.ghub") == true && isHub(front) {
      handBack()
      return
    }
    let isPhoto = photos && front.bundleIdentifier == "com.apple.Photos"
    let inTest = testing && windowActive()
    for hit in actions {
      let action = hit.key.action(photos: isPhoto, backup: backup)
      let clipboard = action == .paste || action == .copy
      if inTest && clipboard { sample.raw += 1 }
      if hit.blocked {
        filtered += 1
        if inTest && clipboard {
          sample.blocked += 1
          lastKey = "已过滤 \(hit.key.label) 连击"
        }
        continue
      }
      if inTest && !clipboard {
        lastKey = "\(hit.key.label)  ·  \(action.rawValue)"
        continue
      }
      guard !testing || inTest else { continue }
      if inTest { sample.submitted += 1 }
      guard output.send(action) else {
        failure = "指令发送不可用，请检查辅助功能权限。"
        stop()
        return
      }
      if action == .left || action == .right {
        stopTilt()
        tiltTarget = front.processIdentifier
        let startTime = now
        let timer = Timer(timeInterval: 0.065, repeats: true) { [weak self] timer in
          guard let self, self.phase == .active, self.gate.held & hit.key.bit != 0,
            self.tiltTarget == NSWorkspace.shared.frontmostApplication?.processIdentifier,
            ProcessInfo.processInfo.systemUptime - startTime < 6
          else {
            timer.invalidate()
            return
          }
          _ = self.output.send(action)
        }
        timer.fireDate = Date().addingTimeInterval(0.30)
        RunLoop.main.add(timer, forMode: .common)
        tilt = timer
      }
    }
  }
}
