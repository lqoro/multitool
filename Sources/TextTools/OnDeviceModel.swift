import Foundation
import KitCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Apple's on-device language model, when this Mac has it. Every caller has a fallback.
enum OnDeviceModel {
    enum Status: Equatable {
        case available
        case unavailable(String)

        var isAvailable: Bool { self == .available }
    }

    static var status: Status {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return .available
            case .unavailable(.deviceNotEligible): return .unavailable("This Mac does not support Apple Intelligence.")
            case .unavailable(.appleIntelligenceNotEnabled): return .unavailable("Apple Intelligence is turned off in System Settings.")
            case .unavailable(.modelNotReady): return .unavailable("The on-device model is still downloading. Try again later.")
            case .unavailable: return .unavailable("The on-device model is not available.")
            }
        }
        #endif
        return .unavailable("The on-device model needs macOS 26 with Apple Intelligence.")
    }

    /// One question, one answer, in a fresh session.
    static func respond(instructions: String, prompt: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26, *), status.isAvailable {
            let session = LanguageModelSession(instructions: instructions)
            do {
                return try await session.respond(to: prompt).content.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch let error as LanguageModelSession.GenerationError {
                switch error {
                case .exceededContextWindowSize: throw ToolError("That is more text than the on-device model can take in at once.")
                case .guardrailViolation, .refusal: throw ToolError("The on-device model declined to answer this.")
                case .unsupportedLanguageOrLocale: throw ToolError("The on-device model does not support this language.")
                default: throw ToolError(error.localizedDescription)
                }
            }
        }
        #endif
        if case .unavailable(let reason) = status { throw ToolError(reason) }
        throw ToolError("The on-device model is not available.")
    }
}
