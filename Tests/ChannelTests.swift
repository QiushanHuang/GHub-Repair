import Foundation
import Darwin
@main struct ChannelTests {
    static func main() {
        let p=Pipe()
        var lines=[String](),closed=false
        let monitor=Messages(file:p.fileHandleForReading,onLine:{lines.append($0)},finished:{closed=true})
        let expected=(0..<1000).map{"buttons \($0) \($0%2)"}
        let byteString=(expected.joined(separator:"\n")+"\n").data(using:.utf8)!
        DispatchQueue.global().async {
            for n in stride(from:0,to:byteString.count,by:191){
                p.fileHandleForWriting.write(byteString[n..<min(n+191,byteString.count)])
            }
            try? p.fileHandleForWriting.close()
        }
        let deadline=Date().addingTimeInterval(3)
        while !closed && Date()<deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.01))}
        withExtendedLifetime(monitor){
            guard closed,lines==expected else{print("failed",lines.count);exit(1)}
            print("PASS 1000 fragmented messages in order and EOF")
        }
    }
}
