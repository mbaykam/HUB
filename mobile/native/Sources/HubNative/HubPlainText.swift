import Foundation

/// Reads a file that is short plain text; nil for anything else.
public enum HubPlainText {
    private static let kinds: Set<String> = ["txt", "log", "md", "json", "jsonl", "yaml", "yml", "xml", "ini", "cfg", "conf", "toml", "env",
                                             "js", "mjs", "ts", "py", "ps1", "bat", "cmd", "sh", "css", "swift", "c", "h", "cpp", "java", "sql", "srt"]

    public static func read(_ url: URL, limit: Int = 200_000) -> String? {
        guard kinds.contains(url.pathExtension.lowercased()),
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit,
              let data = try? Data(contentsOf: url) else { return nil }
        // Notepad on Windows also saves UTF-16.
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        let text = data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data
        return text.contains(0) ? nil : String(data: text, encoding: .utf8) ?? String(data: text, encoding: .windowsCP1254)
    }
}
