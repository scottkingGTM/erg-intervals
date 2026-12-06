import IntervalRoomUI
import SwiftUI

@main
enum IntervalRoomEntry {
    @MainActor
    static func main() {
        #if DEBUG
        let arguments = CommandLine.arguments
        if arguments.count >= 3, arguments[1] == "--capture-worked-frame" {
            do {
                try WorkedFrame.write(to: URL(fileURLWithPath: arguments[2]), largeType: arguments.contains("--large-type"))
            } catch {
                let message = "Could not render the worked frame: \(error.localizedDescription)\n"
                FileHandle.standardError.write(Data(message.utf8))
                exit(EXIT_FAILURE)
            }
            return
        }
        #endif
        IntervalRoomApp.main()
    }
}

private struct IntervalRoomApp: App {
    var body: some Scene {
        Window("ERG Intervals", id: "main") {
            IntervalRoomRoot()
        }
        .defaultSize(width: 1200, height: 720)
    }
}
