import Darwin
import Foundation

/// What kind of thing is using the battery.
enum OwnerKind: String, Codable {
    /// An AI assistant or coding agent, with everything it launched.
    case agent
    /// A normal app, with its helper processes.
    case app
    /// A background process that doesn't belong to an app.
    case process
    /// Many small processes added together.
    case other
}

/// The app or agent a process is counted under.
struct ProcessOwner: Equatable {
    let key: String
    let name: String
    let kind: OwnerKind
    /// The app bundle, for the icon and for quitting. Nil for command-line tools.
    let bundlePath: String?

    static let other = ProcessOwner(key: "other", name: "Other background tasks", kind: .other, bundlePath: nil)
}

/// One AI tool Overdrive knows how to recognise.
struct AgentRule {
    let id: String
    let name: String
    /// App names as they appear in Applications, lowercased and without ".app".
    var apps: [String] = []
    /// Command-line program names, lowercased.
    var commands: [String] = []
    /// Text that appears in the program's path or its arguments, lowercased. Used for tools
    /// that run under `node`, `python` and the like, or under a version-numbered file name.
    var mentions: [String] = []

    var owner: ProcessOwner { ProcessOwner(key: "agent:" + id, name: name, kind: .agent, bundlePath: nil) }

    /// Desktop apps first, then command-line tools. Each tool is matched by the name of its
    /// app or program, so new versions keep working without an update.
    static let all: [AgentRule] = [
        AgentRule(id: "chatgpt", name: "ChatGPT", apps: ["chatgpt"]),
        AgentRule(id: "atlas", name: "ChatGPT Atlas", apps: ["chatgpt atlas"]),
        AgentRule(id: "claude", name: "Claude", apps: ["claude"]),
        AgentRule(id: "claude-code", name: "Claude Code", commands: ["claude"],
                  mentions: ["@anthropic-ai/claude-code", "/claude/versions/", "/.claude/local/", "claude-code/cli"]),
        AgentRule(id: "codex", name: "Codex", apps: ["codex"], commands: ["codex"],
                  mentions: ["@openai/codex", "codex-aarch64-apple-darwin", "codex-x86_64-apple-darwin"]),
        AgentRule(id: "cursor", name: "Cursor", apps: ["cursor"], commands: ["cursor-agent"], mentions: ["cursor-agent"]),
        AgentRule(id: "windsurf", name: "Windsurf", apps: ["windsurf"]),
        AgentRule(id: "copilot", name: "GitHub Copilot", apps: ["github copilot for xcode", "github copilot"],
                  commands: ["copilot"], mentions: ["@github/copilot"]),
        AgentRule(id: "ms-copilot", name: "Microsoft Copilot", apps: ["copilot", "microsoft copilot"]),
        AgentRule(id: "gemini", name: "Gemini", apps: ["gemini"], commands: ["gemini"],
                  mentions: ["@google/gemini-cli", "gemini-cli/"]),
        AgentRule(id: "antigravity", name: "Antigravity", apps: ["antigravity"]),
        AgentRule(id: "perplexity", name: "Perplexity", apps: ["perplexity"]),
        AgentRule(id: "comet", name: "Comet", apps: ["comet"]),
        AgentRule(id: "ollama", name: "Ollama", apps: ["ollama"], commands: ["ollama", "llama-server"]),
        AgentRule(id: "lm-studio", name: "LM Studio", apps: ["lm studio"], commands: ["lms"]),
        AgentRule(id: "jan", name: "Jan", apps: ["jan"]),
        AgentRule(id: "msty", name: "Msty", apps: ["msty"]),
        AgentRule(id: "kiro", name: "Kiro", apps: ["kiro"]),
        AgentRule(id: "trae", name: "Trae", apps: ["trae"]),
        AgentRule(id: "goose", name: "Goose", apps: ["goose"], commands: ["goose", "goosed"]),
        AgentRule(id: "aider", name: "Aider", commands: ["aider"], mentions: ["/bin/aider", "aider-chat", "-m aider"]),
        AgentRule(id: "opencode", name: "OpenCode", commands: ["opencode"], mentions: ["opencode-ai"]),
        AgentRule(id: "amp", name: "Amp", commands: ["amp"], mentions: ["@sourcegraph/amp"]),
        AgentRule(id: "qwen", name: "Qwen Code", commands: ["qwen"], mentions: ["@qwen-code/qwen-code"]),
        AgentRule(id: "crush", name: "Crush", commands: ["crush"]),
        AgentRule(id: "droid", name: "Droid", commands: ["droid"]),
        AgentRule(id: "grok", name: "Grok", apps: ["grok"]),
        AgentRule(id: "deepseek", name: "DeepSeek", apps: ["deepseek"]),
        AgentRule(id: "le-chat", name: "Le Chat", apps: ["le chat"]),
        AgentRule(id: "poe", name: "Poe", apps: ["poe"]),
    ]

