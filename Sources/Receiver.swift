import Foundation
import IOKit.hid

// Match only the Logitech LIGHTSPEED vendor interface. Neither keyboard input nor
// pointer motion is requested. All transactions run on the owning run loop.
final class Receiver {
  private let manager = IOHIDManagerCreate(nil, 0)
  private var pending: (IOHIDDevice, [UInt8])?
  private var reply: [UInt8]?
  private var failed = false
  private var opened = false
  private var swid: UInt8 = 3
  var report: ((IOHIDDevice, [UInt8]) -> Void)?
  var changed: ((IOHIDDevice, Bool) -> Void)?
  var devices: [IOHIDDevice] {
    Array((IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? [])
  }
  static func location(of device: IOHIDDevice) -> Int? {
    (IOHIDDeviceGetProperty(device, kIOHIDLocationIDKey as CFString) as? NSNumber)?.intValue
  }
  func open(location: Int? = nil) -> Bool {
    if opened { return true }
    var selector: [String: Int] = [
      kIOHIDVendorIDKey: 0x046d, kIOHIDProductIDKey: 0xc547,
      kIOHIDPrimaryUsagePageKey: 0xff00, kIOHIDPrimaryUsageKey: 1,
    ]
    if let location { selector[kIOHIDLocationIDKey] = location }
    IOHIDManagerSetDeviceMatching(manager, selector as CFDictionary)
    let ctx = Unmanaged.passUnretained(self).toOpaque()
    IOHIDManagerRegisterInputReportCallback(
      manager,
      { context, status, sender, _, _, bytes, count in
        guard status == 0, let context, let sender, count == 20 || count == 7 else { return }
        let owner = Unmanaged<Receiver>.fromOpaque(context).takeUnretainedValue()
        let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
        owner.receive(device, Array(UnsafeBufferPointer(start: bytes, count: count)))
      }, ctx)
    IOHIDManagerRegisterDeviceMatchingCallback(
      manager,
      { ctx, rc, _, device in
        guard let ctx, rc == 0 else { return }
        Unmanaged<Receiver>.fromOpaque(ctx).takeUnretainedValue().changed?(device, true)
      }, ctx)
    IOHIDManagerRegisterDeviceRemovalCallback(
      manager,
      { ctx, _, _, device in
        guard let ctx else { return }
        Unmanaged<Receiver>.fromOpaque(ctx).takeUnretainedValue().changed?(device, false)
      }, ctx)
    IOHIDManagerScheduleWithRunLoop(
      manager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
    opened = IOHIDManagerOpen(manager, 0) == kIOReturnSuccess
    return opened
  }
  func close() {
    IOHIDManagerUnscheduleFromRunLoop(
      manager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
    IOHIDManagerClose(manager, 0)
    opened = false
  }
  private func receive(_ device: IOHIDDevice, _ packet: [UInt8]) {
    if let (dev, header) = pending, dev === device, packet[1] == 1 {
      if packet[0] == 0x11 && packet[1...3].elementsEqual(header) {
        reply = Array(packet.dropFirst(4))
        return
      }
      if packet[2] == 0xff && packet[3...4].elementsEqual(header.dropFirst()) {
        failed = true
        return
      }
    }
    report?(device, packet)
  }
  func request(_ device: IOHIDDevice, _ idx: UInt8, _ function: UInt8, _ body: [UInt8] = [])
    -> [UInt8]?
  {
    guard opened, pending == nil, body.count <= 16, function < 16 else { return nil }
    swid = swid >= 9 ? 3 : swid + 1
    let header: [UInt8] = [1, idx, (function << 4) | swid]
    pending = (device, header)
    defer {
      pending = nil
      reply = nil
      failed = false
    }
    let packet: [UInt8] = [0x11] + header + body + Array(repeating: 0, count: 16 - body.count)
    guard IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0x11, packet, 20) == kIOReturnSuccess
    else { return nil }
    let end = ProcessInfo.processInfo.systemUptime + 0.45
    while reply == nil && !failed && ProcessInfo.processInfo.systemUptime < end {
      CFRunLoopRunInMode(.defaultMode, 0.012, true)
    }
    return reply
  }
  func feature(_ device: IOHIDDevice, _ id: UInt16) -> UInt8? {
    guard let i = request(device, 0, 0, [UInt8(id >> 8), UInt8(id & 255)])?.first, i > 0 else {
      return nil
    }
    return i
  }
  func name(_ device: IOHIDDevice) -> String? {
    guard let i = feature(device, 5), let len = request(device, i, 0)?.first, len > 0, len < 64
    else { return nil }
    var text = [UInt8]()
    while text.count < len {
      guard let chunk = request(device, i, 1, [UInt8(text.count)]) else { return nil }
      text += chunk
    }
    return String(bytes: text.prefix(Int(len)), encoding: .utf8)
  }
}
