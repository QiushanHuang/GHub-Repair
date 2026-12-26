import Foundation

// Serialize reads with the control state. Dispatch schedules work on readiness;
// there is no parked user-interactive thread and no timer checking the pipe.
final class Messages {
  private let readSource: DispatchSourceRead
  private let file: FileHandle
  private var partial = Data()
  init(file: FileHandle, onLine: @escaping (String) -> Void, finished: @escaping () -> Void) {
    self.file = file
    let fd = file.fileDescriptor
    readSource = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
    readSource.setCancelHandler { try? file.close() }
    readSource.setEventHandler { [weak self] in
      guard let self else { return }
      var bytes = [UInt8](repeating: 0, count: 2048)
      let n = read(fd, &bytes, bytes.count)
      if n < 0 && (errno == EINTR || errno == EAGAIN) { return }
      guard n > 0 else {
        self.readSource.cancel()
        finished()
        return
      }
      self.partial.append(contentsOf: bytes.prefix(n))
      while let end = self.partial.firstIndex(of: 10) {
        let line = String(decoding: self.partial[..<end], as: UTF8.self)
        self.partial.removeSubrange(...end)
        onLine(line)
      }
    }
    readSource.resume()
  }
  deinit { readSource.cancel() }
}
