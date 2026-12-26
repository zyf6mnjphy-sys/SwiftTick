import Foundation
import SwiftTickCore
import Darwin

// Stdout is exclusively newline-delimited JSON-RPC. Diagnostics belong on stderr.
do {
    signal(SIGPIPE, SIG_IGN)
    let server = MCPServer(repository: try TaskRepository())
    while let line = readLine(strippingNewline: true) {
        let response = autoreleasepool { server.handle(line: line) }
        if let response {
            do { try FileHandle.standardOutput.write(contentsOf: Data((response + "\n").utf8)) }
            catch { exit(0) } // The client has closed its pipe.
        }
    }
} catch {
    FileHandle.standardError.write(Data("swifttick-mcp: \(error.localizedDescription)\n".utf8))
    exit(1)
}
