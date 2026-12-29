import AppKit
import SwiftUI

/// El ícono de la barra de menú y la ventana que se abre al hacer clic.
final class StatusController: NSObject, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private let model: Model
    private var lastKey = ""
    private var closedAt: TimeInterval = 0

    init(model: Model) {
        self.model = model
        super.init()
        let host = NSHostingController(rootView: PopoverView(model: model))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self

        if let button = item.button {
            button.target = self
            button.action = #selector(toggle)
            // Responde al presionar, como un menú. Así el clic que cierra y el que abre son el mismo
            // evento y se puede evitar que el menú se cierre y se vuelva a abrir (parpadeo).
            button.sendAction(on: [.leftMouseDown])
            button.imagePosition = .imageOnly
        }
        _ = Self.startedAt
        model.onHostUpdate = { [weak self] in self?.refresh() }
        refresh()
    }

    /// Estado en texto, para `--estado`.
    var report: String {
        let w = item.button?.window
        let f = w?.frame ?? .zero
        let visible = (w?.occlusionState.contains(.visible) ?? false) && f.width > 0
        let h = model.host
        return [
            "Ícono en la barra de menú: \(visible ? "visible" : "NO visible") (x \(Int(f.minX)), ancho \(Int(f.width)), pantalla \(w?.screen?.localizedName ?? "?"))",
            "Menú: \(popover.isShown ? "abierto" : "cerrado") · se actualiza cada \(Int(popover.isShown ? Config.intervalOpen : Config.intervalClosed)) s",
            "Barra: \(item.button?.toolTip ?? "?")",
            "Procesador \(Int(h.cpuPercent.rounded()))% · Memoria \(Int(h.memPercent.rounded()))% · carga \(Fmt.load(h.load1))",
            "Filas en la lista: \(model.rows.count) de \(model.groups.count) · \(model.procCount) procesos",
            "Primeras filas: " + model.rows.prefix(5).map { "\($0.title) \(Fmt.cpu($0.cpu))" }.joined(separator: " | "),
            "Este monitor: \(Fmt.cpu(model.selfCPU)) · \(Fmt.mem(model.selfMem))",
            "Abrir al iniciar sesión: \(LoginItem.statusText)",
            geometryLine,
            "Explicar con IA: " + (model.providers.isEmpty ? "ningún asistente encontrado (se busca al abrir el menú)"
                : model.providers.map { model.notReady.contains($0) ? "\($0.name) (sin sesión)" : $0.name }.joined(separator: ", ")
                  + " · elegido: \(model.provider?.name ?? "ninguno")"),
            Self.usageLine(),
        ].joined(separator: "\n")
    }

    /// Procesador gastado desde que arrancó: el propio y el de `ps` y `top`, que corren aparte.
    static func usageLine() -> String {
        func seconds(_ who: Int32) -> Double {
            var u = rusage()
            getrusage(who, &u)
            return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
        }
        let up = Date().timeIntervalSince(startedAt)
        return String(format: "Consumo acumulado: propio %.3f s · ps y top %.3f s · encendido hace %.1f s",
                      seconds(RUSAGE_SELF), seconds(RUSAGE_CHILDREN), up)
    }
    private static let startedAt = Date()

    /// Dónde quedó la ventana del menú respecto de la pantalla y del ícono (para `--estado`).
    private var geometryLine: String {
        guard popover.isShown, let w = popover.contentViewController?.view.window,
              let icon = item.button?.window, let screen = icon.screen else { return "Ventana del menú: cerrada" }
        // La ventana del menú trae un margen propio para la sombra y la flecha.
        let margin = (w.frame.width - PopoverView.width) / 2 + 1
        let f = w.frame, v = screen.visibleFrame
        let inside = f.minX >= v.minX - margin && f.maxX <= v.maxX + margin
            && f.minY >= v.minY - margin && f.maxY <= v.maxY + margin
        let under = f.maxY <= icon.frame.minY + margin && abs(f.midX - icon.frame.midX) <= 2
        return "Ventana del menú: \(Int(f.height - 2 * (margin - 1))) de alto (caben \(Int(v.height))) · "
            + "dentro de la pantalla: \(inside ? "sí" : "NO") · centrada bajo el ícono: \(under ? "sí" : "NO")"
    }

    /// El menú nunca debe ser más alto que la pantalla: si lo fuera, macOS lo corre hacia un lado.
    private func fitToScreen() {
        let screen = item.button?.window?.screen ?? NSScreen.main
        if let v = screen?.visibleFrame { model.maxMenuHeight = max(300, v.height - 40) }
    }

    /// Abre el menú. Con `activate` en falso no le quita el foco a lo que estés haciendo (orden `--abrir`).
    func open(activate: Bool = false) {
        guard !popover.isShown, let button = item.button else { return }
        fitToScreen()
        model.setOpen(true)
        if activate { NSApp.activate(ignoringOtherApps: true) }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if activate { popover.contentViewController?.view.window?.makeKey() }
    }
    func close() { if popover.isShown { popover.performClose(nil) } }

    /// Para probar el caso más alto: despliega todas las filas, o las recoge si ya lo estaban.
    func toggleExpandAll() {
        let ids = model.rows.filter { $0.members.count > 1 }.map(\.id)
        if model.expanded.isEmpty { model.expanded.formUnion(ids) } else { model.expanded.removeAll() }
    }

    @objc private func toggle() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        // Tocar el ícono con el menú abierto ya lo cierra (es un clic fuera del menú). Ese mismo
        // clic no debe volver a abrirlo.
        if ProcessInfo.processInfo.systemUptime - closedAt < 0.3 { return }
        open(activate: true)
    }

    func popoverWillClose(_ notification: Notification) {
        closedAt = ProcessInfo.processInfo.systemUptime
    }

    func popoverDidClose(_ notification: Notification) {
        closedAt = ProcessInfo.processInfo.systemUptime
        model.setOpen(false)
    }

    private func refresh() {
        let h = model.host
        let cpu = Int(h.cpuPercent.rounded())
        let mem = Int(h.memPercent.rounded())
        let cpuLevel = Level.cpu(h.cpuPercent)
        let memLevel = Level.mem(h.memPercent, pressure: h.pressure)
        let key = "\(cpu)-\(mem)-\(cpuLevel.rawValue)-\(memLevel.rawValue)"
        guard key != lastKey else { return }
        lastKey = key
        item.button?.image = Self.image(cpu: cpu, mem: mem, cpuLevel: cpuLevel, memLevel: memLevel)
        item.button?.toolTip = "Procesador \(cpu)% · Memoria \(mem)%"
    }

    /// Dibuja "[chip] 34%  [memoria] 71%". En estado normal es una imagen plantilla (macOS la pinta
    /// según la barra); si algo pasa un umbral se pinta completa de naranja o rojo y cambia el ícono.
    static func image(cpu: Int, mem: Int, cpuLevel: Level, memLevel: Level) -> NSImage {
        let level = max(cpuLevel, memLevel)
        let color: NSColor = level == .critical ? .systemRed : (level == .warn ? .systemOrange : .black)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: level == .normal ? .regular : .semibold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]

        func symbol(_ name: String) -> NSImage? {
            let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
                .applying(.init(paletteColors: [color]))
            return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        }
        let cpuIcon = symbol(cpuLevel == .critical ? "flame.fill" : (cpuLevel == .warn ? "exclamationmark.triangle.fill" : "cpu"))
        let memIcon = symbol(memLevel == .normal ? "memorychip" : "exclamationmark.triangle.fill")
        let cpuText = NSAttributedString(string: "\(cpu)%", attributes: attrs)
        let memText = NSAttributedString(string: "\(mem)%", attributes: attrs)

        let gap: CGFloat = 3, sep: CGFloat = 8, height: CGFloat = 18
        let parts: [(NSImage?, NSAttributedString)] = [(cpuIcon, cpuText), (memIcon, memText)]
        var width: CGFloat = 0
        for (i, p) in parts.enumerated() {
            width += (p.0?.size.width ?? 0) + gap + ceil(p.1.size().width) + (i == 0 ? sep : 0)
        }

        let image = NSImage(size: NSSize(width: ceil(width), height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for (i, p) in parts.enumerated() {
                if let icon = p.0 {
                    icon.draw(in: NSRect(x: x, y: (height - icon.size.height) / 2,
                                         width: icon.size.width, height: icon.size.height))
                    x += icon.size.width + gap
                }
                let size = p.1.size()
                p.1.draw(at: NSPoint(x: x, y: (height - size.height) / 2))
                x += ceil(size.width) + (i == 0 ? sep : 0)
            }
            return true
        }
        image.isTemplate = level == .normal
        return image
    }
}
