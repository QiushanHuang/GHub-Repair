import Foundation
import IOKit.hid

let supportedMouse = "G502 X LIGHTSPEED"
struct DeviceStatus {
  var mouse = "未连接或休眠"
  var keyboard = "未连接或休眠"
  var available = false
  var hasKeyboard = false
  var mouseMode: UInt8?
  static func scan() -> Self {
    var status = Self()
    let r = Receiver()
    defer { r.close() }
    guard r.open() else {
      status.mouse = "接收器不可用"
      return status
    }
    for device in r.devices {
      guard let model = r.name(device), let profile = r.feature(device, 0x8100),
        let mode = r.request(device, profile, 2)?.first
      else { continue }
      let number = mode == 1 ? r.request(device, profile, 4)?[1] : nil
      if model == supportedMouse {
        status.available = true
        status.mouseMode = mode
        let dpi = r.feature(device, 0x2201).flatMap { r.request(device, $0, 2, [0]) }.map {
          Int($0[1]) * 256 + Int($0[2])
        }
        status.mouse =
          (number.map { "板载第 \($0) 档" } ?? "软件模式") + (dpi.map { "  ·  \($0) DPI" } ?? "")
      } else if model.hasPrefix("G913 ") {
        status.hasKeyboard = true
        status.keyboard = number.map { "板载 M\($0)  ·  保持原有按键" } ?? "软件模式"
      }
    }
    return status
  }
}

struct MouseError: LocalizedError {
  var errorDescription: String?
  init(_ message: String) { errorDescription = message }
}
typealias HIDCall = (_ feature: UInt8, _ function: UInt8, _ bytes: [UInt8]) -> [UInt8]?

// Only volatile host-mode operations. Never select a profile, modify a flash
// sector, change DPI or send a keyboard command to the receiver.
final class MouseSession {
  static let native: [UInt8] = [1, 2, 3, 0, 0, 0, 0, 0, 0, 0, 0]
  static let identity = (1...11).map(UInt8.init)
  let profile: UInt8
  let buttons: UInt8
  let sensor: UInt8
  let call: HIDCall
  private(set) var slot: UInt8 = 0
  private(set) var dpi = 0
  private(set) var owns = false
  private var remapped = false
  private var listening = false
  init(profile: UInt8, buttons: UInt8, sensor: UInt8, call: @escaping HIDCall) {
    self.profile = profile
    self.buttons = buttons
    self.sensor = sensor
    self.call = call
  }
  convenience init(_ receiver: Receiver, _ device: IOHIDDevice) throws {
    guard receiver.name(device) == supportedMouse,
      let p = receiver.feature(device, 0x8100),
      let b = receiver.feature(device, 0x8110),
      let s = receiver.feature(device, 0x2201), Set([p, b, s]).count == 3
    else {
      throw MouseError("需要连接 G502 X LIGHTSPEED 接收器。")
    }
    self.init(profile: p, buttons: b, sensor: s) { receiver.request(device, $0, $1, $2) }
  }
  func mode() -> UInt8? { call(profile, 2, [])?.first }
  private func slotNumber() -> UInt8? {
    guard let a = call(profile, 4, []), a.count >= 2, a[0] == 0 else { return nil }
    return a[1]
  }
  func mapping() -> [UInt8]? { call(buttons, 3, []).map { Array($0.prefix(11)) } }
  private func resolution() -> Int? {
    guard let a = call(sensor, 2, [0]), a.count >= 3, a[0] == 0 else { return nil }
    return Int(a[1]) * 256 + Int(a[2])
  }
  func begin() throws {
    guard !owns, mode() == 1 else { throw MouseError("鼠标未处于板载模式。请退出其他控制软件后重新开关鼠标。") }
    guard let n = slotNumber(), (1...5).contains(n),
      let info = call(profile, 0, []), info.starts(with: [1, 3, 1, 5, 2, 11]),
      call(buttons, 0, [])?.first == 11,
      let old = mapping(), old == Self.native || old == Self.identity,
      let initial = resolution(), initial > 0
    else { throw MouseError("鼠标布局或档位未通过检查，已保留原配置。") }
    slot = n
    dpi = initial
    // Mark as owned before the request. Lost replies can hide successful writes.
    owns = true
    guard call(profile, 1, [2]) != nil, mode() == 2 else { throw MouseError("鼠标未确认软件模式。") }
    let layout = mapping()
    if layout == Self.identity && old == Self.identity {
      remapped = true
      guard call(buttons, 4, Self.native) != nil else { throw MouseError("未能暂停原有侧键输出。") }
    }
    guard mapping() == Self.native, resolution() == initial else {
      throw MouseError("按键或 DPI 与预期不同，接管已中止。")
    }
    listening = true
    guard call(buttons, 1, []) != nil, healthy() else { throw MouseError("鼠标没有确认按键报告。") }
  }
  func healthy() -> Bool { owns && mode() == 2 && mapping() == Self.native }
  func resume() -> Bool { healthy() && call(buttons, 1, []) != nil }
  func restore() -> Bool {
    guard owns else { return true }
    var ok = true
    if listening { ok = call(buttons, 2, []) != nil }
    if remapped, mode() == 2 {
      if call(buttons, 4, Self.identity) == nil || mapping() != Self.identity { ok = false }
    }
    if mode() != 1 {
      _ = call(profile, 1, [1])
      if mode() != 1 { _ = call(profile, 1, [1]) }
    }
    let restored = mode() == 1 && slotNumber() == slot && resolution() == dpi
    owns = !restored
    return restored && ok
  }
  func bitmap(_ data: [UInt8]) -> UInt16? {
    guard data.count == 20, data.starts(with: [0x11, 1, buttons, 0]), data[4] < 8 else {
      return nil
    }
    return (UInt16(data[4]) << 8 | UInt16(data[5])) & SideKey.extras
  }
}
