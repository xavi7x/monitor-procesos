import Foundation

/// Pruebas de la lógica pura (nombres, agrupación, qué se puede detener). Corre con `--selftest`.
enum SelfTest {
    private static var failures = 0
    private static var checks = 0

    private static func eq<T: Equatable>(_ a: T, _ b: T, _ what: String) {
        checks += 1
        if a != b {
            failures += 1
            print("FALLA \(what): salió \(a), se esperaba \(b)")
        }
    }

    private static func proc(_ pid: pid_t, _ ppid: pid_t, uid: uid_t = 501, path: String,
                             args: [String] = [], cwd: String? = nil, cpu: Double = 0, mem: UInt64 = 0) -> ProcInfo {
        var p = ProcInfo(pid: pid, ppid: ppid, uid: uid, comm: (path as NSString).lastPathComponent, start: UInt64(pid) * 1000)
        p.path = path; p.args = args; p.cwd = cwd; p.cpu = cpu; p.mem = mem
        return p
    }

    static func run() -> Bool {
        let wt = "/Users/u/Apps/mi-app/.claude/worktrees/arreglo-login"

        // Nombres de herramientas
        eq(Describer.toolLabel(exe: "node", args: ["node", "\(wt)/node_modules/.bin/next", "dev", "--turbopack", "-p", "9093"]),
           ToolLabel(name: "next dev", strong: true), "next dev por .bin")
        eq(Describer.toolLabel(exe: "node", args: ["npm exec next dev --turbopack -p 9031      ", "", ""]),
           ToolLabel(name: "next dev", strong: true), "npm exec con título cambiado")
        eq(Describer.toolLabel(exe: "node", args: ["next-server (v15.5.31) "]),
           ToolLabel(name: "next-server (v15.5.31)", strong: false), "next-server")
        eq(Describer.toolLabel(exe: "node", args: ["node", "\(wt)/node_modules/vitest/vitest.mjs", "run"]),
           ToolLabel(name: "vitest run", strong: true), "vitest run")
        eq(Describer.toolLabel(exe: "node", args: ["node", "\(wt)/node_modules/tinypool/dist/entry/process.js"]),
           ToolLabel(name: "tinypool", strong: true), "trabajador de vitest")
        eq(Describer.toolLabel(exe: "node", args: ["node (vitest 3)"]),
           ToolLabel(name: "vitest", strong: false), "título de trabajador de vitest")
        eq(Describer.toolLabel(exe: "node", args: ["node", "--max-old-space-size=4096", "\(wt)/node_modules/typescript/bin/tsc", "--noEmit"]),
           ToolLabel(name: "tsc", strong: true), "tsc")
        eq(Describer.toolLabel(exe: "node", args: ["node", "/opt/homebrew/lib/node_modules/firebase-tools/lib/bin/firebase.js", "emulators:start"]),
           ToolLabel(name: "firebase emulators:start", strong: true), "firebase")
        eq(Describer.toolLabel(exe: "node", args: ["node", "\(wt)/.next/postcss.js", "51099"]),
           ToolLabel(name: "node postcss.js", strong: false), "script suelto")
        eq(Describer.toolLabel(exe: "node", args: ["npm", "run", "dev"]),
           ToolLabel(name: "npm run dev", strong: false), "npm run")
        eq(Describer.toolLabel(exe: "node", args: ["node", "/usr/local/lib/node_modules/npm/bin/npx-cli.js", "-y", "@scope/mcp@1.2.0", "serve"]),
           ToolLabel(name: "@scope/mcp serve", strong: true), "npx con versión")
        eq(Describer.toolLabel(exe: "python3.13", args: ["python3", "-m", "pytest", "-q"]),
           ToolLabel(name: "pytest", strong: true), "python -m")
        eq(Describer.toolLabel(exe: "bash", args: ["bash", "/tmp/prueba-monitor.sh"]),
           ToolLabel(name: "bash prueba-monitor.sh", strong: false), "script de shell")
        eq(Describer.toolLabel(exe: "sleep", args: ["sleep", "600"]), ToolLabel(name: "sleep", strong: false), "binario simple")

        // Rutas
        eq(Describer.outerBundle("/Applications/Claude.app/Contents/Frameworks/Claude Helper (Renderer).app/Contents/MacOS/Claude Helper (Renderer)"),
           "/Applications/Claude.app", "app de más afuera")
        eq(Describer.outerBundle("/usr/libexec/trustd"), nil, "sin app")
        eq(Describer.worktree(in: wt + "/src"), "arreglo-login", "worktree")
        eq(Describer.project(cwd: "/Users/u/Apps/monitor-procesos", args: []), "monitor-procesos", "proyecto por carpeta")

        // Qué no se puede detener
        func lock(_ path: String, uid: uid_t = 501, pid: pid_t = 900) -> Bool {
            Describer.lockReason(path: path, name: (path as NSString).lastPathComponent, uid: uid, myUid: 501, pid: pid, selfPid: 77) != nil
        }
        eq(lock("/usr/libexec/trustd"), true, "trustd propio no se detiene")
        eq(lock("/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder"), true, "Finder no se detiene")
        eq(lock("/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/Metadata.framework/Versions/A/Support/mdworker_shared"), true, "mdworker no se detiene")
        eq(lock("/opt/homebrew/bin/node", uid: 0), true, "proceso de root no se detiene")
        eq(lock("/opt/homebrew/bin/node", uid: 502), true, "proceso de otro usuario no se detiene")
        eq(lock("/sbin/launchd", pid: 1), true, "launchd no se detiene")
        eq(lock("/opt/homebrew/bin/node", pid: 77), true, "el monitor no se detiene a sí mismo")
        eq(lock("/opt/homebrew/bin/node"), false, "node propio sí")
        eq(lock("/bin/sleep"), false, "sleep propio sí")
        eq(lock("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"), false, "Chrome sí")
        eq(lock("/System/Applications/Mail.app/Contents/MacOS/Mail"), false, "Mail sí")
        eq(lock("/tmp/WindowServer"), true, "nombre de sistema desde otra ruta no se detiene")

        // Tiempo de ps
        eq(ProcSampler.parsePsTime("8:47.03"), 527_030_000_000, "ps mm:ss")
        eq(ProcSampler.parsePsTime("1:02:03.50"), 3_723_500_000_000, "ps hh:mm:ss")
        eq(ProcSampler.parsePsTime("2-01:02:03"), 176_523_000_000_000, "ps con días")

        eq(ProcSampler.parseTopMem("501M"), 501 * 1_048_576, "memoria de top en M")
        eq(ProcSampler.parseTopMem("1920K+"), 1920 * 1024, "memoria de top con signo")
        eq(ProcSampler.parseTopMem("2G-"), 2 * 1_073_741_824, "memoria de top en G")

        // Formato
        eq(Fmt.cpu(3.44), "3,4%", "procesador con decimal")
        eq(Fmt.cpu(379.6), "380%", "procesador sin decimal")
        eq(Fmt.mem(910 * 1_048_576), "910 MB", "MB")
        eq(Fmt.mem(2 * 1_073_741_824), "2,0 GB", "GB")

        // Agrupación
        let claudeBin = "/Users/u/Library/Application Support/Claude/claude-code-fixed/a/claude.app/Contents/MacOS/claude"
        let procs: [ProcInfo] = [
            proc(1, 0, uid: 0, path: "/sbin/launchd"),
            proc(100, 1, path: "/Applications/Claude.app/Contents/MacOS/Claude", cpu: 5, mem: 400),
            proc(101, 100, path: "/Applications/Claude.app/Contents/Frameworks/Claude Helper (Renderer).app/Contents/MacOS/Claude Helper (Renderer)", cpu: 90, mem: 900),
            proc(102, 100, path: "/Applications/Claude.app/Contents/Helpers/disclaimer"),
            proc(110, 102, path: claudeBin, cwd: wt, cpu: 1, mem: 200),
            proc(120, 110, path: "/bin/zsh", args: ["/bin/zsh", "-c", "npx vitest run"], cwd: wt),
            proc(121, 120, path: "/opt/homebrew/bin/node", args: ["node", "\(wt)/node_modules/.bin/vitest", "run"], cwd: wt, cpu: 20, mem: 100),
            proc(122, 121, path: "/opt/homebrew/bin/node", args: ["node", "\(wt)/node_modules/tinypool/dist/entry/process.js"], cwd: wt, cpu: 95, mem: 300),
            proc(123, 121, path: "/opt/homebrew/bin/node", args: ["node (vitest 2)"], cwd: wt, cpu: 85, mem: 300),
            proc(130, 1, path: "/opt/homebrew/bin/node", args: ["node", "/Users/u/Apps/otro/node_modules/.bin/next", "dev"], cwd: "/Users/u/Apps/otro", cpu: 10, mem: 50),
            proc(200, 1, uid: 0, path: "/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/Metadata.framework/Versions/A/Support/mds", cpu: 30, mem: 20),
            proc(201, 1, path: "/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/Metadata.framework/Versions/A/Support/mdworker_shared", cpu: 10, mem: 20),
            proc(210, 1, uid: 282, path: "/usr/libexec/trustd", cpu: 7, mem: 11),
            proc(300, 1, path: "/bin/sleep", args: ["sleep", "600"], cwd: "/Users/u"),
        ]
        let groups = Describer.build(procs: procs, myUid: 501, selfPid: 77)
        func find(_ prefix: String) -> ProcGroup? { groups.first { $0.title.hasPrefix(prefix) } }

        let claudeApp = find("Claude")
        eq(groups.filter { $0.title == "Claude" }.count, 1, "una fila para la app Claude")
        let app = groups.first { $0.title == "Claude" }
        eq(app?.members.count, 3, "Claude agrupa a sus ayudantes")
        eq(app?.rootPid, 100, "el principal de Claude")
        eq(app?.cpu, 95, "suma de procesador de Claude")
        eq(app?.lockReason, nil, "Claude se puede detener")
        eq(app?.warning != nil, true, "Claude avisa antes de cerrar")
        _ = claudeApp

        let session = find("Claude Code en")
        eq(session?.title, "Claude Code en arreglo-login", "fila de la sesión")
        eq(session?.warning != nil, true, "la sesión avisa")

        let vitest = find("vitest")
        eq(vitest?.title, "vitest run en arreglo-login", "nombre de vitest con su worktree")
        eq(vitest?.members.count, 3, "vitest agrupa a sus trabajadores")
        eq(vitest?.rootPid, 121, "raíz de vitest")
        eq(vitest?.cpu, 200, "suma de vitest")
        eq(vitest?.claudeSession, "arreglo-login", "vitest marcado como de una sesión de Claude")
        eq(vitest?.warning?.contains("arreglo-login"), true, "el aviso nombra el worktree")

        let next = find("next dev")
        eq(next?.title, "next dev en otro", "next dev fuera de Claude")
        eq(next?.claudeSession, nil, "next dev fuera de Claude no se marca")
        eq(next?.warning, nil, "sin aviso fuera de Claude")

        let spotlight = find("Spotlight")
        eq(spotlight?.members.count, 2, "Spotlight junta mds y mdworker")
        eq(spotlight?.lockReason != nil, true, "Spotlight sin botón")
        eq(find("trustd")?.lockReason, "Proceso del sistema", "trustd sin botón")
        eq(find("sleep")?.lockReason, nil, "sleep propio con botón")
        eq(find("zsh")?.claudeSession, "arreglo-login", "el shell de la sesión también se marca")

        // Explicación con IA: qué se envía
        let h = "/Users/u"
        eq(Explainer.redact(args: ["node", "/Users/u/Apps/otro/server.js", "--port", "3000"], home: h),
           "node ~/Apps/otro/server.js --port 3000", "comando normal: solo se abrevia la carpeta personal")
        eq(Explainer.redact(args: ["curl", "--token=abc123", "-H", "x"], home: h), "curl --token=[oculto] -H x", "--token=valor")
        eq(Explainer.redact(args: ["mysql", "--password", "hunter2", "db"], home: h), "mysql --password [oculto] db", "--password valor")
        eq(Explainer.redact(args: ["env", "API_KEY=zzz", "run"], home: h), "env API_KEY=[oculto] run", "VARIABLE=valor")
        eq(Explainer.redact(args: ["psql", "postgres://ana:clave@db.local/x"], home: h), "psql postgres://[oculto]@db.local/x", "usuario y clave en una URL")
        eq(Explainer.redact(args: ["tool", "sk-ant-api03-AbCdEf123456"], home: h), "tool [oculto]", "clave con prefijo conocido")
        eq(Explainer.redact(args: ["tool", "x9Kd82LmQp47ZtR1vB6nW3yH5cJ0"], home: h), "tool [oculto]", "cadena larga de letras y números")
        eq(Explainer.redact(args: ["node", "configuracioninternacionalizada.js"], home: h), "node configuracioninternacionalizada.js", "una palabra larga normal no se tapa")
        eq(Explainer.redact(args: ["vitest", "run", "--verbose"], home: h), "vitest run --verbose", "opciones sin valor quedan igual")
        eq(Explainer.redact(args: (1...20).map { "a\($0)" }, home: h).hasSuffix("a14 …"), true, "comando largo recortado")

        let nextReq = Explainer.request(for: next!, home: h)
        eq(nextReq.lines.contains("Ejecutable: /opt/homebrew/bin/node"), true, "la explicación lleva el ejecutable")
        eq(nextReq.lines.contains("Comando: node ~/Apps/otro/node_modules/.bin/next dev"), true, "y el comando, sin la carpeta personal")
        eq(nextReq.text.contains("/Users/u"), false, "el nombre de usuario no viaja")
        let appReq = Explainer.request(for: app!, home: h)
        eq(appReq.lines.contains { $0.hasPrefix("Comando:") }, false, "de una app no se envía el comando")
        eq(appReq.lines.first { $0.hasPrefix("Procesos") }, "Procesos en el grupo: 3 (Claude Helper (Renderer), Claude, disclaimer)", "nombres de los ayudantes, el más pesado primero")
        let sysReq = Explainer.request(for: find("trustd")!, home: h)
        eq(sysReq.lines.last?.hasPrefix("Sobre cerrarlo: no conviene"), true, "proceso del sistema: no conviene cerrarlo")
        eq(nextReq.lines.last, "Sobre cerrarlo: se puede; es de la persona, y se corta la tarea que estuviera haciendo", "herramienta propia: se puede")
        eq(appReq.lines.last?.contains("se pierde lo que no esté guardado"), true, "app: se pierde lo no guardado")
        eq(Explainer.request(for: vitest!, home: h).lines.last?.contains("lo lanzó una sesión de Claude Code"), true, "avisa que es de una sesión de Claude")

        // Explicación con IA: asistentes y respuestas
        let tmp = NSTemporaryDirectory() + "monitor-selftest-\(getpid())"
        try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: tmp + "/gemini", contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        FileManager.default.createFile(atPath: tmp + "/codex", contents: Data(), attributes: [.posixPermissions: 0o644])
        eq(Explainer.available(dirs: [tmp], apple: false), [.gemini], "solo cuenta un programa ejecutable")
        eq(Explainer.available(dirs: [tmp], apple: true), [.gemini, .apple], "el modelo local va al final")
        eq(Explainer.available(dirs: [], apple: false), [], "sin asistentes")
        try? FileManager.default.removeItem(atPath: tmp)
        eq(Explainer.parseLoggedIn("{\"loggedIn\": false, \"authMethod\": \"none\"}"), false, "sin sesión")
        eq(Explainer.parseLoggedIn("{\"loggedIn\": true}"), true, "con sesión")
        eq(Explainer.parseLoggedIn("otra cosa"), nil, "salida desconocida: no se sabe")
        let cmd = Explainer.command(.claude, exe: "/x/claude", prompt: "hola")
        eq(Array(cmd.prefix(3)), ["/x/claude", "-p", "hola"], "Claude en modo de una sola respuesta")
        eq(zip(cmd, cmd.dropFirst()).contains { $0 == "--tools" && $1 == "" }, true, "Claude sin herramientas")
        eq(Explainer.interpret(.claude, status: 1, out: "Not logged in · Please run /login", err: ""),
           .failure(ExplainError(message: "Claude no tiene sesión iniciada. Abre una terminal, ejecuta claude y luego /login.", noSession: true)),
           "sin sesión: dice cómo iniciarla")
        eq(Explainer.interpret(.gemini, status: 0, out: "**Es el buscador.**\n\n- Es seguro cerrarlo.", err: "aviso"),
           .success("Es el buscador.\nEs seguro cerrarlo."), "respuesta limpia, sin formato")
        eq(Explainer.clean("tccd es del sistema. no conviene cerrarlo.\nusa node.js y la versión 3.5 sirve."),
           "Tccd es del sistema. No conviene cerrarlo.\nUsa node.js y la versión 3.5 sirve.", "mayúscula al empezar cada frase, sin tocar node.js")
        eq(Explainer.redact(args: ["npm", "exec", "vite", "", " "], home: h), "npm exec vite", "argumentos vacíos fuera")
        eq(Explainer.interpret(.codex, status: 2, out: "", err: "error: boom\nmás"), .failure(ExplainError(message: "Codex (ChatGPT) falló: Error: boom")), "error: primera línea")
        eq(Explainer.interpret(.gemini, status: 0, out: "  \n", err: ""), .failure(ExplainError(message: "Gemini no devolvió respuesta.")), "respuesta vacía")

        // Explicación con IA: estados del botón
        do {
            let m = Model()
            m.persist = false
            m.consented = []
            var calls: [AIProvider] = []
            var reply: ((Result<String, ExplainError>) -> Void)?
            m.explainRunner = { p, _, done in calls.append(p); reply = done }
            let g = next!
            m.toggleExplain(g)
            eq(m.explanations[g.id]?.phase, .unavailable, "sin asistentes: lo dice")
            m.closeExplain(g.id)
            m.setProviders([.claude, .apple], notReady: [.claude])
            eq(m.providers, [.apple, .claude], "el que tiene sesión va primero")
            eq(m.provider, .apple, "y es el elegido por omisión")
            m.toggleExplain(g)
            eq(m.explanations[g.id]?.phase, .loading(.apple), "el modelo local no pide permiso")
            reply?(.success("Local."))
            eq(m.explanations[g.id]?.phase, .done(.apple, "Local."), "muestra la respuesta")
            m.toggleExplain(g)
            eq(m.explanations[g.id] == nil, true, "el botón la cierra")
            m.provider = .claude
            m.toggleExplain(g)
            eq(m.explanations[g.id]?.phase, .consent(.claude), "un asistente en línea pide permiso la primera vez")
            eq(calls, [.apple], "sin permiso no se envía nada")
            m.closeExplain(g.id)
            eq(calls, [.apple], "cancelar no envía nada")
            m.toggleExplain(g)
            m.acceptExplain(g.id)
            eq(calls, [.apple, .claude], "al aceptar se envía")
            reply?(.failure(ExplainError(message: "sin sesión", noSession: true)))
            eq(m.explanations[g.id]?.phase, .failed("sin sesión"), "muestra el error")
            eq(m.notReady.contains(.claude), true, "y recuerda que no tiene sesión")
            m.closeExplain(g.id)
            m.toggleExplain(g)
            eq(m.explanations[g.id]?.phase, .loading(.claude), "la segunda vez ya no pregunta")
            m.closeExplain(g.id)
            reply?(.success("Tarde."))
            eq(m.explanations[g.id] == nil, true, "una respuesta que llega con el panel cerrado no lo reabre")
            m.toggleExplain(g)
            eq(m.explanations[g.id]?.phase, .done(.claude, "Tarde."), "pero queda guardada")
            eq(calls.count, 3, "y no se vuelve a pedir")
            m.provider = .apple
            m.closeExplain(g.id)
            m.toggleExplain(g)
            eq(m.explanations[g.id]?.phase, .done(.apple, "Local."), "cada asistente guarda su respuesta")
            eq(m.actions.isEmpty, true, "explicar nunca abre un cierre")
        }

        print(failures == 0 ? "OK: \(checks) comprobaciones." : "\(failures) de \(checks) comprobaciones fallaron.")
        return failures == 0
    }
}
