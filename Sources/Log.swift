import Foundation

var verbose = false
let timestamp = ISO8601DateFormatter()

func log(_ message: String) {
    guard verbose else { return }
    print("\(timestamp.string(from: Date())) \(message)")
}

func warn(_ message: String) {
    FileHandle.standardError.write(Data("vol-limit: \(message)\n".utf8))
}
