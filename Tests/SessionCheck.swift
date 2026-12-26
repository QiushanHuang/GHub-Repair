import AppKit
import Foundation

// Opt-in check on this computer: verify the same worker / pipe lifecycle as
// the app. No synthesized input and no updates to the user's settings.
@main struct CheckSession {
  static func main() throws {
    if CommandLine.arguments.contains("--mouse-session") {
      Worker.run()
      return
    }
    guard !hubBusy(), DeviceStatus.scan().available else {
      print("G HUB active or mouse offline")
      exit(1)
    }
    let p = Process()
    let input = Pipe()
    let out = Pipe()
    p.executableURL = Bundle.main.executableURL
    p.arguments = ["--mouse-session"]
    p.standardInput = input
    p.standardOutput = out
    try p.run()
    var result = String(decoding: out.fileHandleForReading.availableData, as: UTF8.self)
    print(result)
    if result.hasPrefix("active") {
      print(DeviceStatus.scan().mouse)
      if CommandLine.arguments.contains("--quit-parent") { exit(0) }
    }
    try input.fileHandleForWriting.close()
    p.waitUntilExit()
    result += String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    print(result)
    let after = DeviceStatus.scan()
    print(after.mouse, after.keyboard)
    guard result.contains("active"), result.contains("restored"), after.mouse.contains("板载") else {
      exit(2)
    }
  }
}
