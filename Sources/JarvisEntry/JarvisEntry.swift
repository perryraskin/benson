import Foundation
import JarvisCore

@main
struct JarvisEntry {
    @MainActor
    static func main() {
        if CommandLine.arguments.contains("--mcp") {
            JarvisMCPServer.runStdioBlocking()
            return
        }
        JarvisApp.main()
    }
}
