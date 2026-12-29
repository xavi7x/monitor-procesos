import AppKit
import SwiftUI

/// Herramientas de línea de comandos para comprobar el monitor sin abrir el menú.
enum Tools {
    private static func pad(_ s: String, _ n: Int) -> String {
        s.count >= n ? s : String(repeating: " ", count: n - s.count) + s
    }

    static let reportPath = NSTemporaryDirectory() + "monitor-procesos-estado.txt"

    /// Envía una orden a la copia que corre en la barra de menú.
    static func remote(_ order: String) -> Bool {
        guard InstanceLock.isHeld else { print("El monitor no está corriendo."); return false }
        try? FileManager.default.removeItem(atPath: reportPath)
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("\(Config.bundleID).\(order)"), object: nil, userInfo: nil, deliverImmediately: true)
        guard order == "estado" else { print("Listo."); return true }
        for _ in 0..<30 {
            Thread.sleep(forTimeInterval: 0.1)
            if let text = try? String(contentsOfFile: reportPath, encoding: .utf8) {
                print("Monitor corriendo.")
                print(text)
                return true
            }
        }
        print("El monitor no respondió.")
        return false
    }

    /// Cuánto tarda cada parte de una lectura (para afinar el consumo del propio monitor).
    static func perf() {
        let sampler = ProcSampler()
        _ = sampler.sampleProcs()
        var tRead = 0.0, tBuild = 0.0
        let n = 20
        for _ in 0..<n {
            let a = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            let procs = sampler.sampleProcs()
            let b = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            _ = Describer.build(procs: procs, myUid: getuid(), selfPid: getpid())
            let c = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            tRead += Double(b - a) / 1e6
            tBuild += Double(c - b) / 1e6
            Thread.sleep(forTimeInterval: 0.2)
        }
        print(String(format: "Leer procesos: %.1f ms · armar filas: %.1f ms (procesador propio por lectura, promedio de %d)", tRead / Double(n), tBuild / Double(n), n))
    }

    /// Imprime lo mismo que mostraría el menú, más la tabla por proceso para comparar con `top`.
    static func dump(seconds: Double) {
        let host = HostStats()
        let sampler = ProcSampler()
        _ = host.read()
        sampler.refreshTop()
        _ = sampler.sampleProcs()
        Thread.sleep(forTimeInterval: seconds)
        sampler.refreshTop()
        let h = host.read()
        let snap = sampler.sample()

        print("Procesador \(Int(h.cpuPercent.rounded()))% · Memoria \(Int(h.memPercent.rounded()))% (\(Fmt.gb(h.memUsed)) de \(Fmt.gb(h.memTotal)) GB) · carga \(Fmt.load(h.load1)) · \(snap.procCount) procesos")
        print("Este monitor: \(Fmt.cpu(snap.selfCPU)) · \(Fmt.mem(snap.selfMem))")
        print("\n== Filas (por procesador) ==")
        let groups = snap.groups.sorted { ($0.cpu, Double($0.mem)) > ($1.cpu, Double($1.mem)) }
        for g in groups.prefix(14) {
            let lock = g.lockReason.map { " [sin botón: \($0)]" } ?? ""
            print("\(pad(Fmt.cpu(g.cpu), 7)) \(pad(Fmt.mem(g.mem), 8))  \(g.title)  (\(g.subtitle))\(lock)")
            if let w = g.warning { print("                    aviso: \(w)") }
        }
        print("\n== Filas (por memoria) ==")
        for g in snap.groups.sorted(by: { $0.mem > $1.mem }).prefix(8) {
            print("\(pad(Fmt.cpu(g.cpu), 7)) \(pad(Fmt.mem(g.mem), 8))  \(g.title)  (\(g.subtitle))")
        }
        print("\n== Herramientas y sesiones de Claude (todas) ==")
        for var g in groups where g.kind == .tool || g.kind == .claude {
            if g.kind == .tool {
                var found = Set<Int>()
                for m in g.members.prefix(40) { found.formUnion(sampler.listeningPorts(m.pid, start: m.start)) }
                g.ports = found.sorted()
            }
            print("\(pad(Fmt.cpu(g.cpu), 7)) \(pad(Fmt.mem(g.mem), 8))  \(g.title)  (\(g.subtitle))")
        }
        print("\n== Por proceso (para comparar con top) ==")
        print("    PID    %CPU      MEM  NOMBRE")
        for p in snap.procs.sorted(by: { ($0.cpu ?? 0) > ($1.cpu ?? 0) }).prefix(25) {
            print("\(pad(String(p.pid), 7)) \(pad(String(format: "%.1f", p.cpu ?? 0), 7)) \(pad(Fmt.mem(p.mem), 8))  \(p.exeName)")
        }
    }

    /// Mismo camino que el botón de explicar: muestra qué se envía y la respuesta real.
    /// Sin pid solo dice qué asistentes hay en el equipo.
    static func explain(pid: pid_t?, provider name: String?) -> Bool {
        let found = Explainer.available()
        print("Asistentes disponibles: " + (found.isEmpty ? "ninguno" : found.map(\.name).joined(separator: ", ")))
        for p in AIProvider.allCases {
            if let b = p.binary, let path = Explainer.locate(b, in: Explainer.searchDirs) {
                let session = Explainer.sessionReady(p).map { $0 ? " · con sesión" : " · sin sesión iniciada" } ?? ""
                print("  \(p.name): \(Explainer.shortenHome(path))\(session)")
            }
        }
        guard let pid else { return true }
        let wanted = name.flatMap(AIProvider.init(rawValue:))
        if name != nil, wanted == nil { print("Asistente desconocido: \(name!)"); return false }
        guard let provider = wanted ?? found.first, found.contains(provider) else {
            print("Ese asistente no está disponible en este equipo.")
            return false
        }
        let sampler = ProcSampler()
        _ = sampler.sample()
        Thread.sleep(forTimeInterval: 1)
        let snap = sampler.sample()
        guard let g = snap.groups.first(where: { g in g.rootPid == pid || g.members.contains { $0.pid == pid } }) else {
            print("No existe el proceso \(pid).")
            return false
        }
        let request = Explainer.request(for: g)
        print("\nSe envía a \(provider.name)\(provider.isLocal ? " (no sale del equipo)" : ""):")
        print(request.text)
        var result: Result<String, ExplainError>?
        let start = Date()
        Explainer.ask(provider, request) { result = $0 }
        while result == nil, Date().timeIntervalSince(start) < Explainer.timeout + 10 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        let secs = String(format: "%.1f", Date().timeIntervalSince(start))
        switch result {
        case .success(let text): print("\nRespuesta (\(secs) s):\n\(text)"); return true
        case .failure(let e): print("\nFalló (\(secs) s): \(e.message)"); return false
        case nil: print("\nSin respuesta."); return false
        }
    }

    /// Mismo camino que el botón Detener: amable, espera, y forzado solo con --force.
    static func stop(pid: pid_t, force: Bool) -> Bool {
        guard pid > 0 else { print("Falta el pid."); return false }
        let sampler = ProcSampler()
        let snap = sampler.sample()
        var target: StopTarget?
        for g in snap.groups {
            if g.rootPid == pid, g.kind != .system {
                if let lock = g.lockReason { print("Sin botón de detener: \(lock)"); return false }
                target = StopTarget(group: g)
            } else if let m = g.members.first(where: { $0.pid == pid }) {
                if let lock = m.lockReason { print("Sin botón de detener: \(lock)"); return false }
                target = StopTarget(member: m, in: g)
            }
            if target != nil { break }
        }
        guard let target else { print("No existe el proceso \(pid)."); return false }
        print("Objetivo: \(target.title) · \(target.members.count) proceso(s)")
        if let w = target.warning { print("Aviso: \(w)") }
        if let e = Stopper.polite(target) { print("Falló: \(e)"); return false }
        print("Cierre amable enviado. Esperando hasta \(Int(Config.graceSeconds)) s…")
        let deadline = Date().addingTimeInterval(Config.graceSeconds)
        while Date() < deadline {
            if Stopper.alive(target).isEmpty { print("Se cerró con el cierre amable."); return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        let left = Stopper.alive(target).count
        print("No respondió: siguen \(left) proceso(s).")
        guard force else { print("No se forzó (falta --force)."); return false }
        if let e = Stopper.force(target) { print("Falló el forzado: \(e)") }
        Thread.sleep(forTimeInterval: 1)
        let ok = Stopper.alive(target).isEmpty
        print(ok ? "Se cerró con el cierre forzado." : "Sigue vivo después del forzado.")
        return ok
    }

    /// Dibuja el menú y el ícono de la barra a un PNG, con datos reales, para revisarlos.
    static func snapshot(to path: String) {
        _ = NSApplication.shared
        let host = HostStats()
        let sampler = ProcSampler()
        _ = host.read()
        _ = sampler.sampleProcs()
        Thread.sleep(forTimeInterval: 1.5)
        let h = host.read()
        let snap = sampler.sample()
        let model = Model()
        model.inject(snap, host: h)
        // Muestra una fila abierta y una confirmación, para ver esos estados.
        if let g = model.rows.first(where: { $0.members.count > 1 }) { model.expanded.insert(g.id) }
        if let g = model.rows.first(where: { $0.lockReason == nil && $0.warning != nil })
            ?? model.rows.first(where: { $0.lockReason == nil }) {
            model.askStop(group: g)
        }
        // Y las dos caras de la explicación con IA: la respuesta y el aviso de qué se envía.
        model.persist = false
        model.setProviders([.apple, .claude])
        let open = model.rows.filter { model.actions[$0.id] == nil && !model.expanded.contains($0.id) }
        if let g = open.first(where: { $0.title == "WindowServer" }) {
            model.explanations[g.id] = ExplainState(request: Explainer.request(for: g), phase: .done(.apple,
                "Es el proceso de macOS que dibuja las ventanas en la pantalla. No es seguro cerrarlo: se cerraría tu sesión y perderías lo que no esté guardado."))
        }
        if let g = open.last(where: { $0.kind == .tool || $0.kind == .process }) {
            model.explanations[g.id] = ExplainState(request: Explainer.request(for: g), phase: .consent(.claude))
        }

        let view = NSHostingView(rootView: PopoverView(model: model).background(Color(nsColor: .windowBackgroundColor)))
        view.frame = NSRect(origin: .zero, size: view.fittingSize)
        view.layoutSubtreeIfNeeded()
        write(view, to: path)

        // Los tres estados del ícono de la barra.
        let icons = [
            StatusController.image(cpu: 34, mem: 71, cpuLevel: .normal, memLevel: .normal),
            StatusController.image(cpu: 78, mem: 71, cpuLevel: .warn, memLevel: .normal),
            StatusController.image(cpu: 99, mem: 94, cpuLevel: .critical, memLevel: .critical),
        ]
        let strip = NSStackView(views: icons.map { NSImageView(image: $0) })
        strip.spacing = 24
        strip.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        strip.wantsLayer = true
        strip.layer?.backgroundColor = NSColor(white: 0.9, alpha: 1).cgColor
        strip.frame = NSRect(origin: .zero, size: strip.fittingSize)
        strip.layoutSubtreeIfNeeded()
        write(strip, to: (path as NSString).deletingPathExtension + "-barra.png")
    }

    private static func write(_ view: NSView, to path: String) {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
            print("Imagen: \(path)")
        }
    }
}
