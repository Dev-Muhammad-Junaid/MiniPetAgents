import Foundation

/// Antigravity's print mode answers in plain text. It can't ask first, so it is
/// not offered yet.
final class GeminiSession: OneShotSession {
    convenience init() { self.init(.gemini) }

    override func arguments(for message: String) -> [String] { (model.map { ["--model", $0] } ?? []) + ["-p", message] }

    override func parseLine(_ line: String) {
        history.append(AgentMessage(role: .assistant, text: line))
        onText?(line + "\n")
    }
}
