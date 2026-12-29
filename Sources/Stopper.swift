import AppKit
import Darwin

/// Lo que se va a detener, fijado en el momento en que se pide confirmación.
struct StopTarget {
    struct Ident { let pid: pid_t; let start: UInt64 }
    let id: String
    let title: String
    let isApp: Bool
    let root: Ident
    let members: [Ident]
    let warning: String?
}

extension StopTarget {
    /// Una fila completa: la app o la herramienta con todos sus procesos.
    init(group g: ProcGroup) {
        self.init(id: g.id, title: g.title, isApp: g.kind == .app,
                  root: Ident(pid: g.rootPid, start: g.rootStart),
                  members: g.members.map { Ident(pid: $0.pid, start: $0.start) },
                  warning: g.warning)
    }

    /// Un solo proceso de una fila.
    init(member m: Member, in g: ProcGroup) {
        let ident = Ident(pid: m.pid, start: m.start)
        var warning = g.warning
        if g.kind == .app {
            warning = g.bundlePath == "/Applications/Claude.app"
                ? "Es parte de la app de Claude: cerrarlo puede cortar una ventana o una sesión en marcha."
                : nil
        }
        self.init(id: m.id, title: "\(m.name) (pid \(m.pid))", isApp: false,
                  root: ident, members: [ident], warning: warning)
    }
}

/// Detiene procesos. Vuelve a comprobar cada uno justo antes de enviarle la señal:
/// que sea el mismo proceso (pid y hora de inicio), que sea del usuario y que no sea del sistema.
enum Stopper {
    /// ¿Sigue vivo ese mismo proceso?
    static func isAlive(_ i: StopTarget.Ident) -> Bool {
        guard let k = ProcSampler.kinfo(i.pid) else { return false }
        if k.kp_proc.p_stat == 5 { return false }   // zombi
        return ProcSampler.startTime(k) == i.start
    }

    static func alive(_ t: StopTarget) -> [StopTarget.Ident] {
        t.members.filter(isAlive)
    }

    /// Última barrera: nunca se le envía una señal a algo que no pase esto.
    static func allowed(_ i: StopTarget.Ident) -> Bool {
        guard i.pid > 1, i.pid != getpid(), let k = ProcSampler.kinfo(i.pid) else { return false }
        guard ProcSampler.startTime(k) == i.start else { return false }
        let path = ProcSampler.path(i.pid)
        let name = path.isEmpty ? ProcSampler.comm(k) : (path as NSString).lastPathComponent
        return Describer.lockReason(path: path, name: name, uid: k.kp_eproc.e_pcred.p_ruid,
                                    myUid: getuid(), pid: i.pid, selfPid: getpid()) == nil
    }

    /// Cierre amable: a una app se le pide salir como con Cmd+Q; al resto, SIGTERM.
    /// Devuelve un texto solo si no se pudo ni intentar.
    @discardableResult
    static func polite(_ t: StopTarget) -> String? {
        var targets = isAlive(t.root) ? [t.root] : alive(t)
        targets = targets.filter(allowed)
        guard !targets.isEmpty else {
            return alive(t).isEmpty ? nil : "No se puede detener: es un proceso protegido."
        }
        var error: String?
        for i in targets {
            if t.isApp, let app = NSRunningApplication(processIdentifier: i.pid), app.terminate() { continue }
            if kill(i.pid, SIGTERM) != 0, errno != ESRCH {
                error = "macOS no dejó detenerlo (\(String(cString: strerror(errno))))."
            }
        }
        return error
    }

    /// Cierre forzado (SIGKILL) de todo lo que siga vivo del grupo.
    @discardableResult
    static func force(_ t: StopTarget) -> String? {
        var error: String?
        for i in alive(t) where allowed(i) {
            if kill(i.pid, SIGKILL) != 0, errno != ESRCH {
                error = "macOS no dejó cerrarlo (\(String(cString: strerror(errno))))."
            }
        }
        return error
    }
}
