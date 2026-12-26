import AppKit
import SwiftUI
import Testing
import KitCore
import VideoTools
import AudioTools
import ImageTools
import PDFTools
import ConvertDocTools
import TextTools
import FileTools
import MacSystemTools
import MacUtilityTools
import DevTools

@MainActor
struct AllToolsTests {
    private var tools: [Tool] {
        VideoTools.all + AudioTools.all + ImageTools.all + PDFTools.all + ConvertDocTools.all
            + TextTools.all + FileTools.all + MacSystemTools.all + MacUtilityTools.all + DevTools.all
    }

    @Test func registryIsCompleteAndUnique() {
        #expect(tools.count == 96)
        #expect(Set(tools.map(\.id)).count == tools.count)
        #expect(tools.allSatisfy { !$0.name.isEmpty && !$0.summary.isEmpty && !$0.symbol.isEmpty })
    }

    // Builds and lays out every tool screen; a bad force-unwrap or missing environment object crashes here.
    @Test func everyToolViewBuilds() {
        for tool in tools {
            let host = NSHostingView(rootView: tool.makeView())
            host.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize.width >= 0, "\(tool.name)")
        }
    }
}
