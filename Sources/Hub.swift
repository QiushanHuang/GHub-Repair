import AppKit

#if FIXTURE
  let root = CommandLine.arguments[1] + "/"
#else
  let root = "/Applications/lghub.app/Contents/MacOS/"
#endif
let targets = Set(
  [
    "lghub_system_tray", "lghub_agent.app/Contents/MacOS/lghub_agent",
    "lghub_ui.app/Contents/MacOS/lghub_ui",
  ].map { root + $0 })
func path(_ pid: pid_t) -> String {
  var buf = [CChar](repeating: 0, count: 4096)
  guard proc_pidpath(pid, &buf, 4096) > 0 else { return "" }
  return String(cString: buf)
}
func running() throws -> [pid_t] {
  let kind = UInt32(PROC_UID_ONLY)
  let bytes = proc_listpids(kind, getuid(), nil, 0)
  guard bytes > 0 else { throw CocoaError(.fileReadUnknown) }
  var ids = [pid_t](repeating: 0, count: Int(bytes) / 4 + 512)
  let capacity = Int32(ids.count * 4)
  let n = proc_listpids(kind, getuid(), &ids, capacity)
  guard n > 0, n < capacity, ids.contains(getpid()), !path(getpid()).isEmpty else {
    throw CocoaError(.fileReadUnknown)
  }
  return ids.prefix(Int(n) / 4).filter { $0 > 1 && targets.contains(path($0)) }
}
func quitHub() throws -> (String, Bool) {
  let first = try running()
  if first.isEmpty { return ("G HUB 已处于退出状态", true) }
  for pid in first {
    if targets.contains(path(pid)) { NSRunningApplication(processIdentifier: pid)?.terminate() }
  }
  for step in 1...24 {
    Thread.sleep(forTimeInterval: 0.25)
    let ids = try running()
    if ids.isEmpty {
      Thread.sleep(forTimeInterval: 1)
      if try running().isEmpty { return ("已退出 G HUB", true) }
    }
    if step == 6 || step == 14 {
      for pid in ids where targets.contains(path(pid)) { kill(pid, SIGTERM) }
    }
  }
  return try running().isEmpty ? ("已退出 G HUB", true) : ("G HUB 仍在运行，请在活动监视器中检查", false)
}

func hubBusy() -> Bool { (try? running().isEmpty) != true }
func isHub(_ app: NSRunningApplication?) -> Bool {
  guard let app else { return false }
  return targets.contains(app.executableURL?.path ?? "")
    || targets.contains(path(app.processIdentifier))
}

// AppKit's regular launch/termination notifications omit background-only apps.
// Use the observable list, and match only the three installed executable paths.
func visibleHubProcess() -> Bool {
  ["com.logi.ghub", "com.logi.ghub.agent", "com.logi.ghub.ui"].contains { id in
    NSRunningApplication.runningApplications(withBundleIdentifier: id).contains {
      !$0.isTerminated && isHub($0)
    }
  }
}
