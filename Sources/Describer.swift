import Foundation

enum GroupKind { case app, tool, claude, system, process }

struct Member: Identifiable {
    let pid: pid_t
    let start: UInt64
    let name: String
    let cpu: Double?
    let mem: UInt64?
    let lockReason: String?
    var id: String { "pid-\(pid)-\(start)" }
}

/// Una fila de la lista: una app con sus ayudantes, una herramienta con sus procesos
/// hijos, una sesión de Claude Code, una familia de procesos del sistema o un proceso suelto.
struct ProcGroup: Identifiable {
    let id: String
    var title: String
    let kind: GroupKind
    var members: [Member]
    var rootPid: pid_t
    var rootStart: UInt64
    var cpu: Double = 0
    var cpuKnown = false
    var mem: UInt64 = 0
    var notes: [String] = []
    var lockReason: String?      // por qué no se ofrece detenerlo
    var warning: String?         // aviso que se muestra al confirmar
    var claudeSession: String?   // nombre del worktree o carpeta de la sesión de Claude
    var bundlePath: String?
    var ports: [Int] = []
    var exePath = ""           // ejecutable del proceso principal (para la explicación con IA)
    var command: [String] = [] // su comando, solo en procesos propios

    var subtitle: String {
        var parts: [String] = []
        if ports.count == 1 { parts.append("puerto \(ports[0])") }
        if ports.count > 1 { parts.append("puertos " + ports.prefix(3).map(String.init).joined(separator: ", ")) }
        if members.count > 1 { parts.append("\(members.count) procesos") }
        parts.append(contentsOf: notes)
        if members.count == 1 { parts.append("pid \(rootPid)") }
        return parts.joined(separator: " · ")
    }
}

struct ToolLabel: Equatable {
    var name: String
    var strong: Bool   // herramienta reconocida: sus procesos hijos se muestran bajo ella
}

/// Convierte la lista cruda de procesos en filas con nombres que se entienden.
enum Describer {
    static let home = NSHomeDirectory()

    // MARK: - Qué no se puede detener

    static func lockReason(path: String, name: String, uid: uid_t, myUid: uid_t,
                           pid: pid_t, selfPid: pid_t) -> String? {
        if pid <= 1 { return "Proceso del sistema" }
        let userApp = path.contains("/Applications/") && path.contains(".app/")
        let systemPath = !userApp && Config.systemPrefixes.contains { path.hasPrefix($0) }
        let system = systemPath || Config.systemNames.contains(name)
        if uid != myUid { return system || uid < 500 ? "Proceso del sistema" : "No es tuyo (corre como otro usuario)" }
        if pid == selfPid { return "Es este monitor (para cerrarlo usa Salir)" }
        if system { return "Proceso del sistema" }
        return nil
    }

    // MARK: - Nombres

    /// La app de más afuera en la ruta: ".../Claude.app/Contents/Frameworks/Claude Helper.app/..." da ".../Claude.app".
    static func outerBundle(_ path: String) -> String? {
        guard let r = path.range(of: ".app/") else { return nil }
        return String(path[..<r.lowerBound]) + ".app"
    }

