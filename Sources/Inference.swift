import Foundation

struct CloudRunner {
    var session: URLSession = .shared
    func summarize(segments: [Segment], progress: @escaping @Sendable (String) -> Void) async throws -> (String, [ActionItem]) {
        let apiKey = try APIKeys.openRouter.read()
        var chunks: [[Segment]] = []; var current: [Segment] = []; var length = 0
        for segment in segments {
            if length + segment.text.count > 4500 && !current.isEmpty { chunks.append(current); current = []; length = 0 }
            current.append(segment); length += segment.text.count
        }
        if !current.isEmpty { chunks.append(current) }
        var notes: [String] = []; var tasks: [ActionItem] = []
        for (i, chunk) in chunks.enumerated() {
            try Task.checkCancellation(); progress("Составляю итоги: часть \(i + 1) из \(chunks.count)…")
            let transcript = chunk.map(\.text).joined(separator: "\n")
            let output = try await OpenRouterClient(session: session).complete(transcript: transcript, key: apiKey)
            guard let first = output.firstIndex(of: "{"), let last = output.lastIndex(of: "}"), first <= last,
                  let data = String(output[first...last]).data(using: .utf8),
                  let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw LocalFailure(message: "Модель не завершила итоги. Текст сохранён; повторите обработку.")
            }
            guard ["summary", "decisions", "completed", "tasks"].allSatisfy({ object[$0] is [String] }) else { throw LocalFailure(message: "Модель вернула неверный формат итогов. Текст сохранён.") }
            let facts = object["summary"] as? [String] ?? []
            let decisions = object["decisions"] as? [String] ?? []
            let completed = object["completed"] as? [String] ?? []
            let extractedTasks = object["tasks"] as? [String] ?? []
            let part = facts + decisions.map {"Решили: " + $0} + completed.map {"Сделано: " + $0}
            tasks.append(contentsOf: extractedTasks.filter {!$0.isEmpty}.map {ActionItem(text: $0, sourceTime: chunk.first?.start ?? 0)})
            if !part.isEmpty { notes.append((chunks.count > 1 ? "Фрагмент с \(timeLabel(chunk.first?.start ?? 0))\n" : "") + part.map {"• " + $0}.joined(separator: "\n")) }
        }
        guard !notes.isEmpty || !tasks.isEmpty else { throw LocalFailure(message: "Модель не составила структурированные итоги. Текст разговора сохранён; можно повторить обработку.") }
        return (notes.joined(separator: "\n\n"), tasks)
    }
}
func timeLabel(_ seconds: Double) -> String {
    let total = max(0, Int(seconds))
    return String(format: "%02d:%02d", total / 60, total % 60)
}
