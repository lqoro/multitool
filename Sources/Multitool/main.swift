import SwiftUI
import KitCore
import AppShell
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

MultitoolApp.launch(tools: {
    MacUtilityTools.startup()
    return VideoTools.all + AudioTools.all + ImageTools.all + PDFTools.all + ConvertDocTools.all
        + TextTools.all + FileTools.all + MacSystemTools.all + MacUtilityTools.all + DevTools.all
}, onQuit: {
    MainActor.assumeIsolated { MacUtilityTools.shutdown() }
})
