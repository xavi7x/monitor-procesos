import AppKit
import SwiftUI

/// Prueba los botones de verdad: arma el menú real en una ventana fuera de la pantalla y le envía
/// clics de mouse (dentro de esta misma app), sobre procesos que arranca esta misma prueba.
/// La lista de la prueba solo tiene esos dos procesos y una fila del sistema, así que ningún clic
/// puede alcanzar otra cosa. Corre con `--prueba-botones`.
enum UITest {
    private final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
    }

    private static var window: NSWindow!

    private static func pump(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            while let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.01), inMode: .default, dequeue: true) {
                NSApp.sendEvent(e)
            }
        } while Date() < end
    }

    /// Clic en un punto medido desde arriba a la izquierda del menú.
    private static func click(_ x: CGFloat, _ yFromTop: CGFloat) {
        let p = NSPoint(x: x, y: window.frame.height - yFromTop)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                NSApp.postEvent(e, atStart: false)
            }
        }
        pump(0.03)
    }

    /// Recorre puntos hasta que `done` se cumpla. Devuelve el punto que lo logró.
    private static func hunt(xs: [CGFloat], ys: [CGFloat], done: () -> Bool) -> NSPoint? {
        for y in ys {
            for x in xs {
                click(x, y)
                if done() { return NSPoint(x: x, y: y) }
            }
        }
        return nil
    }

    static func run() -> Bool {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        // Sin esto macOS adormece una app sin ventana a la vista y la prueba tarda minutos.
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Prueba de botones")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        var ok = true
        func check(_ cond: Bool, _ what: String) {
            print("\(cond ? "OK   " : "FALLA") \(what)")
            if !cond { ok = false }
        }
        func spawn(_ path: String, _ args: [String]) -> Process {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
            return p
        }

        let dócil = spawn("/bin/sleep", ["400"])
        let terco = spawn("/bin/bash", ["-c", "trap '' TERM; while true; do /bin/sleep 1; done"])
        defer { for p in [dócil, terco] where p.isRunning { kill(p.processIdentifier, SIGKILL) } }
        Thread.sleep(forTimeInterval: 0.8)

        // Lista real, recortada a los dos procesos de prueba y una fila del sistema (sin botón).
        var snap = ProcSampler().sample()
        let mine = [dócil.processIdentifier, terco.processIdentifier]
        let tests = snap.groups.filter { mine.contains($0.rootPid) }
        let locked = snap.groups.first { $0.title == "WindowServer" }
        snap.groups = tests + (locked.map { [$0] } ?? [])
        guard tests.count == 2, let gDócil = tests.first(where: { $0.rootPid == dócil.processIdentifier }),
              let gTerco = tests.first(where: { $0.rootPid == terco.processIdentifier }) else {
            print("No se encontraron los procesos de prueba en la lista.")
            return false
        }

        let model = Model()
        // La explicación con IA se prueba con un asistente de mentira: no se envía nada a nadie
        // y no se tocan los ajustes guardados.
        model.persist = false
        model.consented = []
        var asked: [(AIProvider, ExplainRequest)] = []
        model.explainRunner = { provider, request, done in
            asked.append((provider, request))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { done(.success("Respuesta de prueba.")) }
        }
        model.setProviders([.claude])
        model.inject(snap, host: HostStats().read())
        let view = NSHostingView(rootView: PopoverView(model: model, showFooter: false).frame(maxHeight: .infinity, alignment: .top))
        window = KeyWindow(contentRect: NSRect(x: -20000, y: -20000, width: PopoverView.width, height: 700),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        window.orderFrontRegardless()
        window.makeKey()
        pump(0.5)

        let stopX = PopoverView.stopColumnX
        let column: [CGFloat] = [stopX, stopX - 5, stopX + 5]         // donde va el botón de detener de cada fila
        let allY = Array(stride(from: CGFloat(60), through: 520, by: 5))
        let barX = Array(stride(from: CGFloat(60), through: 330, by: 7)) // donde van los botones de la confirmación

        func runCase(_ g: ProcGroup, _ proc: Process, stubborn: Bool) {
            // 1. Botón de la fila. Si un clic abre la confirmación de otra fila, se cierra y se sigue buscando.
            var found: NSPoint?
            search: for y in allY {
                for x in column {
                    click(x, y)
                    if model.actions[g.id] != nil { found = NSPoint(x: x, y: y); break search }
                    for other in model.actions.keys { model.cancel(other) }
                    pump(0.02)
                }
            }
            guard let row = found else {
                check(false, "\(g.title): clic en el botón de su fila")
                return
            }
            check(model.actions[g.id]?.phase == .confirm, "\(g.title): el clic en su botón abre la confirmación")
            check(proc.isRunning, "\(g.title): con la confirmación abierta sigue vivo")
            let barY = Array(stride(from: row.y + 14, through: row.y + 130, by: 6))

            // 2. Cancelar (el botón de más a la izquierda).
            let cancelled = hunt(xs: barX, ys: barY, done: { model.actions[g.id] == nil })
            check(cancelled != nil && proc.isRunning, "\(g.title): clic en Cancelar cierra la confirmación y no detiene nada")

            // 3. De nuevo el botón de la fila y ahora Detener (el de más a la derecha).
            click(row.x, row.y)
            check(model.actions[g.id]?.phase == .confirm, "\(g.title): la confirmación vuelve a abrirse")
            let stopped = hunt(xs: barX.reversed(), ys: barY, done: {
                guard let phase = model.actions[g.id]?.phase else { return true }
                return phase != .confirm
            })
            check(stopped != nil, "\(g.title): clic en Detener envía el cierre amable")

            if !stubborn {
                let end = Date().addingTimeInterval(4)
                while proc.isRunning, Date() < end { pump(0.1) }
                check(!proc.isRunning && proc.terminationStatus == SIGTERM, "\(g.title): se cerró de forma amable (SIGTERM)")
            } else {
                let end = Date().addingTimeInterval(Config.graceSeconds + 2)
                var asked = false
                while Date() < end, !asked {
                    pump(0.2)
                    if case .askForce = model.actions[g.id]?.phase { asked = true }
                }
                check(asked && proc.isRunning, "\(g.title): no respondió, ofrece forzar y sigue vivo mientras tanto")
                // 4. Forzar cierre (el de más a la derecha).
                let forced = hunt(xs: barX.reversed(), ys: barY, done: {
                    if case .askForce = model.actions[g.id]?.phase { return false }
                    return true
                })
                let end2 = Date().addingTimeInterval(3)
                while proc.isRunning, Date() < end2 { pump(0.1) }
                check(forced != nil && !proc.isRunning && proc.terminationStatus == SIGKILL, "\(g.title): clic en Forzar cierre lo cierra (SIGKILL)")
            }
        }

        // Botón de explicar: se prueba antes de detener nada.
        let aiX = PopoverView.explainColumnX
        let aiColumn: [CGFloat] = [aiX, aiX - 5, aiX + 5]
        func closeOthers(_ keep: String) {
            for other in model.explanations.keys where other != keep { model.closeExplain(other) }
            pump(0.02)
        }
        func explainCase(_ g: ProcGroup, _ proc: Process?) {
            var found: NSPoint?
            search: for y in allY {
                for x in aiColumn {
                    click(x, y)
                    if model.explanations[g.id] != nil { found = NSPoint(x: x, y: y); break search }
                    closeOthers(g.id)
                }
            }
            guard let row = found else {
                check(false, "\(g.title): clic en el botón de explicar de su fila")
                return
            }
            let first = asked.isEmpty
            if first {
                check(model.explanations[g.id]?.phase == .consent(.claude), "\(g.title): el botón de explicar muestra primero qué se envía")
                check(asked.isEmpty, "\(g.title): todavía no se envió nada")
                // Los botones del panel miden más de 50 por 20 puntos: basta una malla gruesa.
                let panelY = Array(stride(from: row.y + 14, through: row.y + 260, by: 8))
                let panelX = Array(stride(from: CGFloat(64), through: 330, by: 19))
                // Cancelar (a la izquierda) cierra sin enviar.
                let cancelled = hunt(xs: panelX, ys: panelY, done: { model.explanations[g.id] == nil })
                check(cancelled != nil && asked.isEmpty, "\(g.title): clic en Cancelar cierra sin enviar nada")
                click(row.x, row.y)
                check(model.explanations[g.id]?.phase == .consent(.claude), "\(g.title): vuelve a preguntar")
                // Enviar (a la derecha).
                let sent = hunt(xs: panelX.reversed(), ys: panelY, done: {
                    guard let phase = model.explanations[g.id]?.phase else { return true }
                    return phase != .consent(.claude)
                })
                check(sent != nil && asked.count == 1, "\(g.title): clic en Enviar hace una sola consulta")
            } else {
                check(model.explanations[g.id]?.phase == .loading(.claude), "\(g.title): ya con permiso, consulta directo")
            }
            let before = asked.count
            pump(0.6)
            check(model.explanations[g.id]?.phase == .done(.claude, "Respuesta de prueba."), "\(g.title): muestra la respuesta")
            check(asked.last?.1.title == g.title, "\(g.title): la consulta fue sobre esa fila")
            click(row.x, row.y)
            check(model.explanations[g.id] == nil, "\(g.title): otro clic en el botón cierra la explicación")
            click(row.x, row.y)
            check(model.explanations[g.id]?.phase == .done(.claude, "Respuesta de prueba.") && asked.count == before,
                  "\(g.title): al reabrir usa la respuesta guardada, sin consultar otra vez")
            click(row.x, row.y)
            check(model.actions.isEmpty, "\(g.title): explicar no abre ningún cierre")
            if let proc { check(proc.isRunning, "\(g.title): sigue vivo después de explicarlo") }
        }
        explainCase(gDócil, dócil)
        if let l = locked { explainCase(l, nil) }   // un proceso del sistema también se puede explicar

        runCase(gDócil, dócil, stubborn: false)
        runCase(gTerco, terco, stubborn: true)

        // La fila del sistema no reacciona a ningún clic.
        if let l = locked {
            var opened = false
            for y in allY {
                for x in column {
                    click(x, y)
                    if model.actions[l.id] != nil { opened = true }
                    for other in model.actions.keys { model.cancel(other) }
                    for other in model.explanations.keys { model.closeExplain(other) }
                }
            }
            check(!opened, "\(l.title): ningún clic abre una confirmación (no tiene botón)")
        }

        print(ok ? "PRUEBA DE BOTONES: todo bien." : "PRUEBA DE BOTONES: hubo fallas.")
        return ok
    }
}
