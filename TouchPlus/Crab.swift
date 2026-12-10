import AppKit

// MARK: - Pixel crab

enum CrabMood { case idle, working, waiting, asking }

/// A tiny pixel-art crab in Claude orange, drawn in code (no image files).
enum Crab {
    static let orange = NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)   // #D97757

    // X = shell, E = eye, . = empty. All frames are 12×7.
    private static let body = [
        "..XXXXXXXX..",
        "..XEXXXXEX..",
        "XXXXXXXXXXXX",
        "X.XXXXXXXX.X",
        "..XXXXXXXX..",
    ]
    private static let blink = [
        "..XXXXXXXX..",
        "..XXXXXXXX..",
        "XXXXXXXXXXXX",
        "X.XXXXXXXX.X",
        "..XXXXXXXX..",
    ]
    private static let wave = [   // right claw up
        "..XXXXXXXX.X",
        "..XEXXXXEXXX",
        "XXXXXXXXXX..",
        "X.XXXXXXXX..",
        "..XXXXXXXX..",
    ]
    private static let legsA = ["..X.X..X.X..", ".X.X....X.X."]
    private static let legsB = [".X.X....X.X.", "..X.X..X.X.."]

    /// frame: animation counter, advanced by the caller.
    static func image(mood: CrabMood, frame: Int, height: CGFloat = 24) -> NSImage {
        var rows: [String]
        var lift = 0
        switch mood {
        case .working:
            rows = body + (frame % 2 == 0 ? legsA : legsB)            // scuttling
        case .waiting:
            rows = (frame % 2 == 0 ? wave : body) + legsA              // waving
        case .asking:
            rows = wave + legsA
            lift = frame % 2                                           // hopping
        case .idle:
            rows = (frame % 12 == 0 ? blink : body) + legsA            // occasional blink
        }
        let px = floor(height / 8)
        let size = NSSize(width: px * 12, height: px * 8)
        let img = NSImage(size: size, flipped: true) { _ in
            for (y, row) in rows.enumerated() {
                for (x, ch) in row.enumerated() where ch != "." {
                    (ch == "E" ? NSColor.black : orange).setFill()
                    NSRect(x: CGFloat(x) * px, y: CGFloat(y + 1 - lift) * px, width: px, height: px).fill()
                }
            }
            return true
        }
        img.isTemplate = false
        return img
    }
}

// MARK: - Claude Code session status

/// Reads the newest Claude Code transcript (~/.claude/projects/*/*.jsonl) and guesses what Claude is doing.
enum ClaudeStatus {
    struct Result { let mood: CrabMood; let text: String? }

    static func current() -> Result {
        guard let (url, modified) = newestTranscript() else { return Result(mood: .idle, text: nil) }
        let age = Date().timeIntervalSince(modified)
        guard age < 15 * 60, let last = lastMessage(url) else { return Result(mood: .idle, text: nil) }

        let type = last["type"] as? String
        let message = last["message"] as? [String: Any]
        let content = message?["content"] as? [[String: Any]] ?? []
        let toolNames = content.compactMap { $0["type"] as? String == "tool_use" ? $0["name"] as? String : nil }

        if type == "assistant" {
            if toolNames.contains("AskUserQuestion") {
                return Result(mood: .asking, text: "Claude питає тебе: глянь у чат 👀")
            }
            if message?["stop_reason"] as? String == "end_turn" || toolNames.isEmpty {
                return Result(mood: .waiting, text: "Claude відповів, твоя черга 💬")
            }
            if age < 30 { return Result(mood: .working, text: "Claude працює") }
            return Result(mood: .asking, text: "Claude чекає: може, треба дозвіл")
        }
        if type == "user", age < 120 {
            return Result(mood: .working, text: "Claude думає")
        }
        return Result(mood: .idle, text: nil)
    }

