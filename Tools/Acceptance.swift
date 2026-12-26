import AppKit
import IOKit.hid

// Standalone measurement. Records no clipboard data and no global keyboard events.
// Only within this empty test window: count paste/copy chords; observe G10/G11
// hardware edges. Use a second receiver client so results are independent of UI counts.
@main struct Acceptance {
  static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let receiver = Receiver()
    guard receiver.open() else {
      print("Unavailable")
      return
    }
    defer { receiver.close() }
    let mouse = receiver.devices.first(where: { receiver.name($0) == supportedMouse })
    let index = mouse.flatMap { receiver.feature($0, 0x8110) }
    let w = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 462, height: 220), styleMask: [.titled, .closable],
      backing: .buffered, defer: false)
    w.title = "G HUB 修复 · 独立复测"
    w.isReleasedWhenClosed = false
    let stack = NSStackView()
    stack.orientation = .vertical
    stack.spacing = 12
    stack.frame = NSRect(x: 10, y: 14, width: 442, height: 192)
    w.contentView!.addSubview(stack)
    func label(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSTextField {
      let v = NSTextField(labelWithString: s)
      v.font = .systemFont(ofSize: size, weight: weight)
      stack.addArrangedSubview(v)
      return v
    }
    _ = label("轻点 G11 十次，再轻点 G10 三次", 18, .semibold)
    let counter = label("粘贴 0    复制 0", 28, .bold)
    label("只统计收到的指令，不读写剪贴板", 14).textColor = .secondaryLabelColor
    stack.addArrangedSubview(
      NSButton(title: "完成并关闭", target: w, action: #selector(NSWindow.performClose(_:))))
    let start = ProcessInfo.processInfo.systemUptime
    var v = 0
    var c = 0
    var prev: UInt16 = 0
    func log(_ msg: String) {
      print(String(format: "%.2f", (ProcessInfo.processInfo.systemUptime - start) * 1000), msg)
      fflush(stdout)
    }
    receiver.report = { d, data in
      guard let mouse, let index, d === mouse, w.isKeyWindow, data.count == 20,
        data.starts(with: [17, 1, index, 0])
      else { return }
      let mask = UInt16(data[4]) << 8 & 0x600
      guard mask != prev else { return }
      prev = mask
      log("buttons \(mask)")
    }
    let closed = NotificationCenter.default.addObserver(
      forName: NSWindow.willCloseNotification, object: w, queue: .main
    ) { _ in app.stop(nil) }
    let mon = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
      guard w.isKeyWindow, event.modifierFlags.contains(.command), [8, 9].contains(event.keyCode)
      else { return event }
      let isPaste = event.keyCode == 9
      let tagged = event.cgEvent?.getIntegerValueField(.eventSourceUserData) == Output.tag
      let eventTime = (event.timestamp - start) * 1000
      log(
        "\(isPaste ? "V":"C") \(event.type == .keyDown ? "down":"up") \(tagged ? "repair":"external") "
          + String(format: "%.2f", eventTime))
      if event.type == .keyDown {
        if isPaste { v += 1 } else { c += 1 }
        counter.stringValue = "粘贴 \(v)    复制 \(c)"
      }
      return nil
    }
    w.center()
    w.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    Timer.scheduledTimer(withTimeInterval: 150, repeats: false) { _ in NSApp.terminate(nil) }
    log(index == nil ? "no-physical-input" : "ready")
    app.run()
    if let mon { NSEvent.removeMonitor(mon) }
    NotificationCenter.default.removeObserver(closed)
    log("total \(v) \(c)")
  }
}
