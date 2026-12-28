import Foundation

/// What a finished answer took, in one quiet line: "Used the PC · 5 steps".
public enum HubWorkSummary {
    /// `tools` are the names of the tools used, in order; `only` is the plain
    /// name of the step when there was a single one.
    public static func words(tools: [String], steps: Int, only: String? = nil) -> String {
        if steps == 1, let only, !only.isEmpty { return only }
        let names = tools.map { $0.lowercased() }
        func used(_ parts: String...) -> Bool { names.contains { name in parts.contains { name.contains($0) } } }
        var did: [String] = []
        if names.contains(where: { HubComputerWords.isStep($0) }) || used("use_pc") { did.append("used the PC") }
        if used("web_search", "web_research", "web_fetch", "image_search", "research") { did.append("searched the web") }
        if used("bash", "shell", "exec") { did.append("ran commands") }
        if used("write", "edit") { did.append("changed files") }
        let what = did.isEmpty ? "worked on it" : did.prefix(2).joined(separator: " and ")
        return what.prefix(1).uppercased() + what.dropFirst() + " · \(steps) steps"
    }
}
