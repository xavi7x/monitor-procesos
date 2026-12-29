import SwiftUI
import AppKit

private enum Palette {
    static func color(_ level: Level) -> Color {
        switch level {
        case .normal: return .accentColor
        case .warn: return .orange
        case .critical: return .red
        }
    }
}

/// Íconos de apps, leídos una sola vez por app.
final class IconCache {
    static let shared = IconCache()
    private var cache: [String: NSImage] = [:]
    func icon(_ bundlePath: String) -> NSImage {
        if let i = cache[bundlePath] { return i }
        let i = NSWorkspace.shared.icon(forFile: bundlePath)
        i.size = NSSize(width: 22, height: 22)
        cache[bundlePath] = i
        return i
    }
}

struct PopoverView: View {
    @ObservedObject var model: Model
    var showFooter = true   // la prueba de botones lo oculta para no tocar Salir ni el interruptor

    /// Ancho del menú. La prueba de botones calcula con él dónde cae cada botón.
    static let width: CGFloat = 480
    static let stopColumnX = width - 14 - 12            // centro del botón de detener
    static let explainColumnX = stopColumnX - 12 - 8 - 11   // centro del botón de explicar

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            listHeader
            if model.measuring && model.rows.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Midiendo…").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                // Si la lista no cabe en la pantalla (por ejemplo con una app de muchos procesos
                // desplegada) se desplaza, en vez de que el menú crezca más que la pantalla.
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        ForEach(model.rows) { g in
                            GroupRow(model: model, group: g)
                            Divider().opacity(0.5)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            if let notice = model.notice {
                Label(notice, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Divider()
            }
            if showFooter { footer }
        }
        .frame(width: Self.width)
        .frame(maxHeight: model.maxMenuHeight)
    }

    // MARK: Totales