    private static func newestTranscript() -> (URL, Date)? {
        let fm = FileManager.default
        let root = fm.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        guard let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return nil }
        var best: (URL, Date)?
        for dir in dirs {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for f in files where f.pathExtension == "jsonl" {
                guard let d = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { continue }
                if best == nil || d > best!.1 { best = (f, d) }
            }
        }
        return best
    }

    /// Last main-thread user/assistant entry; reads only the tail of the file.
    private static func lastMessage(_ url: URL) -> [String: Any]? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: end > 256_000 ? end - 256_000 : 0)
        guard let data = try? h.readToEnd(), let text = String(data: data, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n").reversed() {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let t = obj["type"] as? String, t == "user" || t == "assistant",
                  (obj["isSidechain"] as? Bool) != true else { continue }
            return obj
        }
        return nil
    }
}

// MARK: - Tips

enum Tips {
    static let all = [
        "Cmd+Shift+5: запис екрана 🎥",
        "Ctrl+Cmd+Q: блокування 🔒",
        "Спитай Claude «як п'ятирічному»",
        "Час попити води 💧",
        "Розімни плечі 🙆",
        "Cmd+Space, 2+2: калькулятор",
        "Claude зробить таблицю 📊",
        "Краби ходять боком 🦀",
        "Ctrl+Cmd+Space: емодзі 😎",
        "Claude складе план тижня 🗓",
        "Option у меню: приховане",
        "Глянь удалину 20 секунд 👀",
        "Shift+Cmd: зміна мови ✨",
        "Кинь файл у чат Claude 📎",
        "У восьминога три серця 🐙",
        "Cmd+`: між вікнами",
        "Claude вичитає текст ✍️",
        "Option+клік Wi‑Fi: деталі 📶",
        "Cmd+Option+Esc: зависло",
        "Мед не псується віками 🍯",
        "Claude придумає назву 💡",
        "Пробіл у Finder: перегляд",
    ]
    private static var order = all.shuffled()
    private static var index = 0

    static func next() -> String {
        if index >= order.count { order = all.shuffled(); index = 0 }
        defer { index += 1 }
        return order[index]
    }
}

// MARK: - Exchange rates (National Bank of Poland, table A)

enum Rates {
    /// Calls back on the main thread with (EUR→PLN, USD→PLN); nil values on failure.
    static func fetch(_ done: @escaping (Double?, Double?) -> Void) {
        let group = DispatchGroup()
        var eur: Double?, usd: Double?
        for (code, assign) in [("eur", { eur = $0 }), ("usd", { usd = $0 })] as [(String, (Double?) -> Void)] {
            group.enter()
            let url = URL(string: "https://api.nbp.pl/api/exchangerates/rates/a/\(code)/?format=json")!
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            URLSession.shared.dataTask(with: req) { data, _, _ in
                let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                let mid = ((json?["rates"] as? [[String: Any]])?.first?["mid"] as? NSNumber)?.doubleValue
                DispatchQueue.main.async { assign(mid); group.leave() }
            }.resume()
        }
        group.notify(queue: .main) { done(eur, usd) }
    }
}

// MARK: - Ask Claude about the clipboard

enum ClipboardAsk: CaseIterable {
    case translate, explain, fix, ask

    var title: String {
        switch self {
        case .translate: return "🌍 Переклади"
        case .explain:   return "💡 Поясни"
        case .fix:       return "✍️ Виправ"
        case .ask:       return "💬 Спитати"
        }
    }

    private var prefix: String {
        switch self {
        case .translate: return "Переклади українською (а якщо текст український, то англійською):\n\n"
        case .explain:   return "Поясни простими словами:\n\n"
        case .fix:       return "Виправ помилки в тексті, збережи стиль і мову:\n\n"
        case .ask:       return ""
        }
    }

    /// Opens a new claude.ai chat with the prompt pre-filled. Returns false if the clipboard has no text.
    func open() -> Bool {
        guard var text = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return false }
        if text.count > 3000 { text = String(text.prefix(3000)) + "…" }   // keep the URL a sane length
        var c = URLComponents(string: "https://claude.ai/new")!
        c.queryItems = [URLQueryItem(name: "q", value: prefix + text)]
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")  // "+" would become a space
        guard let url = c.url else { return false }
        NSWorkspace.shared.open(url)
        return true
    }
}
