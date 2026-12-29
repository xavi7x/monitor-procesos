import Foundation
import Darwin

/// Un proceso tal como lo entrega el sistema, con su consumo ya calculado.
struct ProcInfo {
    let pid: pid_t
    let ppid: pid_t
    let uid: uid_t
    let comm: String          // nombre corto que da el núcleo
    let start: UInt64         // microsegundos desde 1970; junto al pid identifica al proceso
    var path: String = ""     // ruta del ejecutable
    var args: [String] = []   // comando (solo procesos propios)
    var cwd: String?          // carpeta de trabajo (solo procesos propios)
    var cpu: Double?          // % de un núcleo, como `top`
    var mem: UInt64?          // bytes
    var responsible: pid_t?   // app que responde por este proceso (servicios XPC)
    // Nombre y bloqueo ya calculados por el lector (se guardan junto al comando); si faltan, se calculan.
    var cached = false
    var lock: String?
    var label: ToolLabel?

    var exeName: String {
        path.isEmpty ? comm : (path as NSString).lastPathComponent
    }
}

struct Snapshot {
    var groups: [ProcGroup] = []
    var procs: [ProcInfo] = []
    var procCount = 0
    var selfCPU: Double?
    var selfMem: UInt64?
}

/// Lee la lista de procesos y calcula el consumo entre una lectura y la siguiente.
/// Los procesos propios se leen directo del sistema (libproc). De los ajenos el sistema
/// solo entrega la ruta sin ser administrador, así que su procesador y memoria salen de `ps`.
final class ProcSampler {
    private struct Prev { let start: UInt64; let cpuNs: UInt64 }
    private struct StaticInfo {
        let start: UInt64
        var path: String
        var args: [String]
        var cwd: String?
        var responsible: pid_t?
        var lock: String?
        var label: ToolLabel?
        var readAt: TimeInterval
    }

    private var prev: [pid_t: Prev] = [:]
    private var prevTime: UInt64 = 0
    private var statics: [pid_t: StaticInfo] = [:]
    private var ports: [pid_t: (start: UInt64, ports: [Int], readAt: TimeInterval)] = [:]
    private let myUid = getuid()
    private let myPid = getpid()
    private let timebase: mach_timebase_info_data_t = {
        var t = mach_timebase_info_data_t()
        mach_timebase_info(&t)
        return t
    }()
    private lazy var argBuffer: [UInt8] = {
        var argmax: Int32 = 0
        var len = MemoryLayout<Int32>.size
        sysctlbyname("kern.argmax", &argmax, &len, nil, 0)
        return [UInt8](repeating: 0, count: max(Int(argmax), 262_144))
    }()

    // Lectura lenta con `top` (ver refreshTop).
    private let topQueue = DispatchQueue(label: "monitor.top", qos: .utility)
    private let topLock = NSLock()
    private var topMem: [pid_t: UInt64] = [:]
    private var topKernel: (cpuNs: UInt64, at: UInt64)?
    private var kernelCPU: Double?
    private var kernelMem: UInt64?
    private var topRuns = 0
    private var topLast: UInt64 = 0
    private var topRunning = false

    /// Olvida la lectura anterior: la próxima sirve solo de punto de partida.
    func reset() {
        prev.removeAll()
        prevTime = 0
        topLock.lock()
        topRuns = 0; topLast = 0; topKernel = nil; kernelCPU = nil
        topLock.unlock()
    }

    /// `ps` no muestra a kernel_task y da la memoria residente, no la real. `top` sí entrega ambas
    /// cosas, pero cuesta unos 0,6 s de procesador por lectura. Por eso corre aparte y pocas veces:
    /// al abrir el menú, 5 s después y luego cada 30 s.
    func refreshTopIfDue() {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        topLock.lock()
        let wait: UInt64 = topRuns == 0 ? 0 : (topRuns == 1 ? Config.topSecondRun : Config.topInterval)
        let due = !topRunning && (topRuns == 0 || now &- topLast >= wait * 1_000_000_000)
        if due { topRunning = true }
        topLock.unlock()
        guard due else { return }
        topQueue.async { self.refreshTop() }
    }

