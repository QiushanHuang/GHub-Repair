import CoreGraphics
import Foundation

private var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) {
  checks += 1
  if !condition() {
    print("FAILED", name)
    exit(1)
  }
}

final class Peripheral {
  var mode: UInt8 = 1
  var map = MouseSession.native
  var slot: UInt8 = 4
  var failSpy = false
  var loseModeAck = false
  var lostRestore = false
  var refused: UInt8?
  var log = [String]()
  func command(_ idx: UInt8, _ fn: UInt8, _ payload: [UInt8]) -> [UInt8]? {
    log.append("\(idx).\(fn)")
    switch (idx, fn) {
    case (9, 2): return [mode]
    case (9, 4): return [0, slot]
    case (9, 0): return [1, 3, 1, 5, 2, 11]
    case (9, 1):
      if payload == [1] && lostRestore {
        lostRestore = false
        return nil
      }
      mode = payload[0]
      if loseModeAck { return nil }
    case (10, 0): return [11]
    case (10, 3): return map
    case (10, 4): map = payload
    case (10, 1): if failSpy { return nil }
    case (10, 2): break
    case (7, 2): return [0, 6, 114, 6, 64]
    default: fatalError("Unexpected request")
    }
    return [0]
  }
  func session() -> MouseSession { MouseSession(profile: 9, buttons: 10, sensor: 7, call: command) }
}
@main struct Logic {
  static func main() throws {
    func replay(_ list: [(Double, Double)], level: GuardLevel = .regular, key: SideKey = .g11)
      -> Int
    {
      var gate = ButtonGate()
      return list.reduce(0) { n, times in
        let e = gate.update(key.bit, at: times.0, level: level, backup: nil)
        _ = gate.update(0, at: times.1, level: level, backup: nil)
        return n + e.filter { !$0.blocked }.count
      }
    }
    check(replay([(0, 27), (48, 102)]) == 1, "receiver 21ms bounce")
    check(replay([(0, 111), (919, 952), (994, 1016), (1904, 1999)]) == 3, "measured G11")
    check(replay([(0, 61), (82, 124), (1239, 1345), (2284, 2417)], key: .g10) == 3, "measured G10")
    let fastRun: [(Double, Double)] = [
      (0, 22), (43, 105), (399, 460), (674, 746), (966, 1047), (1219, 1241), (1272, 1306),
      (1493, 1562), (1753, 1840), (2142, 2206), (2478, 2502), (2527, 2569), (2825, 2902),
    ]
    check(replay(fastRun, level: .regular) == 9, "observed false rejection at 180 ms")
    check(replay(fastRun, level: .fast) == 10, "ten intended quick pastes")
    let hold: [(Double, Double)] = [(0, 28), (167, 236), (640, 707), (728, 787), (936, 958)]
    check(replay(hold, level: .strong) == 1, "sustained unstable hold")
    check(replay([(0, 70), (255, 319), (552, 632)]) == 3, "real clicks")
    check(replay([(0, 85), (165, 220)], level: .fast) == 2, "fast boundary")
    check(replay([(0, 5), (155, 167), (308, 335)]) == 1, "quiet interval from latest release")
    check(replay(hold, level: .regular) == 2, "long off interval exceeds regular guard")
    // Sweep the full release boundary, including exact equality, on independent keys.
    for level in GuardLevel.allCases {
      for gap in 0...500 {
        var g = ButtonGate()
        let first = g.update(0x400, at: 0, level: level, backup: nil)
        let release = g.update(0, at: 10, level: level, backup: nil)
        let simultaneous = g.update(0x600, at: Double(10 + gap), level: level, backup: nil)
        let repeatReport = g.update(0x600, at: Double(11 + gap), level: level, backup: nil)
        check(
          first == [ButtonEvent(key: .g11, blocked: false)] && release.isEmpty
            && simultaneous == [
              ButtonEvent(key: .g10, blocked: false),
              ButtonEvent(key: .g11, blocked: gap < level.rawValue),
            ] && repeatReport.isEmpty, "simultaneous buttons and guard boundary")
      }
    }
    for mask in UInt16(0)...0x7ff {
      var g = ButtonGate()
      let fired = g.update(mask, at: 1, level: .regular, backup: nil)
      let actual = fired.reduce(UInt16(0)) { $0 | $1.key.bit }
      check(
        actual == (mask & 0x7f8) && !fired.contains(where: { $0.blocked }),
        "primary inputs never emitted")
    }
    var gate = ButtonGate()
    func next(_ v: UInt16, _ t: Double) -> [ButtonEvent] {
      gate.update(v, at: t, level: .regular, backup: .g5)
    }
    check(next(1, 0).isEmpty && next(2, 1).isEmpty, "main buttons pass through")
    check(next(0x200, 2) == [ButtonEvent(key: .g10, blocked: false)], "physical G10")
    check(next(0x400, 8) == [ButtonEvent(key: .g11, blocked: false)], "immediate paste after copy")
    check(next(0x401, 12).isEmpty && next(0x400, 2000).isEmpty, "held key")
    check(next(0, 2010).isEmpty, "release")
    check(
      next(16, 2011).first?.blocked == false && next(0, 2012).isEmpty
        && next(16, 2014).first?.blocked == true, "backup")
    check(next(0xffff, 2222).isEmpty && next(0x400, 0).isEmpty, "invalid/out-of-order")
    check(
      SideKey.g11.action(photos: false, backup: nil) == .paste
        && SideKey.g10.action(photos: false, backup: nil) == .copy, "desktop")
    check(
      SideKey.g11.action(photos: true, backup: nil) == .zoomIn
        && SideKey.g10.action(photos: true, backup: nil) == .zoomOut, "Photos")
    check(
      SideKey.g5.action(photos: false, backup: .g5) == .paste
        && SideKey.g5.action(photos: false, backup: nil) == .enter, "backup switch")
    let output = Output()
    for k in SideKey.allCases {
      for photo in [false, true] {
        let a = k.action(photos: photo, backup: nil)
        let events = output.events(a)
        if let (code, mods) = a.chord {
          check(events.map(\.type) == [.keyDown, .keyUp], "balanced \(a)")
          check(
            events.allSatisfy {
              $0.flags == mods && $0.getIntegerValueField(.keyboardEventKeycode) == code
                && $0.getIntegerValueField(.keyboardEventAutorepeat) == 0
            }, "key flags \(a)")
        } else if a == .none {
          check(events.isEmpty, "no event")
        } else {
          check(
            events.count == 1
              && events[0].getIntegerValueField(.scrollWheelEventPointDeltaAxis2).signum()
                == (a == .left ? 1 : -1),
            "tilt")
        }
      }
    }
    for identity in [false, true] {
      let m = Peripheral()
      if identity { m.map = MouseSession.identity }
      let before = m.map
      let s = m.session()
      try s.begin()
      check(m.mode == 2 && m.map == MouseSession.native && s.dpi == 1650, "enter host")
      let body = Array(repeating: UInt8(0), count: 14)
      check(
        s.bitmap([17, 1, 10, 0, 4, 0] + body) == 0x400
          && s.bitmap([17, 1, 10, 0, 2, 0] + body) == 0x200, "physical reports")
      check(
        s.bitmap([17, 1, 17, 0, 4, 0] + body) == nil && s.bitmap([]) == nil
          && s.bitmap([17, 1, 10, 1, 4, 0] + body) == nil, "ignore unrelated")
      m.lostRestore = true
      check(s.restore() && m.mode == 1 && m.map == before, "rollback after lost reply")
    }
    for fault in 0...3 {
      let m = Peripheral()
      if fault == 0 {
        m.failSpy = true
        m.map = MouseSession.identity
      }
      if fault == 1 { m.loseModeAck = true }
      if fault == 2 { m.map[0] = 0 }
      if fault == 3 { m.mode = 2 }
      let before = (m.mode, m.map)
      let s = m.session()
      do {
        try s.begin()
        fatalError("unexpected enable")
      } catch {}
      check(s.restore() && m.mode == before.0 && m.map == before.1, "partial failure \(fault)")
      if fault >= 2 { check(!m.log.contains("9.1"), "no writes on unknown layout") }
    }
    print("PASS \(checks) checks. Real click traces, shortcuts, modes and recovery.")
  }
}
