import SwiftUI
import UniformTypeIdentifiers
import KitCore

/// Content types for a list of file extensions.
func fileTypes(_ extensions: [String]) -> [UTType] {
    extensions.compactMap { UTType(filenameExtension: $0) }
}

/// Runs blocking work off the main thread.
func offMain<T>(_ work: @escaping () throws -> T) async throws -> T {
    try await Task.detached(priority: .userInitiated) { try work() }.value
}

/// Picker for the engines that can do the job on this Mac, plus a note about the missing ones.
struct EnginePicker: View {
    let engines: [OfficeEngine]
    @Binding var selection: OfficeEngine

    var body: some View {
        let available = OfficeEngine.available(from: engines)
        let missing = engines.filter { !$0.isAvailable }
        VStack(alignment: .leading, spacing: 6) {
            OptionRow("Engine") {
                Picker("Engine", selection: $selection) {
                    ForEach(available) { Text($0.rawValue).tag($0) }
                }
                .frame(width: 130)
            }
            if !missing.isEmpty {
                OptionNote("Not found on this Mac: \(missing.map(\.rawValue).joined(separator: ", ")).")
            }
        }
    }
}
