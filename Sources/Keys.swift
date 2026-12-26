import CoreGraphics
import Foundation

enum GuardLevel: Int, CaseIterable {
  case fast = 80
  case regular = 180
  case strong = 450
  var name: String {
    switch self {
    case .fast: return "灵敏"
    case .regular: return "均衡"
    case .strong: return "强力"
    }
  }
}

// The order is the physical slot order on this G502 X LIGHTSPEED.
// Primary, secondary and middle buttons remain native; never synthesize them.
enum SideKey: Int, CaseIterable {
  case g4 = 3
  case g5, g6, left, right, g9, g10, g11
  var bit: UInt16 { 1 << rawValue }
  var label: String {
    switch self {
    case .left: return "左拨"
    case .right: return "右拨"
    default: return String(describing: self).uppercased()
    }
  }
  static let backups: [SideKey] = [.g5, .g6, .g4, .g9]
  static let extras = Self.allCases.reduce(UInt16(0)) { $0 | $1.bit }
  func action(photos: Bool, backup: SideKey?) -> Command {
    if self == backup, Self.backups.contains(self) { return .paste }
    switch self {
    case .g11: return photos ? .zoomIn : .paste
    case .g10: return photos ? .zoomOut : .copy
    case .g9: return photos ? .undo : .capture
    case .g6: return photos ? .space : .translate
    case .g5: return photos ? .none : .enter
    case .g4: return photos ? .delete : .ocr
    case .left: return .left
    case .right: return .right
    }
  }
}

enum Command: String {
  case paste = "粘贴"
  case copy = "复制"
  case zoomIn = "放大"
  case zoomOut = "缩小"
  case capture = "截图"
  case translate = "直接翻译"
  case undo = "撤销"
  case ocr = "文字识别"
  case delete = "删除"
  case enter = "回车"
  case space = "空格"
  case none = "停用"
  case left = "向左滚动"
  case right = "向右滚动"
  var chord: (CGKeyCode, CGEventFlags)? {
    switch self {
    case .paste: return (9, .maskCommand)
    case .copy: return (8, .maskCommand)
    case .capture: return (18, .maskCommand)
    case .translate: return (19, .maskCommand)
    case .ocr: return (6, [.maskAlternate, .maskControl])
    case .undo: return (6, .maskCommand)
    case .zoomIn: return (24, .maskCommand)
    case .zoomOut: return (27, .maskCommand)
    case .delete: return (51, [])
    case .enter: return (36, [])
    case .space: return (49, [])
    default: return nil
    }
  }
  var display: String {
    switch self {
    case .paste: return "粘贴  ⌘V"
    case .copy: return "复制  ⌘C"
    case .capture: return "截图  ⌘1"
    case .translate: return "翻译  ⌘2"
    case .ocr: return "文字识别  ⌃⌥Z"
    case .undo: return "撤销  ⌘Z"
    case .zoomIn: return "放大  ⌘="
    case .zoomOut: return "缩小  ⌘−"
    default: return rawValue
    }
  }
}

struct ButtonEvent: Equatable {
  let key: SideKey
  let blocked: Bool
}
// Leading edge is immediate. A new press is accepted only after a continuous,
// quiet release. Dropped edges also update release time; buttons are independent.
struct ButtonGate {
  private(set) var held: UInt16 = 0
  private var released = [SideKey: Double]()
  private var lastTime = -Double.infinity
  mutating func update(_ state: UInt16, at ms: Double, level: GuardLevel, backup: SideKey?)
    -> [ButtonEvent]
  {
    guard ms.isFinite, ms >= lastTime, state & ~UInt16(0x7ff) == 0 else { return [] }
    lastTime = ms
    let relevant = state & SideKey.extras
    let change = held ^ relevant
    held = relevant
    var events = [ButtonEvent]()
    for key in SideKey.allCases where change & key.bit != 0 {
      if relevant & key.bit == 0 {
        released[key] = ms
      } else {
        let strong = key == .g11 || key == .g10 || key == backup
        let quiet = strong ? level.rawValue : 0
        let blocked = ms - (released[key] ?? -Double.infinity) < Double(quiet)
        events.append(ButtonEvent(key: key, blocked: blocked))
      }
    }
    return events
  }
}

struct Output {
  private let source = CGEventSource(stateID: .privateState)
  static let tag: Int64 = 0x4748_5245_5041_4952
  func events(_ command: Command) -> [CGEvent] {
    guard let source else { return [] }
    var result: [CGEvent] = []
    if let (code, flags) = command.chord {
      guard let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
        let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
      else { return [] }
      for e in [down, up] {
        e.flags = flags
        e.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
      }
      result = [down, up]
    } else if command == .left || command == .right {
      guard
        let e = CGEvent(
          scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
          wheel1: 0, wheel2: command == .left ? 44 : -44, wheel3: 0)
      else { return [] }
      e.flags = []
      result = [e]
    }
    for e in result { e.setIntegerValueField(.eventSourceUserData, value: Self.tag) }
    return result
  }
  func send(_ command: Command) -> Bool {
    if command == .none { return true }
    guard CGPreflightPostEventAccess() else { return false }
    let pair = events(command)
    // Both events carry their own modifier flags. No system-wide modifier
    // down event, no reading of user keystrokes or clipboard.
    for event in pair { event.post(tap: .cgSessionEventTap) }
    return !pair.isEmpty
  }
}