    private var header: some View {
        let h = model.host
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 16) {
                Gauge(title: "Procesador", value: h.cpuPercent, level: Level.cpu(h.cpuPercent),
                      caption: "carga \(Fmt.load(h.load1)) · \(h.cores) núcleos")
                Gauge(title: "Memoria", value: h.memPercent, level: Level.mem(h.memPercent, pressure: h.pressure),
                      caption: "\(Fmt.gb(h.memUsed)) de \(Fmt.gb(h.memTotal)) GB" + pressureText(h.pressure))
            }
        }
        .padding(14)
    }

    private func pressureText(_ p: Int) -> String {
        p >= 4 ? " · presión crítica" : (p >= 2 ? " · presión alta" : "")
    }

    private var listHeader: some View {
        HStack(spacing: 8) {
            Picker("", selection: $model.sortByMem) {
                Text("Por procesador").tag(false)
                Text("Por memoria").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
            Text("Proc.").frame(width: 54, alignment: .trailing)
            Text("Memoria").frame(width: 62, alignment: .trailing)
            Color.clear.frame(width: 22 + 8 + 24, height: 1)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    // MARK: Pie

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: "Este monitor: \(Fmt.cpu(model.selfCPU)) de procesador · \(Fmt.mem(model.selfMem))")
                Spacer()
                Text(verbatim: "\(model.procCount) procesos")
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            HStack {
                Toggle("Abrir al iniciar sesión", isOn: Binding(
                    get: { model.loginEnabled },
                    set: { model.setLogin($0) }))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                Spacer()
                Button("Salir") { NSApp.terminate(nil) }
                    .controlSize(.small)
            }
            .font(.system(size: 12))
            if model.providers.count > 1 {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles").foregroundStyle(.secondary)
                    Text("Explicar con")
                    Picker("", selection: Binding(
                        get: { model.provider ?? model.providers[0] },
                        set: { model.provider = $0 })) {
                        ForEach(model.providers) { p in
                            Text(verbatim: model.notReady.contains(p) ? "\(p.name) (sin sesión)" : p.name).tag(p)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    Spacer()
                }
                .font(.system(size: 12))
            }
            if let e = model.loginError {
                Text(e).font(.system(size: 11)).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}

private struct Gauge: View {
    let title: String
    let value: Double
    let level: Level
    let caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(value.rounded()))%")
                    .font(.system(size: 22, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(level == .normal ? Color.primary : Palette.color(level))
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.12))
                    Capsule().fill(Palette.color(level))
                        .frame(width: max(3, geo.size.width * min(value, 100) / 100))
                }
            }
            .frame(height: 5)
            Text(caption).font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Filas

private struct GroupRow: View {
    @ObservedObject var model: Model
    let group: ProcGroup

    private var isExpanded: Bool { model.expanded.contains(group.id) }
    private var canExpand: Bool { group.members.count > 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                Button {
                    if isExpanded { model.expanded.remove(group.id) } else { model.expanded.insert(group.id) }
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 12, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .opacity(canExpand ? 1 : 0)
                .disabled(!canExpand)
                .help(isExpanded ? "Ocultar sus procesos" : "Ver sus procesos")

                icon.frame(width: 22, height: 22)

                VStack(alignment: .leading, spacing: 2) {
                    Text(group.title)
                        .font(.system(size: 13, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                    if !group.subtitle.isEmpty {
                        Text(group.subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(group.claudeSession != nil ? Color.orange : Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 6)
                Text(group.cpuKnown ? Fmt.cpu(group.cpu) : "…")
                    .monospacedDigit()
                    .foregroundStyle(group.cpu >= 100 ? Color.red : (group.cpu >= 50 ? Color.orange : Color.primary))
                    .frame(width: 54, alignment: .trailing)
                Text(Fmt.mem(group.mem)).monospacedDigit().frame(width: 62, alignment: .trailing)
                ExplainButton(name: group.title, open: model.explanations[group.id] != nil) {
                    model.toggleExplain(group)
                }
                StopButton(name: group.title, lockReason: group.lockReason, busy: model.actions[group.id] != nil) {
                    model.askStop(group: group)
                }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 14).padding(.vertical, 7)

            if let action = model.actions[group.id] {
                ActionBar(model: model, action: action).padding(.leading, 56)
            }

            if let explain = model.explanations[group.id] {
                ExplainPanel(model: model, id: group.id, state: explain).padding(.leading, 56)
            }

            if isExpanded && canExpand {
                ForEach(group.members.prefix(12)) { m in
                    MemberRow(model: model, group: group, member: m)
                }
                if group.members.count > 12 {
                    Text(verbatim: "y \(group.members.count - 12) más")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .padding(.leading, 56).padding(.bottom, 6)
                }
            }
        }
    }

    @ViewBuilder private var icon: some View {
        switch group.kind {
        case .app:
            if let b = group.bundlePath {
                Image(nsImage: IconCache.shared.icon(b)).resizable()
            } else {
                Image(systemName: "app").foregroundStyle(.secondary)
            }
        case .tool, .process:
            Image(systemName: "terminal").font(.system(size: 15)).foregroundStyle(.secondary)
        case .claude:
            Image(systemName: "sparkle").font(.system(size: 15)).foregroundStyle(.orange)
        case .system:
            Image(systemName: "gearshape").font(.system(size: 15)).foregroundStyle(.secondary)
        }
    }
}

private struct MemberRow: View {
    @ObservedObject var model: Model
    let group: ProcGroup
    let member: Member

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(member.name)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: "pid \(member.pid)").foregroundStyle(.tertiary)
                Spacer(minLength: 6)
                Text(Fmt.cpu(member.cpu)).monospacedDigit().frame(width: 54, alignment: .trailing)
                Text(Fmt.mem(member.mem)).monospacedDigit().frame(width: 62, alignment: .trailing)
                Color.clear.frame(width: 22, height: 1)
                StopButton(name: "\(member.name) (pid \(member.pid))", lockReason: member.lockReason, busy: model.actions[member.id] != nil) {
                    model.askStop(member: member, in: group)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.leading, 56).padding(.trailing, 14).padding(.vertical, 3)

            if let action = model.actions[member.id] {
                ActionBar(model: model, action: action).padding(.leading, 56)
            }
        }
    }
}

private struct StopButton: View {
    var name = ""
    let lockReason: String?
    let busy: Bool
    let action: () -> Void

    var body: some View {
        Group {
            if let lockReason {
                Image(systemName: "lock.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .help(lockReason)
            } else {
                Button(action: action) {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 14))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(busy)
                .help("Detener")
                .accessibilityLabel("Detener \(name)")
            }
        }
        .frame(width: 24, height: 18)
    }
}

private struct ExplainButton: View {
    let name: String
    let open: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "sparkles").font(.system(size: 12))
                .frame(width: 22, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(open ? Color.accentColor : Color.secondary)
        .help(open ? "Ocultar la explicación" : "Qué es y si es seguro cerrarlo")
        .accessibilityLabel("Explicar \(name)")
    }
}

/// Explicación con IA de una fila: qué es el proceso y si es seguro cerrarlo.
private struct ExplainPanel: View {
    @ObservedObject var model: Model
    let id: String
    let state: ExplainState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch state.phase {
            case .consent(let provider):
                Text(verbatim: "Para explicarlo se envían estos datos a \(provider.name):")
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: state.request.text)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(10)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Text("Lo que parece una clave va tapado. Solo se pregunta la primera vez.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Cancelar") { model.closeExplain(id) }
                    Button("Enviar") { model.acceptExplain(id) }.buttonStyle(.borderedProminent)
                }
                .controlSize(.small)
            case .loading(let provider):
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(verbatim: "Preguntando a \(provider.name)…").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            case .done(let provider, let text):
                Text(verbatim: text)
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                HStack {
                    Text(verbatim: "Respuesta de \(provider.name). Puede equivocarse.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Cerrar") { model.closeExplain(id) }.controlSize(.small)
                }
            case .failed(let text):
                Label(text, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Entendido") { model.closeExplain(id) }.controlSize(.small)
            case .unavailable:
                Text("No encontré ningún asistente en este equipo. Instala el programa de terminal de Claude, Gemini o Codex e inicia sesión en él, o enciende Apple Intelligence.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Entendido") { model.closeExplain(id) }.controlSize(.small)
            }
        }
        .padding(.trailing, 14).padding(.bottom, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Confirmación y avance de un cierre, debajo de la fila.
private struct ActionBar: View {
    @ObservedObject var model: Model
    let action: ActionState

    var body: some View {
        let t = action.target
        VStack(alignment: .leading, spacing: 6) {
            switch action.phase {
            case .confirm:
                Text(verbatim: t.members.count > 1
                     ? "¿Detener \(t.title) y sus \(t.members.count) procesos?"
                     : "¿Detener \(t.title)?")
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                if let w = t.warning {
                    Label(w, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11)).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Primero se le pide cerrar de forma amable.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                HStack {
                    Button("Cancelar") { model.cancel(t.id) }
                    Button("Detener") { model.confirm(t.id) }.buttonStyle(.borderedProminent).tint(.red)
                }
                .controlSize(.small)
            case .waiting:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Esperando que cierre…").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            case .askForce(let n):
                Text(verbatim: n > 1 ? "No respondió: siguen \(n) procesos abiertos." : "No respondió al cierre amable.")
                    .font(.system(size: 12, weight: .medium))
                Text(t.isApp ? "Puede estar esperando que guardes algo. Forzar el cierre pierde lo que no esté guardado."
                             : "Forzar el cierre lo corta de inmediato, sin dejarlo terminar ni limpiar.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Dejarlo abierto") { model.cancel(t.id) }
                    Button("Forzar cierre") { model.force(t.id) }.buttonStyle(.borderedProminent).tint(.red)
                }
                .controlSize(.small)
            case .forcing:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Forzando el cierre…").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            case .failed(let text):
                Label(text, systemImage: "xmark.octagon.fill")
                    .font(.system(size: 12)).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Entendido") { model.cancel(t.id) }.controlSize(.small)
            }
        }
        .padding(.trailing, 14).padding(.bottom, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
