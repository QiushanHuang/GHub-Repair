import AppKit
import Darwin
import Foundation

@main struct WindowCycles {
  static func bytes() -> Double {
    var stats = rusage_info_v6()
    _ = withUnsafeMutablePointer(to: &stats) { ptr in
      ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
        proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0)
      }
    }
    return Double(stats.ri_phys_footprint) / 1_048_576
  }
  static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let model = Control()
    model.devices = DeviceStatus(
      mouse: "板载第 4 档  ·  1650 DPI", keyboard: "板载 M1", available: true, hasKeyboard: true)
    model.access = true
    model.phase = .active
    model.liveDPI = 1650
    model.activeProfile = 4
    var released = 0
    print("cycle,MiB,released")
    for i in 1...100 {
      weak var observed: RepairPanel?
      autoreleasepool {
        let panel = RepairPanel(model: model)
        observed = panel
        let window = NSWindow(
          contentRect: panel.bounds, styleMask: [.titled, .closable], backing: .buffered,
          defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = panel
        window.appearance = NSAppearance(named: i.isMultiple(of: 2) ? .aqua : .darkAqua)
        for tab in [0, 1, 2] {
          model.tab = tab
          panel.update()
          window.layoutIfNeeded()
          guard let bitmap = panel.bitmapImageRepForCachingDisplay(in: panel.bounds) else {
            fatalError("render")
          }
          panel.cacheDisplay(in: panel.bounds, to: bitmap)
        }
        window.close()
      }
      RunLoop.main.run(until: Date().addingTimeInterval(0.015))
      if observed == nil { released += 1 }
      if i == 1 || i % 10 == 0 {
        print("\(i),\(bytes()),\(released)")
        fflush(stdout)
      }
    }
    if released != 100 { exit(2) }
  }
}
