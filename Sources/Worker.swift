import Foundation
import IOKit.hid

// This child holds the transient mode only while its UI owns the control pipe.
// Closing the parent (including a crash) closes the pipe and triggers restoration.
enum Worker {
  static func say(_ message: String) {
    print(message)
    fflush(stdout)
  }
  // Only discovery opens both identical receiver models. Never infer a mouse
  // from an absent keyboard. Match by live model before and after narrowing.
  static func locate() throws -> Int? {
    let discovery = Receiver()
    defer { discovery.close() }
    guard discovery.open() else { throw MouseError("无法打开罗技接收器。") }
    let matches = discovery.devices.filter { discovery.name($0) == supportedMouse }
    guard matches.count <= 1 else { throw MouseError("检测到多个同型号鼠标，请只连接一只。") }
    guard let d = matches.first else { return nil }
    guard let id = Receiver.location(of: d), id > 0 else { throw MouseError("无法确认鼠标所在的 USB 接口。") }
    return id
  }

  static func run() {
    guard path(getppid()) == path(getpid()), !path(getpid()).isEmpty, isatty(STDIN_FILENO) == 0
    else { return }
    signal(SIGPIPE, SIG_IGN)
    signal(SIGTERM, SIG_IGN)
    // The worker receives only EOF from its parent. Stop the run loop on
    // cancellation rather than asking poll(2) twice per incoming HID report.
    let loop = CFRunLoopGetCurrent()
    var terminating = false
    let stop = {
      terminating = true
      CFRunLoopStop(loop)
    }
    let terminate = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    let eof = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
    terminate.setEventHandler(handler: stop)
    eof.setEventHandler {
      eof.cancel()
      stop()
    }
    terminate.resume()
    eof.resume()
    defer {
      terminate.cancel()
      eof.cancel()
    }
    let receiver = Receiver()
    defer { receiver.close() }
    let location: Int
    do {
      guard let found = try locate() else {
        say("offline")
        return
      }
      location = found
    } catch {
      say("error " + error.localizedDescription)
      return
    }
    guard !terminating, getppid() != 1 else { return }
    guard receiver.open(location: location), receiver.devices.count == 1,
      let device = receiver.devices.first,
      Receiver.location(of: device) == location
    else {
      say("offline")
      return
    }
    var session: MouseSession?
    var removed = false
    var interrupted = false
    var handedOff = false
    var reports = [(Double, UInt16)]()
    var lastMask: UInt16 = 0
    defer {
      receiver.report = nil
      receiver.changed = nil
      if let s = session, s.owns {
        if handedOff || hubBusy() {
          say("handoff")
        } else if removed {
          say("offline")
        } else if s.restore() {
          say("restored \(s.slot) \(s.dpi)")
        } else {
          say("error 请重新开关鼠标，未能确认板载档位已恢复。")
        }
      }
    }
    do {
      let s = try MouseSession(receiver, device)
      session = s
      guard getppid() != 1, !terminating else { return }
      guard !hubBusy() else {
        say("handoff")
        return
      }
      try s.begin()
      receiver.changed = { d, connected in if d === device && !connected { removed = true } }
      receiver.report = { d, data in
        guard d === device else { return }
        if data.count == 7, data[1] == 1, [0x40, 0x41].contains(data[2]) {
          interrupted = true
          return
        }
        if let bits = s.bitmap(data), bits != lastMask {
          lastMask = bits
          reports.append((ProcessInfo.processInfo.systemUptime, bits))
        }
      }
      var checked = ProcessInfo.processInfo.systemUptime
      guard !hubBusy() else {
        handedOff = true
        return
      }
      say("active \(s.slot) \(s.dpi)")
      while !terminating {
        CFRunLoopRunInMode(.defaultMode, 86400, true)
        if removed { return }
        if terminating || getppid() == 1 { return }
        let now = ProcessInfo.processInfo.systemUptime
        if interrupted {
          interrupted = false
          reports.removeAll()
          lastMask = 0
          say("pause")
          if hubBusy() {
            handedOff = true
            return
          }
          if s.resume() {
            say("active \(s.slot) \(s.dpi)")
            continue
          }
          say("offline")
          return
        }
        guard !reports.isEmpty else { continue }
        // Confirm mode again after idle. No periodic mouse wakeups.
        if now - checked > 8 {
          guard s.healthy() else {
            say("offline")
            return
          }
          checked = now
        }
        if interrupted || removed || terminating { continue }
        for (time, bits) in reports { say("buttons \(time) \(bits)") }
        reports.removeAll(keepingCapacity: true)
      }
    } catch { say("error " + error.localizedDescription) }
  }
}
