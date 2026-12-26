import Foundation

/// Only a completed response is allowed to produce an action. Never execute
/// partial text, tool calls, or instructions from a server error message.
public struct PlanStream: Sendable {
    public enum Failure: Error, Equatable, Sendable {
        case limit, unavailable, authorization, interrupted, invalid, http(Int)
    }

    public init() {}

    // Unknown and custom models keep their own defaults.
    public static func canUseLowEffort(_ model: String) -> Bool {
        switch model {
        case "gpt-6.3-astra", "gpt-6.2-astra", "gpt-6.2-sol", "gpt-6.1-sol",
             "gpt-5.5", "gpt-5.4": return true
        default: return false
        }
    }

    public static func failure(_ data: Data, status: Int) -> Failure {
        let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let payload = event?["response"] as? [String: Any] ?? event
        let detail = payload?["error"] as? [String: Any] ?? payload
        let code = detail?["code"] as? String
        switch code {
        case "subscription_sharing_usage_limit_exceeded", "rate_limit_exceeded": return .limit
        case "subscription_sharing_usage_unavailable": return .unavailable
        default:
            if status == 401 { return .authorization }
            if status == 403 { return .unavailable }
            if status == 429 { return .limit }
            return status == 200 ? .invalid : .http(status)
        }
    }

    private var text = ""
    public mutating func receive(_ line: String) throws -> String? {
        guard line.hasPrefix("data:") else { return nil }
        let body = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if body == "[DONE]" { throw Failure.interrupted }
        let data = Data(body.utf8)
        guard let event = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = event["type"] as? String else { throw Failure.invalid }
        switch type {
        case "response.output_text.delta":
            guard let part = event["delta"] as? String, text.utf8.count + part.utf8.count <= 8192
            else { throw Failure.invalid }
            text += part
        case "response.completed":
            let response = event["response"] as? [String: Any]
            if let status = response?["status"] as? String, status != "completed" { throw Failure.invalid }
            if text.isEmpty, let outputs = response?["output"] as? [[String: Any]] {
                for message in outputs where message["type"] as? String == "message" {
                    let parts = message["content"] as? [[String: Any]] ?? []
                    for part in parts where part["type"] as? String == "output_text" {
                        text += part["text"] as? String ?? ""
                    }
                }
            }
            guard !text.isEmpty, text.utf8.count <= 8192 else { throw Failure.invalid }
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        case "response.failed", "error": throw Self.failure(data, status: 200)
        case "response.incomplete", "response.refusal.delta": throw Failure.interrupted
        default: break
        }
        return nil
    }
}

public struct PlanStep: Decodable, Sendable {
    public let action: String
    public let message: String
    let x, y: Double?
    let text: String?

    /// Accept a single JSON object, optionally wrapped in one Markdown code fence.
    /// No recovery from prose, truncated objects or multiple action proposals.
    public static func decodeReply(_ data: String) throws -> PlanStep {
        var value = data.trimmingCharacters(in:.whitespacesAndNewlines)
        if value.hasPrefix("```") {
            var lines = value.components(separatedBy:"\n")
            guard lines.count >= 3, ["```json","```"].contains(lines.removeFirst().lowercased()),
                  lines.removeLast() == "```" else { throw PlanStream.Failure.invalid }
            value = lines.joined(separator:"\n")
        }
        guard let step = try? JSONDecoder().decode(PlanStep.self,from:Data(value.utf8)),
              !step.message.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              step.message.count <= 500 else { throw PlanStream.Failure.invalid }
        return step
    }

    public func checked(goal: String, allowInput: Bool, horizontal: Bool = false) throws -> PhoneAction {
        guard !message.isEmpty, message.count <= 500 else { throw PlanStream.Failure.invalid }
        if action == "finish" { return .finish }
        guard allowInput else { throw PlanStream.Failure.invalid }
        let result: PhoneAction
        switch action {
        case "tap":
            guard let x, let y, (0.02...0.98).contains(x), (0.06...0.94).contains(y)
            else { throw PlanStream.Failure.invalid }
            result = .tap(x: x, y: y)
        case "scroll_down", "scroll_up":
            let start = action == "scroll_down" ? 0.72 : 0.32
            result = .swipe(fromX: 0.5, fromY: start, toX: 0.5, toY: 1.04-start, duration: 0.45)
        case "swipe_left", "swipe_right":
            guard horizontal, let swipe = (action == "swipe_left" ? LiveShortcut.left : .right).swipe
            else { throw PlanStream.Failure.invalid }
            result = swipe
        case "type":
            guard let text, goal.contains(text) else { throw PlanStream.Failure.invalid }
            result = .typeText(text)
        default: throw PlanStream.Failure.invalid
        }
        guard result.inputValidationError == nil else { throw PlanStream.Failure.invalid }
        return result
    }
}
