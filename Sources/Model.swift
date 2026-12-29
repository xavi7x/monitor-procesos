import AppKit
import Combine

enum ActionPhase: Equatable {
    case confirm          // esperando que confirmes
    case waiting          // cierre amable enviado
    case askForce(Int)    // no respondió: cuántos procesos siguen vivos
    case forcing
    case failed(String)
}

struct ActionState {
    let target: StopTarget
    var phase: ActionPhase
}

enum ExplainPhase: Equatable {
    case consent(AIProvider)        // primera vez con un asistente en línea: muestra qué se envía
    case loading(AIProvider)
    case done(AIProvider, String)
    case failed(String)
    case unavailable                // no hay ningún asistente instalado
}

struct ExplainState {
    let request: ExplainRequest
    var phase: ExplainPhase
}

/// Estado de la app: totales del equipo, lista de procesos y acciones de detener en curso.
final class Model: ObservableObject {
    @Published var host = HostStats.Reading()
    @Published private(set) var rows: [ProcGroup] = []   // lo que se muestra
    private(set) var groups: [ProcGroup] = []            // todo lo leído, sin ordenar
    @Published var sortByMem = false { didSet { rebuildRows() } }
    @Published var expanded = Set<String>()
    /// Alto máximo del menú: lo que cabe en la pantalla. Pasado ese alto, la lista se desplaza.
    @Published var maxMenuHeight: CGFloat?
    @Published var actions: [String: ActionState] = [:]
    @Published var notice: String?
    @Published var measuring = true
    @Published var procCount = 0
    @Published var selfCPU: Double?
    @Published var selfMem: UInt64?
    @Published var loginEnabled = LoginItem.isEnabled
    @Published var loginError: String?

    // Explicación con IA
    @Published var explanations: [String: ExplainState] = [:]
    @Published var providers: [AIProvider] = []           // los que tienen sesión van primero
    @Published var notReady = Set<AIProvider>()           // instalados pero sin sesión iniciada
    private var sessionCheckedAt = Date.distantPast
    @Published var provider: AIProvider? {
        didSet {
            guard persist, let provider, provider != oldValue else { return }
            UserDefaults.standard.set(provider.rawValue, forKey: "aiProvider")
        }
    }
    /// Las pruebas lo apagan para no tocar los ajustes guardados y cambian quién responde.
    var persist = true
    var explainRunner: (AIProvider, ExplainRequest, @escaping (Result<String, ExplainError>) -> Void) -> Void = Explainer.ask
    var consented = Set((UserDefaults.standard.stringArray(forKey: "aiConsent") ?? []).compactMap(AIProvider.init(rawValue:)))
    private var explainCache: [String: String] = [:]

    var onHostUpdate: (() -> Void)?

    private let hostStats = HostStats()
    private let sampler = ProcSampler()
    private let queue = DispatchQueue(label: "monitor.sampler", qos: .utility)
    private var generation = 0
    private var timer: Timer?
    private(set) var isOpen = false

    // MARK: - Lo que se muestra

    /// Las filas más pesadas, más las que tengan una acción pendiente.
    private func rebuildRows() {
        let sorted = groups.sorted { a, b in
            sortByMem ? (a.mem, a.cpu) > (b.mem, b.cpu) : (a.cpu, Double(a.mem)) > (b.cpu, Double(b.mem))
        }
        var out = Array(sorted.prefix(Config.rows))
        if !actions.isEmpty {
            for g in sorted.dropFirst(Config.rows) {
                if actions[g.id] != nil || g.members.contains(where: { actions[$0.id] != nil }) { out.append(g) }
            }
        }
        if !explanations.isEmpty {
            let shown = Set(out.map(\.id))
            for g in sorted.dropFirst(Config.rows) where explanations[g.id] != nil && !shown.contains(g.id) { out.append(g) }
        }
        rows = out
    }

    // MARK: - Ciclo de actualización

    func start() {
        _ = hostStats.read()   // punto de partida del procesador
        schedule(after: 1, first: false)
    }

