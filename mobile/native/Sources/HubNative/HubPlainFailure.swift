import Foundation

/// Why an answer did not come, in words that say what to do. The provider's
/// own text stays readable under "Every step".
public enum HubPlainFailure {
    public static func text(_ raw: String?) -> String {
        let raw = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        func says(_ pattern: String) -> Bool { raw.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        if raw.isEmpty { return "The answer stopped before it was done. Try again." }
        if says(#"^\s*402\b|requires? more credits|insufficient[ _](credits|balance)|out of credits?|no credits|credit balance"#) {
            return "This model's account is out of credit. Add credit, or pick another model in Settings > Modes."
        }
        if says(#"requires usage credits"#) { return "Your Claude plan does not include this model. Pick another one in Settings > Modes." }
        if says(#"(usage|session|weekly) limit|hit your .{0,40}limit|insufficient_quota|subscription-limit"#) {
            // The plan's own words say when it is free again.
            return raw.count <= 160 && !raw.contains("{") ? raw : "This model reached its limit. Pick another one in Settings > Modes, or wait until it resets."
        }
        if says(#"^\s*429\b|rate.?limit|too many requests"#) { return "The model is getting too many requests. Try again in a minute." }
        if says(#"^\s*40[13]\b|invalid api key|unauthorized|authentication|please run /login"#) {
            return "HUB could not sign in to this model's service. Pick another model in Settings > Modes, or sign in again on the PC."
        }
        if says(#"^\s*404\b|model.{0,60}(not found|does not exist|not supported)|no endpoints found"#) {
            return "This model is not offered any more. Pick another one in Settings > Modes."
        }
        if says(#"context.{0,20}(length|window)|too many tokens|prompt is too long"#) { return "This chat is too long for the model. Start a new chat, or pick a model that reads more." }
        if says(#"^\s*5\d\d\b|overloaded|service unavailable|bad gateway"#) { return "The model's service has a problem right now. Try again in a moment." }
        if says(#"fetch failed|ECONN|ENOTFOUND|ETIMEDOUT|network|timed? ?out|socket hang up"#) { return "HUB could not reach the model. Check the PC's internet, then try again." }
        // Short plain words are fine as they are; code and long dumps are not.
        return raw.count <= 200 && raw.contains(" ") && !raw.contains("{") && !raw.contains("\n") ? raw : "The model did not answer. Try again, or pick another one in Settings > Modes."
    }
}

/// Why the PC did not save a mode.
public struct HubModeFailure: LocalizedError, Equatable {
    public let message: String
    init(answer: Data) {
        struct Answer: Decodable { let error: String }
        switch (try? JSONDecoder().decode(Answer.self, from: answer))?.error {
        case "revision-conflict": message = "Your modes changed just now somewhere else. Try again."
        case "mode-title-taken": message = "Another mode already has this name. Choose a different one."
        case "mode-missing": message = "This mode is no longer there."
        case "too-many-modes": message = "There is room for 20 modes. Delete one first."
        case "main-mode-stays": message = "This is your main mode, so it cannot be deleted. Make another one the main mode first."
        case "mode-needs-model": message = "Choose a model for this mode first."
        default: message = "HUB could not use these settings. Choose the model again, then save."
        }
    }
    public var errorDescription: String? { message }
}
