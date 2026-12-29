import AppKit

/// Prueba el flujo completo de Detener (el mismo que usan los botones) con procesos que
/// arranca esta misma prueba. No toca ningún otro proceso. Corre con `--prueba-detener`.
enum StopTest {
    private static func spawn(_ path: String, _ args: [String]) -> Process? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        return p
    }

    private static func wait(_ seconds: TimeInterval, until done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if done() { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        return done()
    }

    static func run() -> Bool {
        _ = NSApplication.shared
        var ok = true
        func check(_ cond: Bool, _ what: String) {
            print("\(cond ? "OK   " : "FALLA") \(what)")
            if !cond { ok = false }
        }

        // 1. Un proceso que obedece al cierre amable.
        // 2. Un proceso que ignora el cierre amable (solo sale con el forzado).
        // 3. Un árbol: un shell con dos hijos, como una herramienta con sus trabajadores.
        //    Es un script de node dentro de node_modules/.bin, para que el monitor lo vea como herramienta.
        let dir = NSTemporaryDirectory() + "monitor-procesos-prueba-\(getpid())"
        let script = dir + "/node_modules/.bin/herramienta-de-prueba"
        try? FileManager.default.createDirectory(atPath: dir + "/node_modules/.bin", withIntermediateDirectories: true)
        try? "const {spawn}=require('child_process');spawn('/bin/sleep',['301']);spawn('/bin/sleep',['302']);setInterval(()=>{},1000);"
            .write(toFile: script, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: dir) }

        guard let dócil = spawn("/bin/sleep", ["300"]),
              let terco = spawn("/bin/bash", ["-c", "trap '' TERM; while true; do /bin/sleep 1; done"]),
              let árbol = spawn("/usr/bin/env", ["node", script]) else {
            print("No se pudieron iniciar los procesos de prueba.")
            return false
        }
        var treeTarget: StopTarget?
        defer {
            for p in [dócil, terco, árbol] where p.isRunning { kill(p.processIdentifier, SIGKILL) }
            // Por si la prueba falla a medias: no dejar hijos de prueba sueltos.
            if let t = treeTarget { for i in Stopper.alive(t) where Stopper.allowed(i) { kill(i.pid, SIGKILL) } }
        }
        Thread.sleep(forTimeInterval: 1.0)

        let model = Model()
        let sampler = ProcSampler()
        let snap = sampler.sample()
        model.inject(snap, host: HostStats().read())
        func group(of pid: pid_t) -> ProcGroup? {
            snap.groups.first { $0.rootPid == pid } ?? snap.groups.first { $0.members.contains { $0.pid == pid } }
        }

        // Caso 1: confirmar y que cierre con el amable.
        if let g = group(of: dócil.processIdentifier) {
            check(g.lockReason == nil, "el proceso de prueba tiene botón de detener (\(g.title))")
            model.askStop(group: g)
            check(model.actions[g.id]?.phase == .confirm, "pide confirmación antes de hacer nada")
            check(dócil.isRunning, "sin confirmar, el proceso sigue vivo")
            model.cancel(g.id)
            check(model.actions[g.id] == nil && dócil.isRunning, "Cancelar no detiene nada")
            model.askStop(group: g)
            model.confirm(g.id)
            check(wait(4) { model.actions[g.id] == nil }, "tras confirmar, cierra con el cierre amable")
            dócil.waitUntilExit()
            check(dócil.terminationReason == .uncaughtSignal && dócil.terminationStatus == SIGTERM, "salió por SIGTERM, no por forzado")
            check(model.notice?.hasPrefix("Se cerró") ?? false, "avisa que se cerró")
        } else { check(false, "encontrar el proceso dócil en la lista") }

        // Caso 2: ignora el amable; se ofrece forzar y solo ahí se fuerza.
        if let g = group(of: terco.processIdentifier) {
            model.askStop(group: g)
            model.confirm(g.id)
            check(wait(1.5) { model.actions[g.id]?.phase == .waiting }, "espera después del cierre amable")
            let asked = wait(Config.graceSeconds + 2) { if case .askForce = model.actions[g.id]?.phase { return true }; return false }
            check(asked, "a los \(Int(Config.graceSeconds)) s sin respuesta ofrece forzar")
            check(terco.isRunning, "no fuerza por su cuenta: el proceso sigue vivo")
            model.force(g.id)
            check(wait(3) { model.actions[g.id] == nil }, "con Forzar cierre, se cierra")
            terco.waitUntilExit()
            check(terco.terminationStatus == SIGKILL, "salió por SIGKILL")
        } else { check(false, "encontrar el proceso terco en la lista") }

        // Caso 3: detener la raíz de un árbol y, si quedan hijos, forzar los que queden.
        if !árbol.isRunning {
            print("SALTADA la prueba del árbol: no se encontró node.")
        } else if let g = group(of: árbol.processIdentifier) {
            let target = StopTarget(group: g)
            treeTarget = target
            check(g.kind == .tool && g.title.hasPrefix("herramienta-de-prueba"), "el árbol se ve como una herramienta (\(g.title))")
            check(target.members.count == 3, "agrupa a la herramienta con sus 2 hijos (\(target.members.count) procesos)")
            model.askStop(group: g)
            model.confirm(g.id)
            _ = wait(Config.graceSeconds + 2) {
                if model.actions[g.id] == nil { return true }
                if case .askForce = model.actions[g.id]?.phase { return true }
                return false
            }
            check(!árbol.isRunning, "la raíz cerró con el cierre amable")
            if case .askForce(let n) = model.actions[g.id]?.phase {
                check(n == 2, "avisa que quedaron \(n) hijos vivos y ofrece forzar")
                model.force(g.id)
                _ = wait(3) { model.actions[g.id] == nil }
            }
            check(Stopper.alive(target).isEmpty, "no queda ningún proceso del árbol")
        } else { check(false, "encontrar el árbol en la lista") }

        // Barreras: nunca se le envía una señal a un proceso protegido.
        for g in snap.groups where g.lockReason != nil {
            let t = StopTarget(group: g)
            if Stopper.allowed(t.root) { check(false, "barrera: \(g.title) quedó permitido") }
        }
        check(!Stopper.allowed(.init(pid: 1, start: 0)), "barrera: launchd nunca")
        check(!Stopper.allowed(.init(pid: getpid(), start: 0)), "barrera: el propio monitor nunca")
        if let ws = snap.procs.first(where: { $0.exeName == "WindowServer" }) {
            check(!Stopper.allowed(.init(pid: ws.pid, start: ws.start)), "barrera: WindowServer nunca")
        }
        if let own = snap.procs.first(where: { $0.exeName == "Finder" }) {
            check(!Stopper.allowed(.init(pid: own.pid, start: own.start)), "barrera: Finder nunca")
        }
        if let any = snap.procs.first(where: { $0.uid == getuid() && $0.pid != getpid() && $0.exeName == "zsh" }) {
            check(!Stopper.allowed(.init(pid: any.pid, start: any.start &+ 1)), "barrera: pid reutilizado (otra hora de inicio) nunca")
        }

        print(ok ? "PRUEBA DE DETENER: todo bien." : "PRUEBA DE DETENER: hubo fallas.")
        return ok
    }
}