    static func bundleName(_ bundle: String) -> String {
        ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    /// Familia de un proceso del sistema ("Spotlight" para mds, mdworker, etc.).
    static func family(_ name: String) -> String? {
        if let f = Config.families[name] { return f }
        if name.hasPrefix("mdworker") || name.hasPrefix("spotlightknowledged") || name.hasPrefix("corespotlight") { return "Spotlight" }
        if name.hasPrefix("XProtect") || name.hasPrefix("Xprotect") { return "XProtect" }
        return nil
    }

    static func worktree(in s: String) -> String? {
        guard let r = s.range(of: "/.claude/worktrees/") else { return nil }
        let name = s[r.upperBound...].split(separator: "/").first.map(String.init)
        return (name?.isEmpty ?? true) ? nil : name
    }

    /// Nombre del proyecto: el worktree si corre en uno; si no, la carpeta de trabajo.
    static func project(cwd: String?, args: [String]) -> String? {
        if let c = cwd, let w = worktree(in: c) { return w }
        for a in args { if let w = worktree(in: a) { return w } }
        guard let c = cwd, c != "/", c != home, !c.isEmpty else { return nil }
        return (c as NSString).lastPathComponent
    }

    static func isClaudeCLI(_ p: ProcInfo) -> Bool {
        let exe = p.exeName.lowercased()
        if exe == "claude" && !p.path.hasPrefix("/Applications/Claude.app/Contents/MacOS/") { return true }
        if p.path.contains("/claude/versions/") { return true }
        if p.args.prefix(3).contains(where: { $0.contains("@anthropic-ai/claude-code") }) { return true }
        return false
    }

    /// Node cambia el título de algunos procesos y deja todo en el primer argumento
    /// ("npm exec next dev -p 9031"). Aquí se vuelve a separar en palabras.
    static func normalizeArgs(_ args: [String]) -> [String] {
        var a = args.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if let first = a.first, !first.hasPrefix("/"), first.contains(" ") {
            a = first.split(separator: " ").map(String.init) + a.dropFirst()
        }
        return a
    }

    private static let valueFlags: Set<String> = [
        "-r", "--require", "--import", "--loader", "--experimental-loader", "-C", "--conditions",
        "--title", "--inspect-port", "--env-file", "--cwd", "--tsconfig",
    ]
    private static let toolAlias: [String: String] = [
        "firebase-tools": "firebase", "typescript": "tsc", "@playwright/test": "playwright",
        "playwright-core": "playwright",
    ]

    private static func stripExt(_ s: String) -> String {
        for ext in [".js", ".mjs", ".cjs", ".ts", ".mts"] where s.hasSuffix(ext) {
            return String(s.dropLast(ext.count))
        }
        return s
    }

    private static func isBareWord(_ s: String) -> Bool {
        guard let f = s.unicodeScalars.first, CharacterSet.lowercaseLetters.contains(f),
              s.count >= 2, s.count <= 24 else { return false }
        let ok = CharacterSet.lowercaseLetters.union(.decimalDigits).union(CharacterSet(charactersIn: ":_-"))
        return s.unicodeScalars.allSatisfy { ok.contains($0) }
    }

    private static func subcommand(_ rest: [String]) -> String {
        guard let f = rest.first, isBareWord(f) else { return "" }
        return " " + f
    }

    /// De la ruta de un script saca la herramienta: ".../node_modules/.bin/next" da "next".
    static func packageTool(_ script: String) -> String? {
        let parts = script.split(separator: "/").map(String.init)
        guard let last = parts.last else { return nil }
        let parent = parts.count >= 2 ? parts[parts.count - 2] : ""
        if let r = script.range(of: "/node_modules/", options: .backwards) {
            let tail = script[r.upperBound...].split(separator: "/").map(String.init)
            guard let first = tail.first else { return nil }
            if first == ".bin", tail.count >= 2 { return stripExt(tail[1]) }
            let pkg = first.hasPrefix("@") && tail.count >= 2 ? first + "/" + tail[1] : first
            if parent == "bin", tail.count > 2 { return stripExt(last) }
            return toolAlias[pkg] ?? pkg
        }
        if parent == "bin" || parent == ".bin" { return stripExt(last) }
        return nil
    }

    private static func runnerLabel(_ runner: String, _ rest: [String]) -> ToolLabel {
        let words = Array(rest.drop { $0.hasPrefix("-") })
        guard let sub = words.first else { return ToolLabel(name: runner, strong: false) }
        func tool(_ w: [String]) -> ToolLabel? {
            let clean = Array(w.drop { $0.hasPrefix("-") })
            guard var name = clean.first else { return nil }
            if let at = name.lastIndex(of: "@"), at != name.startIndex { name = String(name[..<at]) }
            return ToolLabel(name: (toolAlias[name] ?? name) + subcommand(Array(clean.dropFirst())), strong: true)
        }
        if ["npx", "pnpx", "bunx"].contains(runner) { return tool(words) ?? ToolLabel(name: runner, strong: false) }
        switch sub {
        case "exec", "x", "dlx":
            return tool(Array(words.dropFirst())) ?? ToolLabel(name: "\(runner) \(sub)", strong: false)
        case "run", "run-script":
            let script = words.count > 1 ? " " + words[1] : ""
            return ToolLabel(name: "\(runner) run\(script)", strong: false)
        default:
            return ToolLabel(name: "\(runner) \(sub)", strong: false)
        }
    }

    /// Nombre entendible de un proceso que no es una app: "next dev", "vitest run", "tsc".
    static func toolLabel(exe: String, args rawArgs: [String]) -> ToolLabel {
        let args = normalizeArgs(rawArgs)
        let exeLower = exe.lowercased()
        let first = args.first ?? exe
        let base0 = (first as NSString).lastPathComponent

        if Config.packageRunners.contains(base0) { return runnerLabel(base0, Array(args.dropFirst())) }

        if Config.jsRuntimes.contains(exeLower) {
            // Título cambiado por el propio proceso: "next-server (v15.5.31)".
            let rawFirst = (rawArgs.first ?? "").trimmingCharacters(in: .whitespaces)
            let retitled = !rawFirst.hasPrefix("/") && rawFirst.contains(" ")
            if !first.hasPrefix("/"), retitled || !Config.jsRuntimes.contains(base0.lowercased()) {
                let title = args.joined(separator: " ")
                return ToolLabel(name: title.contains("vitest") ? "vitest" : title, strong: false)
            }
            var rest = Array(args.dropFirst())
            var script: String?
            while let a = rest.first {
                rest.removeFirst()
                if ["-e", "--eval", "-p", "--print"].contains(a) { return ToolLabel(name: "\(exe) -e", strong: false) }
                if valueFlags.contains(a) { if !rest.isEmpty { rest.removeFirst() }; continue }
                if a.hasPrefix("-") { continue }
                script = a
                break
            }
            guard let script else { return ToolLabel(name: exe, strong: false) }
            let scriptBase = (script as NSString).lastPathComponent
            let runners = ["npm-cli.js": "npm", "npx-cli.js": "npx", "pnpm.cjs": "pnpm", "pnpm.js": "pnpm",
                           "yarn.js": "yarn", "yarn.cjs": "yarn"]
            if let runner = runners[scriptBase] { return runnerLabel(runner, rest) }
            if Config.packageRunners.contains(scriptBase) { return runnerLabel(scriptBase, rest) }
            if let tool = packageTool(script) {
                return ToolLabel(name: tool + subcommand(rest), strong: true)
            }
            return ToolLabel(name: "\(exe) \(scriptBase)", strong: false)
        }

        if exeLower.hasPrefix("python") {
            var rest = Array(args.dropFirst())
            while let a = rest.first {
                rest.removeFirst()
                if a == "-m", let module = rest.first { return ToolLabel(name: module + subcommand(Array(rest.dropFirst())), strong: true) }
                if a == "-c" { return ToolLabel(name: "python -c", strong: false) }
                if a.hasPrefix("-") { continue }
                return ToolLabel(name: "python " + (a as NSString).lastPathComponent, strong: false)
            }
            return ToolLabel(name: "python", strong: false)
        }

        if exeLower == "java" {
            if let i = args.firstIndex(of: "-jar"), i + 1 < args.count {
                return ToolLabel(name: "java " + (args[i + 1] as NSString).lastPathComponent, strong: false)
            }
            return ToolLabel(name: "java", strong: false)
        }

        if Config.shells.contains(exeLower) {
            var rest = Array(args.dropFirst())
            while let a = rest.first {
                rest.removeFirst()
                if a == "-c" { return ToolLabel(name: "\(exe) -c", strong: false) }
                if a.hasPrefix("-") { continue }
                return ToolLabel(name: "\(exe) " + (a as NSString).lastPathComponent, strong: false)
            }
            return ToolLabel(name: exe, strong: false)
        }

        return ToolLabel(name: exe, strong: false)
    }

    // MARK: - Agrupación

    static func build(procs: [ProcInfo], myUid: uid_t, selfPid: pid_t) -> [ProcGroup] {
        var byPid: [pid_t: ProcInfo] = [:]
        byPid.reserveCapacity(procs.count)
        for p in procs { byPid[p.pid] = p }

        var locks: [pid_t: String] = [:]
        var claude = Set<pid_t>()
        var apps: [String: [ProcInfo]] = [:]
        var eligible: [pid_t: ToolLabel] = [:]
        var system: [String: [ProcInfo]] = [:]

        for p in procs {
            let lock = p.cached ? p.lock
                : lockReason(path: p.path, name: p.exeName, uid: p.uid, myUid: myUid, pid: p.pid, selfPid: selfPid)
            if let lock { locks[p.pid] = lock }
            if p.uid == myUid, lock == nil, isClaudeCLI(p) {
                claude.insert(p.pid)
            } else if let b = outerBundle(p.path) {
                apps[b, default: []].append(p)
            } else if let r = p.responsible, let rp = byPid[r], !isClaudeCLI(rp), let b = outerBundle(rp.path) {
                apps[b, default: []].append(p)
            } else if p.uid == myUid, lock == nil {
                eligible[p.pid] = p.label ?? toolLabel(exe: p.exeName, args: p.args)
            } else {
                let name = p.exeName
                system[family(name) ?? (p.path.isEmpty ? name : p.path), default: []].append(p)
            }
        }

        func member(_ p: ProcInfo, _ name: String) -> Member {
            Member(pid: p.pid, start: p.start, name: name, cpu: p.cpu, mem: p.mem, lockReason: locks[p.pid])
        }
        func sessionName(_ c: ProcInfo) -> String {
            project(cwd: c.cwd, args: []) ?? "carpeta sin nombre"
        }
        /// Sesión de Claude a la que pertenece: por un proceso `claude` más arriba o por correr en un worktree.
        func claudeSession(of p: ProcInfo) -> String? {
            var cur = p
            for _ in 0..<32 {
                guard let parent = byPid[cur.ppid], parent.pid != cur.pid else { break }
                if claude.contains(parent.pid) { return sessionName(parent) }
                cur = parent
            }
            if let c = p.cwd, let w = worktree(in: c) { return w }
            for a in p.args { if let w = worktree(in: a) { return w } }
            return nil
        }
        func finish(_ g: inout ProcGroup) {
            var cpu = 0.0, known = false, mem: UInt64 = 0
            for m in g.members {
                if let c = m.cpu { cpu += c; known = true }
                mem += m.mem ?? 0
            }
            g.cpu = cpu; g.cpuKnown = known; g.mem = mem
            g.members.sort { ($0.cpu ?? 0, $0.mem ?? 0) > ($1.cpu ?? 0, $1.mem ?? 0) }
        }

        var groups: [ProcGroup] = []

        // Apps con sus ayudantes.
        for (bundle, ps) in apps {
            let pids = Set(ps.map(\.pid))
            let mains = ps.filter { $0.path.hasPrefix(bundle + "/Contents/MacOS/") && !pids.contains($0.ppid) }
            let main = (mains.isEmpty ? ps : mains).min { $0.pid < $1.pid }!
            let name = bundleName(bundle)
            var g = ProcGroup(id: "app-\(bundle)", title: name, kind: .app,
                              members: ps.map { member($0, $0.exeName) },
                              rootPid: main.pid, rootStart: main.start)
            g.bundlePath = bundle
            g.exePath = main.path
            g.lockReason = locks[main.pid]
            if bundle == "/Applications/Claude.app" {
                g.warning = "Esto cierra la app de Claude con todas sus sesiones en marcha."
            }
            finish(&g)
            groups.append(g)
        }

        // Sesiones de Claude Code: una fila por sesión.
        for pid in claude {
            guard let p = byPid[pid] else { continue }
            let name = sessionName(p)
            var g = ProcGroup(id: "claude-\(pid)-\(p.start)", title: "Claude Code en \(name)", kind: .claude,
                              members: [member(p, "claude")], rootPid: pid, rootStart: p.start)
            g.claudeSession = name
            g.exePath = p.path
            g.command = p.args
            g.notes = ["sesión de Claude"]
            g.warning = "Esto corta la sesión de Claude Code que trabaja en \(name)."
            finish(&g)
            groups.append(g)
        }

        // Herramientas: cada proceso va bajo la herramienta reconocida más alta de su cadena.
        var trees: [pid_t: [ProcInfo]] = [:]
        for (pid, label) in eligible {
            guard let p = byPid[pid] else { continue }
            var top: pid_t? = label.strong ? pid : nil
            var cur = p
            for _ in 0..<32 {
                guard let parent = byPid[cur.ppid], parent.pid != cur.pid, let pl = eligible[parent.pid] else { break }
                if pl.strong { top = parent.pid }
                cur = parent
            }
            trees[top ?? pid, default: []].append(p)
        }
        for (rootPid, ps) in trees {
            guard let root = byPid[rootPid], let label = eligible[rootPid] else { continue }
            let proj = project(cwd: root.cwd, args: root.args)
            let title = proj.map { "\(label.name) en \($0)" } ?? label.name
            let isTool = label.strong || ps.count > 1
            var g = ProcGroup(id: isTool ? "tool-\(rootPid)-\(root.start)" : "pid-\(rootPid)-\(root.start)",
                              title: title, kind: isTool ? .tool : .process,
                              members: ps.map { member($0, eligible[$0.pid]?.name ?? $0.exeName) },
                              rootPid: rootPid, rootStart: root.start)
            g.exePath = root.path
            g.command = root.args
            if let session = claudeSession(of: root) {
                g.claudeSession = session
                g.notes = [session == proj ? "sesión de Claude" : "sesión de Claude: \(session)"]
                g.warning = "Es de una sesión de Claude (\(session)). Si lo detienes a la mitad, la sesión lo va a reportar como falla."
            }
            finish(&g)
            groups.append(g)
        }

        // Procesos del sistema o de otros usuarios: juntos por familia, sin botón de detener.
        for (key, ps) in system {
            let first = ps.min { $0.pid < $1.pid }!
            let title = family(first.exeName) ?? first.exeName
            var g = ProcGroup(id: "sys-\(key)", title: title, kind: .system,
                              members: ps.map { member($0, $0.exeName) },
                              rootPid: first.pid, rootStart: first.start)
            g.lockReason = locks[first.pid] ?? "Proceso del sistema"
            g.exePath = first.path
            if let hint = Config.hints[title] { g.notes = [hint] }
            finish(&g)
            groups.append(g)
        }
        return groups
    }
}
