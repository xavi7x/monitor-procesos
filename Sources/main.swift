import AppKit
import SwiftUI

// Modos de línea de comandos (para probar y para apagar el inicio automático sin abrir el menú).
// Sin argumentos arranca la app de la barra de menú.
let cli = Array(CommandLine.arguments.dropFirst())

if let first = cli.first, first.hasPrefix("--") {
    switch first {
    case "--selftest":
        exit(SelfTest.run() ? 0 : 1)
    case "--dump":
        Tools.dump(seconds: cli.count > 1 ? Double(cli[1]) ?? 2 : 2)
        exit(0)
    case "--snapshot":
        Tools.snapshot(to: cli.count > 1 ? cli[1] : "monitor.png")
        exit(0)
    case "--login-status":
        print("Abrir al iniciar sesión: \(LoginItem.statusText)")
        exit(0)
    case "--login-on", "--login-off":
        do {
            try LoginItem.setEnabled(first == "--login-on")
            print("Abrir al iniciar sesión: \(LoginItem.statusText)")
            exit(0)
        } catch {
            print("No se pudo cambiar: \(error.localizedDescription)")
            exit(1)
        }
    case "--estado", "--abrir", "--cerrar", "--expandir":
        // Le habla a la copia que está corriendo en la barra de menú.
        exit(Tools.remote(String(first.dropFirst(2))) ? 0 : 1)
    case "--perf":
        Tools.perf()
        exit(0)
    case "--ia":
        // Qué asistentes hay y, con un pid, la explicación real de ese proceso.
        exit(Tools.explain(pid: cli.count > 1 ? pid_t(cli[1]) : nil, provider: cli.count > 2 ? cli[2] : nil) ? 0 : 1)
    case "--prueba-botones":
        exit(UITest.run() ? 0 : 1)
    case "--prueba-detener":
        exit(StopTest.run() ? 0 : 1)
    case "--stop":
        // Prueba el mismo camino que el botón Detener, sobre un pid dado.
        exit(Tools.stop(pid: cli.count > 1 ? pid_t(cli[1]) ?? 0 : 0, force: cli.contains("--force")) ? 0 : 1)
    default:
        print("Opciones: --estado, --abrir, --cerrar, --expandir, --login-status, --login-on, --login-off, --dump [segundos], --selftest, --prueba-detener, --prueba-botones, --ia [pid] [claude|gemini|codex|apple], --snapshot archivo.png, --stop pid [--force]")
        exit(2)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = Model()
    var status: StatusController?

    /// Abrir la app cuando ya está corriendo (Spotlight, Finder, Launchpad) muestra su menú.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        status?.open(activate: true)
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Una sola copia a la vez. Abrir la app cuando ya está corriendo muestra su menú.
        guard InstanceLock.acquire() else {
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("\(Config.bundleID).abrir"), object: nil, userInfo: nil, deliverImmediately: true)
            NSApp.terminate(nil)
            return
        }
        status = StatusController(model: model)
        model.start()

        // Órdenes simples desde la línea de comandos: --estado, --abrir, --cerrar.
        let center = DistributedNotificationCenter.default()
        for name in ["estado", "abrir", "cerrar", "expandir"] {
            center.addObserver(forName: Notification.Name("\(Config.bundleID).\(name)"), object: nil, queue: .main) { [weak self] _ in
                guard let self, let status = self.status else { return }
                switch name {
                case "abrir": status.open()
                case "cerrar": status.close()
                case "expandir": status.toggleExpandAll()
                default: try? status.report.write(toFile: Tools.reportPath, atomically: true, encoding: .utf8)
                }
            }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
