import Foundation

/// A reading copy of the displayed screen. Input and terminal control still go to the original session.
enum AgentScreen {
    enum Agent: String { case claude = "Claude Code", codex = "Codex" }
    enum Style { case text, question, answer, code, tool, status }
    struct Block: Equatable {
        let style: Style
        var text: String
    }

    static func identify(title: String?, screen: String) -> Agent? {
        let title = title?.lowercased() ?? ""
        if title.contains("claude") || title.hasPrefix("✳") { return .claude }
        if title.contains("codex") { return .codex }
        let lines = screen.components(separatedBy: .newlines)
        if lines.contains(where: { $0.hasPrefix("⏺ ") || $0.hasPrefix("⏵⏵") }) { return .claude }
        if lines.contains(where: { $0.hasPrefix("› ") }) &&
            lines.contains(where: { $0.hasPrefix("• ") || $0.localizedCaseInsensitiveContains("codex") }) { return .codex }
        return nil
    }

    static func blocks(_ screen: String) -> [Block] {
        var result: [Block] = []
        var separated = true
        var fence: String?
        var codeLines: [String] = []
        var lines = screen.components(separatedBy: .newlines)
        // Claude puts its idle prompt between two rules, followed by model and shortcut hints.
        // Only trim that footer when the prompt is actually empty.
        if let prompt = lines.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "❯" }),
           prompt > 0, prompt + 1 < lines.count, lines.count - prompt <= 6,
           isRule(lines[prompt - 1]), isRule(lines[prompt + 1]) {
            lines.removeSubrange((prompt - 1)...)
        }
        for raw in lines {
            let line = String(raw.reversed().drop(while: { $0.isWhitespace }).reversed())
            let text = line.trimmingCharacters(in: .whitespaces)
            if let delimiter = fence {
                if text.hasPrefix(delimiter) {
                    result.append(Block(style: .code, text: codeLines.joined(separator: "\n")))
                    codeLines.removeAll()
                    fence = nil
                    separated = true
                } else { codeLines.append(line) }
                continue
            }
            if text.hasPrefix("```") || text.hasPrefix("~~~") {
                fence = String(text.prefix(3))
                separated = false
                continue
            }
            if text.isEmpty || ["❯", "›"].contains(text) ||
                isRule(text) {
                separated = true
                continue
            }

            func append(_ style: Style, _ value: String) {
                result.append(Block(style: style, text: value))
                separated = false
            }
            if line.hasPrefix("❯ ") || line.hasPrefix("› ") { append(.question, String(text.dropFirst(2))); continue }
            if line.hasPrefix("⏺ ") || line.hasPrefix("• ") { append(.answer, String(text.dropFirst(2))); continue }
            if text.hasPrefix("⎿") || text.hasPrefix("└ ") {
                let detail = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
                if !separated && result.last?.style == .tool { result[result.count - 1].text += "\n" + detail }
                else { append(.tool, detail) }
                continue
            }
            if !separated && result.last?.style == .tool && line.hasPrefix("    ") {
                result[result.count - 1].text += "\n" + text
                continue
            }
            if text.hasPrefix("── ") && text.hasSuffix("─") {
                append(.status, text.trimmingCharacters(in: CharacterSet(charactersIn: "─ ")))
                continue
            }
            if text.hasPrefix("✻ ") || text.hasPrefix("⏵⏵") || text.hasPrefix("▸ ") {
                append(.status, text)
                continue
            }
            let indented = line.hasPrefix("    ") || line.hasPrefix("\t")
            if indented || text.hasPrefix("│") || text.hasPrefix("|") {
                if !separated && result.last?.style == .code { result[result.count - 1].text += "\n" + line }
                else { append(.code, line) }
                continue
            }
            let startsItem = text.hasPrefix("- ") || text.hasPrefix("* ") || text.hasPrefix("• ") ||
                text.hasPrefix("#") || text.range(of: #"^\d+[.)]\s"#, options: .regularExpression) != nil
            if !startsItem && !separated, let last = result.last, [.text, .question, .answer].contains(last.style) {
                result[result.count - 1].text += " " + text
            } else {
                append(.text, text)
            }
        }
        if fence != nil { result.append(Block(style: .code, text: codeLines.joined(separator: "\n"))) }
        return result.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private static func isRule(_ line: String) -> Bool {
        let text = line.trimmingCharacters(in: .whitespaces)
        return text.count >= 4 && text.allSatisfy { "─━╌╍═".contains($0) }
    }
}