    func setOpen(_ open: Bool) {
        guard open != isOpen else { return }
        isOpen = open
        generation += 1
        timer?.invalidate()
        if open {
            loginEnabled = LoginItem.isEnabled
            refreshProviders()
            measuring = true
            queue.async { self.sampler.reset() }
            tick(first: true)
        } else {
            // Al cerrar se olvidan las confirmaciones sin responder; lo ya enviado sigue su curso.
            actions = actions.filter { $0.value.phase != .confirm }
            explanations = explanations.filter {
                switch $0.value.phase {
                case .loading, .done: return true
                default: return false
                }
            }
            schedule(after: Config.intervalClosed, first: false)
        }
    }

    private func schedule(after: TimeInterval, first: Bool) {
        timer?.invalidate()
        let t = Timer(timeInterval: after, repeats: false) { [weak self] _ in self?.tick(first: first) }
        t.tolerance = after * 0.15
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick(first: Bool) {
        let reading = hostStats.read()
        guard isOpen else {
            host = reading
            onHostUpdate?()
            schedule(after: Config.intervalClosed, first: false)
            return
        }
        let gen = generation
        queue.async {
            let snap = self.sampler.sample()
            DispatchQueue.main.async {
                // Totales y lista se publican juntos: un solo redibujado por vuelta.
                self.host = reading
                self.onHostUpdate?()
                guard gen == self.generation else { return }
                if !first { self.apply(snap) }
                self.schedule(after: first ? Config.firstOpenDelay : Config.intervalOpen, first: false)
            }
        }
    }

    /// Carga datos ya leídos (para la imagen de prueba).
    func inject(_ snap: Snapshot, host: HostStats.Reading) {
        self.host = host
        apply(snap)
    }

    private func apply(_ snap: Snapshot) {
        groups = snap.groups
        if !explanations.isEmpty {
            // Las explicaciones de procesos que ya no existen se olvidan.
            let alive = Set(groups.map(\.id))
            let gone = explanations.keys.filter { !alive.contains($0) }
            for id in gone { explanations[id] = nil }
        }
        rebuildRows()
        procCount = snap.procCount
        selfCPU = snap.selfCPU
        selfMem = snap.selfMem
        measuring = false
    }

    // MARK: - Detener

    func askStop(group g: ProcGroup) {
        actions[g.id] = ActionState(target: StopTarget(group: g), phase: .confirm)
    }

    func askStop(member m: Member, in g: ProcGroup) {
        actions[m.id] = ActionState(target: StopTarget(member: m, in: g), phase: .confirm)
    }

    func cancel(_ id: String) { actions[id] = nil }

    func confirm(_ id: String) {
        guard var a = actions[id], a.phase == .confirm else { return }
        if let error = Stopper.polite(a.target) {
            a.phase = .failed(error)
            actions[id] = a
            return
        }
        a.phase = .waiting
        actions[id] = a
        poll(id, until: Date().addingTimeInterval(Config.graceSeconds))
    }

    private func poll(_ id: String, until deadline: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, var a = self.actions[id], a.phase == .waiting else { return }
            let alive = Stopper.alive(a.target)
            if alive.isEmpty {
                self.finish(id, "Se cerró \(a.target.title).")
            } else if Date() >= deadline {
                a.phase = .askForce(alive.count)
                self.actions[id] = a
            } else {
                self.poll(id, until: deadline)
            }
        }
    }

