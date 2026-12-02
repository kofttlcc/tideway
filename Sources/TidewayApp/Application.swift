import Foundation
import Darwin

@main enum ApplicationMain {
    @MainActor static func main() {
        signal(SIGPIPE, SIG_IGN)
        NativeProductApplication.run()
    }
}