    /// Programs that run other people's scripts, so their arguments say what they really are.
    private static let interpreters: Set<String> = ["node", "bun", "deno", "python", "python3", "ruby", "npx", "uv", "uvx"]

    private static let byApp: [String: AgentRule] = {
        var table: [String: AgentRule] = [:]
        for rule in all { for app in rule.apps where table[app] == nil { table[app] = rule } }
        return table
    }()

    private static let byCommand: [String: AgentRule] = {
        var table: [String: AgentRule] = [:]
        for rule in all { for command in rule.commands where table[command] == nil { table[command] = rule } }
        return table
    }()

    static func forApp(named name: String) -> AgentRule? {
        byApp[name.lowercased()]
    }

    /// Recognises a command-line agent from its program name, its path, or (for scripts) its arguments.
    static func forCommand(name: String, path: String, arguments: () -> [String]) -> AgentRule? {
        let name = name.lowercased()
        if let rule = byCommand[name] { return rule }
        let path = path.lowercased()
        if let rule = all.first(where: { rule in rule.mentions.contains { path.contains($0) } }) { return rule }
        let isInterpreter = interpreters.contains(name) || name.hasPrefix("python") || name.hasPrefix("node")
        guard isInterpreter else { return nil }
        let line = arguments().joined(separator: " ").lowercased()
        guard !line.isEmpty else { return nil }
        return all.first { rule in
            rule.mentions.contains { line.contains($0) }
                // "node /opt/homebrew/bin/gemini" and friends: the script is named after the tool.
                || rule.commands.contains { line.contains("/bin/" + $0 + " ") || line.hasSuffix("/bin/" + $0) }
        }
    }
}

/// Works out which app or agent every process belongs to. Used only from the battery
/// sampler's queue.
///
/// The rules, nearest match first:
/// 1. The process, or the nearest process that started it, is an AI agent: it counts toward
///    that agent. So a build that Claude Code kicked off counts as Claude Code, not Terminal.
/// 2. Otherwise the nearest one that lives inside an app counts: helpers under their app,
///    and things run in a terminal under that terminal.
/// 3. Otherwise, the app macOS holds responsible for it counts. That is how the separate
///    processes that draw Safari's pages end up under Safari.
/// 4. Otherwise it's a background process, listed under its own name.
final class ProcessCatalog {
    /// What is known about one process.
    struct Identity {
        let pid: pid_t
        let parent: pid_t
        /// The program's file name, like "Google Chrome Helper (Renderer)".
        let name: String
        /// The outermost ".app" the program lives in.
        let appPath: String?
        let agent: AgentRule?
    }

    struct Resolved {
        let owner: ProcessOwner
        /// The process's own name, for the breakdown under its owner.
        let processName: String
        /// True when the process itself is the agent or app, not something it started.
        let isRoot: Bool
    }

    private var resolved: [pid_t: (start: UInt64, value: Resolved)] = [:]
    private var identities: [pid_t: Identity] = [:]
    private var appNames: [String: String] = [:]

    /// The owner of a process. `start` is when the process began, which tells a reused
    /// process ID apart from the process that had it before.
    func resolve(pid: pid_t, start: UInt64) -> Resolved {
        if let cached = resolved[pid], cached.start == start { return cached.value }
        identities[pid] = nil
        let value = work(out: pid)
        resolved[pid] = (start, value)
        return value
    }

    /// Forgets processes that have exited.
    func prune(keeping alive: Set<pid_t>) {
        if resolved.count > alive.count + 64 {
            resolved = resolved.filter { alive.contains($0.key) }
        }
        if identities.count > alive.count + 64 {
            identities = identities.filter { alive.contains($0.key) }
        }
    }