    func force(_ id: String) {
        guard var a = actions[id], case .askForce = a.phase else { return }
        let error = Stopper.force(a.target)
        a.phase = .forcing
        actions[id] = a
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, var a = self.actions[id] else { return }
            if Stopper.alive(a.target).isEmpty {
                self.finish(id, "Se forzó el cierre de \(a.target.title).")
            } else {
                a.phase = .failed(error ?? "No se pudo cerrar. Puede ser un proceso protegido por macOS.")
                self.actions[id] = a
            }
        }
    }

    private func finish(_ id: String, _ text: String) {
        actions[id] = nil
        notice = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.notice == text { self?.notice = nil }
        }
    }

    // MARK: - Explicar con IA

    /// Busca qué asistentes hay en el equipo (al abrir el menú).
    func refreshProviders() {
        let recheck = Date().timeIntervalSince(sessionCheckedAt) > 300
        if recheck { sessionCheckedAt = Date() }
        queue.async {
            let found = Explainer.available()
            // Consultar la sesión cuesta 0,2 s: se repite como mucho cada 5 minutos.
            let without = recheck ? Set(found.filter { Explainer.sessionReady($0) == false }) : nil
            DispatchQueue.main.async { self.setProviders(found, notReady: without ?? self.notReady) }
        }
    }

    func setProviders(_ found: [AIProvider], notReady without: Set<AIProvider> = []) {
        notReady = without.intersection(found)
        providers = found.filter { !notReady.contains($0) } + found.filter { notReady.contains($0) }
        let saved = UserDefaults.standard.string(forKey: "aiProvider").flatMap(AIProvider.init(rawValue:))
        if let current = provider, found.contains(current) { return }
        let keep = persist
        persist = false   // elegir uno por omisión no es una preferencia que guardar
        provider = saved.flatMap { found.contains($0) ? $0 : nil } ?? providers.first
        persist = keep
    }

    private func cacheKey(_ p: AIProvider, _ r: ExplainRequest) -> String {
        // La cifra de uso cambia en cada medición: no forma parte de la pregunta guardada.
        "\(p.rawValue)|" + r.lines.filter { !$0.hasPrefix("Uso ahora") }.joined(separator: "|")
    }

    /// El botón de la fila: abre la explicación, o la cierra si ya estaba abierta.
    func toggleExplain(_ g: ProcGroup) {
        if explanations[g.id] != nil {
            closeExplain(g.id)
            return
        }
        let request = Explainer.request(for: g)
        guard let provider, providers.contains(provider) else {
            explanations[g.id] = ExplainState(request: request, phase: .unavailable)
            rebuildRows()
            return
        }
        if let cached = explainCache[cacheKey(provider, request)] {
            explanations[g.id] = ExplainState(request: request, phase: .done(provider, cached))
        } else if !provider.isLocal && !consented.contains(provider) {
            explanations[g.id] = ExplainState(request: request, phase: .consent(provider))
        } else {
            explanations[g.id] = ExplainState(request: request, phase: .loading(provider))
            runExplain(g.id, provider, request)
        }
        rebuildRows()
    }

    func closeExplain(_ id: String) {
        explanations[id] = nil
        rebuildRows()
    }

    /// Acepta enviar los datos a un asistente en línea. Solo se pregunta la primera vez por asistente.
    func acceptExplain(_ id: String) {
        guard var e = explanations[id], case .consent(let provider) = e.phase else { return }
        consented.insert(provider)
        if persist { UserDefaults.standard.set(consented.map(\.rawValue).sorted(), forKey: "aiConsent") }
        e.phase = .loading(provider)
        explanations[id] = e
        runExplain(id, provider, e.request)
    }

    private func runExplain(_ id: String, _ provider: AIProvider, _ request: ExplainRequest) {
        explainRunner(provider, request) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let text):
                self.explainCache[self.cacheKey(provider, request)] = text
                self.notReady.remove(provider)
            case .failure(let error):
                if error.noSession { self.notReady.insert(provider) }
            }
            // Si se cerró o se pidió otra cosa mientras tanto, la respuesta solo queda guardada.
            guard var e = self.explanations[id], e.phase == .loading(provider), e.request == request else { return }
            switch result {
            case .success(let text): e.phase = .done(provider, text)
            case .failure(let error): e.phase = .failed(error.message)
            }
            self.explanations[id] = e
        }
    }

    // MARK: - Inicio de sesión

    func setLogin(_ on: Bool) {
        do {
            try LoginItem.setEnabled(on)
            loginError = nil
        } catch {
            loginError = "No se pudo cambiar: \(error.localizedDescription)"
        }
        loginEnabled = LoginItem.isEnabled
    }
}