    func refreshTop() {
        let rows = Self.runTop()
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        topLock.lock()
        defer { topLock.unlock() }
        topRunning = false
        guard !rows.isEmpty else { return }
        topRuns += 1
        topLast = now
        topMem = rows.mapValues(\.mem)
        if let k = rows[0] {
            if let old = topKernel, now > old.at, k.cpuNs >= old.cpuNs {
                kernelCPU = Double(k.cpuNs - old.cpuNs) / Double(now - old.at) * 100
            }
            topKernel = (k.cpuNs, now)
            kernelMem = k.mem
        }
    }

    static func runTop() -> [pid_t: (cpuNs: UInt64, mem: UInt64)] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/top")
        task.arguments = ["-l", "1", "-n", "5000", "-stats", "pid,time,mem"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        var out: [pid_t: (cpuNs: UInt64, mem: UInt64)] = [:]
        var inTable = false
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            if line.hasPrefix("PID") { inTable = true; continue }
            guard inTable else { continue }
            let f = line.split(separator: " ", omittingEmptySubsequences: true)
            guard f.count >= 3, let pid = pid_t(f[0]), let mem = parseTopMem(String(f[2])) else { continue }
            out[pid] = (parsePsTime(String(f[1])), mem)
        }
        return out
    }

    /// Convierte la memoria de `top` ("501M", "1920K+", "2.9G-") a bytes.
    static func parseTopMem(_ s: String) -> UInt64? {
        let clean = s.trimmingCharacters(in: CharacterSet(charactersIn: "+-"))
        guard let unit = clean.last else { return nil }
        let mult: Double
        switch unit {
        case "B": mult = 1
        case "K": mult = 1024
        case "M": mult = 1_048_576
        case "G": mult = 1_073_741_824
        case "T": mult = 1_099_511_627_776
        default: return nil
        }
        guard let v = Double(clean.dropLast()) else { return nil }
        return UInt64(v * mult)
    }

    // MARK: - Lectura completa

    func sampleProcs() -> [ProcInfo] {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let wallNow = Date().timeIntervalSince1970
        let kinfos = Self.listKinfo()
        var procs: [ProcInfo] = []
        procs.reserveCapacity(kinfos.count)
        var needPs = false
        var cpuNs: [pid_t: UInt64] = [:]

        for k in kinfos {
            let pid = k.kp_proc.p_pid
            if k.kp_proc.p_stat == 5 { continue }   // zombi: ya terminó
            let tv = k.kp_proc.p_un.__p_starttime
            let start = UInt64(max(tv.tv_sec, 0)) * 1_000_000 + UInt64(max(tv.tv_usec, 0))
            var p = ProcInfo(pid: pid, ppid: k.kp_eproc.e_ppid, uid: k.kp_eproc.e_pcred.p_ruid,
                             comm: Self.comm(k), start: start)

            // Datos que casi no cambian: se guardan y se releen cada cierto tiempo.
            if let s = statics[pid], s.start == start, wallNow - s.readAt < Config.staticInfoTTL {
                p.path = s.path; p.args = s.args; p.cwd = s.cwd; p.responsible = s.responsible
                p.lock = s.lock; p.label = s.label; p.cached = true
            } else {
                p.path = Self.path(pid)
                if p.uid == myUid {
                    p.args = readArgs(pid)
                    p.cwd = Self.cwd(pid)
                    if p.path.contains(".xpc/") || p.path.contains(".appex/") {
                        p.responsible = Self.responsiblePid(pid)
                    }
                }
                p.lock = Describer.lockReason(path: p.path, name: p.exeName, uid: p.uid, myUid: myUid,
                                              pid: pid, selfPid: myPid)
                if p.uid == myUid, p.lock == nil, Describer.outerBundle(p.path) == nil {
                    p.label = Describer.toolLabel(exe: p.exeName, args: p.args)
                }
                p.cached = true
                // La relectura se reparte en el tiempo para que no caigan todas en la misma vuelta.
                let jitter = Double(pid % 16) / 16 * Config.staticInfoTTL * 0.5
                statics[pid] = StaticInfo(start: start, path: p.path, args: p.args, cwd: p.cwd,
                                          responsible: p.responsible, lock: p.lock, label: p.label,
                                          readAt: wallNow - jitter)
            }

            // Consumo: directo para los propios; el resto queda para `ps`.
            if let u = rusage(pid) {
                cpuNs[pid] = u.cpuNs
                p.mem = u.footprint
            } else {
                needPs = true
            }
            procs.append(p)
        }

        if needPs {
            let ps = Self.runPs()
            topLock.lock()
            let realMem = topMem
            topLock.unlock()
            for i in procs.indices where cpuNs[procs[i].pid] == nil {
                if let row = ps[procs[i].pid] {
                    cpuNs[procs[i].pid] = row.cpuNs
                    procs[i].mem = realMem[procs[i].pid] ?? row.rss
                }
            }
        }

        // Porcentaje de procesador: tiempo usado entre lecturas sobre tiempo transcurrido.
        let elapsed = prevTime > 0 ? Double(now &- prevTime) : 0
        var next: [pid_t: Prev] = [:]
        next.reserveCapacity(procs.count)
        for i in procs.indices {
            let pid = procs[i].pid
            guard let ns = cpuNs[pid] else { continue }
            next[pid] = Prev(start: procs[i].start, cpuNs: ns)
            if let old = prev[pid], old.start == procs[i].start, elapsed > 0 {
                procs[i].cpu = ns >= old.cpuNs ? Double(ns - old.cpuNs) / elapsed * 100 : 0
            } else if prevTime > 0 {
                // Proceso nuevo desde la lectura anterior: promedio desde que arrancó.
                let life = wallNow - Double(procs[i].start) / 1_000_000
                if life > 0.05 { procs[i].cpu = min(Double(ns) / 1e9 / life * 100, 100 * 64) }
            }
        }
        prev = next
        prevTime = now

        // kernel_task (pid 0) solo se puede leer con `top`.
        topLock.lock()
        let kCPU = kernelCPU, kMem = kernelMem
        topLock.unlock()
        if kMem != nil || kCPU != nil {
            if let i = procs.firstIndex(where: { $0.pid == 0 }) {
                procs[i].cpu = kCPU; procs[i].mem = kMem
            } else {
                var k = ProcInfo(pid: 0, ppid: 0, uid: 0, comm: "kernel_task", start: 0)
                k.cpu = kCPU; k.mem = kMem
                procs.append(k)
            }
        }

        // Limpieza de lo guardado de procesos que ya no existen.
        if statics.count > procs.count + 200 {
            let alive = Set(procs.map(\.pid))
            statics = statics.filter { alive.contains($0.key) }
            ports = ports.filter { alive.contains($0.key) }
        }
        return procs
    }

    func sample() -> Snapshot {
        refreshTopIfDue()
        let procs = sampleProcs()
        var groups = Describer.build(procs: procs, myUid: myUid, selfPid: myPid)

        // Puertos en escucha: solo para las herramientas que pueden llegar a mostrarse.
        let byCPU = groups.indices.sorted { groups[$0].cpu > groups[$1].cpu }.prefix(Config.rows + 6)
        let byMem = groups.indices.sorted { groups[$0].mem > groups[$1].mem }.prefix(Config.rows + 6)
        for i in Set(byCPU).union(byMem) where groups[i].kind == .tool || groups[i].kind == .process {
            var found = Set<Int>()
            for m in groups[i].members.prefix(40) { found.formUnion(listeningPorts(m.pid, start: m.start)) }
            groups[i].ports = found.sorted()
        }

        var snap = Snapshot(groups: groups, procs: procs, procCount: procs.count)
        if let me = procs.first(where: { $0.pid == myPid }) {
            snap.selfCPU = me.cpu
            snap.selfMem = me.mem
        }
        return snap
    }

    // MARK: - Lecturas del sistema

    static func listKinfo() -> [kinfo_proc] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0 else { return [] }
        let stride = MemoryLayout<kinfo_proc>.stride
        let cap = size / stride + 64
        var buf = [kinfo_proc](repeating: kinfo_proc(), count: cap)
        size = cap * stride
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return [] }
        return Array(buf.prefix(size / stride))
    }

    /// Datos de un solo proceso, o nil si ya no existe.
    static func kinfo(_ pid: pid_t) -> kinfo_proc? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var k = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &k, &size, nil, 0) == 0, size > 0, k.kp_proc.p_pid == pid else { return nil }
        return k
    }

    static func startTime(_ k: kinfo_proc) -> UInt64 {
        let tv = k.kp_proc.p_un.__p_starttime
        return UInt64(max(tv.tv_sec, 0)) * 1_000_000 + UInt64(max(tv.tv_usec, 0))
    }

    static func comm(_ k: kinfo_proc) -> String {
        withUnsafePointer(to: k.kp_proc.p_comm) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) { String(cString: $0) }
        }
    }

    static func path(_ pid: pid_t) -> String {
        var buf = [CChar](repeating: 0, count: 4096)
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        return n > 0 ? String(cString: buf) : ""
    }

    static func cwd(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let s = withUnsafePointer(to: info.pvi_cdir.vip_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        return s.isEmpty ? nil : s
    }

    private func rusage(_ pid: pid_t) -> (cpuNs: UInt64, footprint: UInt64)? {
        var ru = rusage_info_v4()
        let r = withUnsafeMutablePointer(to: &ru) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        guard r == 0 else { return nil }
        let ticks = ru.ri_user_time + ru.ri_system_time
        let ns = ticks * UInt64(timebase.numer) / UInt64(max(timebase.denom, 1))
        return (ns, ru.ri_phys_footprint)
    }

    /// Comando completo de un proceso propio (KERN_PROCARGS2).
    private func readArgs(_ pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = argBuffer.count
        let ok = argBuffer.withUnsafeMutableBytes { sysctl(&mib, 3, $0.baseAddress, &size, nil, 0) == 0 }
        guard ok, size > MemoryLayout<Int32>.size else { return [] }
        return argBuffer.withUnsafeBytes { raw -> [String] in
            let argc = Int(raw.load(as: Int32.self))
            var i = MemoryLayout<Int32>.size
            while i < size, raw[i] != 0 { i += 1 }      // ruta del ejecutable
            while i < size, raw[i] == 0 { i += 1 }      // relleno
            var out: [String] = []
            while out.count < argc, i < size {
                let begin = i
                while i < size, raw[i] != 0 { i += 1 }
                out.append(String(decoding: UnsafeRawBufferPointer(rebasing: raw[begin..<i]), as: UTF8.self))
                i += 1
            }
            return out
        }
    }

    /// `ps` corre con permisos del sistema y ve el consumo de todos los procesos.
    static func runPs() -> [pid_t: (cpuNs: UInt64, rss: UInt64)] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-axo", "pid=,time=,rss="]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        var out: [pid_t: (cpuNs: UInt64, rss: UInt64)] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let f = line.split(separator: " ", omittingEmptySubsequences: true)
            guard f.count >= 3, let pid = pid_t(f[0]), let rssKB = UInt64(f[2]) else { continue }
            out[pid] = (parsePsTime(String(f[1])), rssKB * 1024)
        }
        return out
    }

    /// Convierte el tiempo de `ps` ("8:47.03", "1:02:03.50", "2-01:02:03") a nanosegundos.
    static func parsePsTime(_ s: String) -> UInt64 {
        var days = 0.0
        var rest = Substring(s)
        if let dash = s.firstIndex(of: "-") {
            days = Double(s[..<dash]) ?? 0
            rest = s[s.index(after: dash)...]
        }
        let parts = rest.split(separator: ":").map { Double($0) ?? 0 }
        var seconds = 0.0
        for p in parts { seconds = seconds * 60 + p }
        seconds += days * 86_400
        return UInt64(max(seconds, 0) * 1e9)
    }

    // MARK: - Puertos en escucha

    func listeningPorts(_ pid: pid_t, start: UInt64) -> [Int] {
        let now = Date().timeIntervalSince1970
        if let c = ports[pid], c.start == start, now - c.readAt < Config.staticInfoTTL { return c.ports }
        let found = Self.readListeningPorts(pid)
        ports[pid] = (start, found, now)
        return found
    }

    static func readListeningPorts(_ pid: pid_t) -> [Int] {
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / stride + 16)
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * stride))
        guard got > 0 else { return [] }
        var out = Set<Int>()
        let infoSize = Int32(MemoryLayout<socket_fdinfo>.size)
        for fd in fds.prefix(Int(got) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var si = socket_fdinfo()
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &si, infoSize) == infoSize else { continue }
            guard si.psi.soi_kind == SOCKINFO_TCP,
                  si.psi.soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN else { continue }
            let raw = UInt16(truncatingIfNeeded: si.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport)
            let port = Int(UInt16(bigEndian: raw))
            if port > 0 { out.insert(port) }
        }
        return out.sorted()
    }

    // MARK: - App responsable (para servicios XPC como los de WebKit)

    private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
    private static let responsibleFn: ResponsibleFn? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(sym, to: ResponsibleFn.self)
    }()

    static func responsiblePid(_ pid: pid_t) -> pid_t? {
        guard let fn = responsibleFn else { return nil }
        let r = fn(pid)
        return r > 1 && r != pid ? r : nil
    }
}