    private func work(out pid: pid_t) -> Resolved {
        let own = identity(pid)
        var chain = [own]
        var parent = own.parent
        // Follow the chain of who started whom, stopping at launchd.
        while parent > 1, chain.count < 16 {
            let next = identity(parent)
            chain.append(next)
            if next.parent == parent { break }
            parent = next.parent
        }

        if let match = chain.first(where: { $0.agent != nil }), let rule = match.agent {
            let owner = ProcessOwner(key: rule.owner.key, name: rule.name, kind: .agent, bundlePath: match.appPath)
            return Resolved(owner: owner, processName: own.name, isRoot: match.pid == pid)
        }
        if let match = chain.first(where: { $0.appPath != nil }), let appPath = match.appPath {
            let owner = ProcessOwner(key: appPath, name: appName(appPath), kind: .app, bundlePath: appPath)
            return Resolved(owner: owner, processName: own.name, isRoot: own.appPath == appPath)
        }
        if let responsible = Self.responsibleProcess?(pid), responsible > 1, responsible != pid {
            let host = identity(responsible)
            if let rule = host.agent {
                let owner = ProcessOwner(key: rule.owner.key, name: rule.name, kind: .agent, bundlePath: host.appPath)
                return Resolved(owner: owner, processName: own.name, isRoot: false)
            }
            if let appPath = host.appPath {
                let owner = ProcessOwner(key: appPath, name: appName(appPath), kind: .app, bundlePath: appPath)
                return Resolved(owner: owner, processName: own.name, isRoot: false)
            }
        }
        let owner = ProcessOwner(key: "process:" + own.name, name: own.name, kind: .process, bundlePath: nil)
        return Resolved(owner: owner, processName: own.name, isRoot: true)
    }

    /// How many steps of "started by" lie between a process and the system. A process is
    /// always deeper than whatever started it.
    func depth(of pid: pid_t) -> Int {
        var depth = 0
        var current = pid
        while current > 1, depth < 32 {
            let parent = identity(current).parent
            if parent == current { break }
            current = parent
            depth += 1
        }
        return depth
    }

    private func identity(_ pid: pid_t) -> Identity {
        let info = Self.shortInfo(pid)
        // A process that started something may have exited and its ID been reused since.
        if let cached = identities[pid], cached.parent == info.parent { return cached }

        let path = Self.path(pid)
        let components = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var appPath: String?
        if let index = components.firstIndex(where: { $0.hasSuffix(".app") }) {
            appPath = "/" + components[...index].joined(separator: "/")
        }
        let name = components.last ?? info.name

        var agent: AgentRule?
        if let appPath {
            agent = AgentRule.forApp(named: Self.bundleName(appPath))
        } else if !name.isEmpty {
            agent = AgentRule.forCommand(name: name, path: path) { Self.arguments(of: pid) }
            // A tool installed under a version number is still launched by its own name.
            if agent == nil, !info.name.isEmpty, info.name != name {
                agent = AgentRule.forCommand(name: info.name, path: "") { [] }
            }
        }
        let identity = Identity(pid: pid, parent: info.parent, name: name.isEmpty ? "Process \(pid)" : name, appPath: appPath, agent: agent)
        identities[pid] = identity
        return identity
    }

    private func appName(_ appPath: String) -> String {
        if let cached = appNames[appPath] { return cached }
        var name = FileManager.default.displayName(atPath: appPath)
        if name.hasSuffix(".app") { name.removeLast(4) }
        if name.isEmpty { name = Self.bundleName(appPath) }
        appNames[appPath] = name
        return name
    }

    /// "/Applications/Cursor.app" → "Cursor"
    private static func bundleName(_ appPath: String) -> String {
        var name = (appPath as NSString).lastPathComponent
        if name.hasSuffix(".app") { name.removeLast(4) }
        return name
    }

    // MARK: - Asking the system

    private typealias ResponsibleFunction = @convention(c) (pid_t) -> pid_t

    /// Asks macOS which app it holds responsible for a process. The function isn't in the
    /// public headers, so it's looked up at run time; if it's missing, those processes are
    /// simply listed under their own names.
    private static let responsibleProcess: ResponsibleFunction? = {
        // -2 is RTLD_DEFAULT: search everything already loaded.
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: ResponsibleFunction.self)
    }()

    /// The process that started `pid`, or 0 if it can't be told.
    static func parent(of pid: pid_t) -> pid_t { shortInfo(pid).parent }

    /// The short name of any process, like "zsh".
    static func shortName(of pid: pid_t) -> String { shortInfo(pid).name }

    private static func path(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return "" }
        return String(cString: buffer)
    }

    /// The parent and short name of any process, including ones owned by the system.
    private static func shortInfo(_ pid: pid_t) -> (parent: pid_t, name: String) {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return (0, "") }
        let name = withUnsafeBytes(of: info.pbsi_comm) { raw -> String in
            let bytes = raw.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
        return (pid_t(info.pbsi_ppid), name)
    }

    /// The first few command-line arguments of one of the user's own processes.
    static func arguments(of pid: pid_t, limit: Int = 6) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        size = min(size, buffer.count)

        // Layout: argument count, the program's path, padding, then each argument.
        let count = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }
        var arguments: [String] = []
        while index < size, arguments.count < min(Int(count), limit) {
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            arguments.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return arguments
    }
}
