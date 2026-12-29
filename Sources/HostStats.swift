import Foundation
import Darwin

/// Totales del equipo: procesador, memoria y carga. Lecturas baratas, sin privilegios.
final class HostStats {
    struct Reading {
        var cpuPercent: Double = 0        // 0 a 100, sobre todos los núcleos
        var memUsed: UInt64 = 0
        var memTotal: UInt64 = 0
        var memPercent: Double = 0
        var pressure: Int = 1             // 1 normal, 2 advertencia, 4 crítica
        var load1: Double = 0
        var cores: Int = 0
    }

    private let host = mach_host_self()
    private var prevTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var lastCPU: Double = 0
    private let pageSize: UInt64 = {
        var size: vm_size_t = 0
        host_page_size(mach_host_self(), &size)
        return UInt64(size)
    }()
    private let memTotal: UInt64 = {
        var v: UInt64 = 0
        var len = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &v, &len, nil, 0)
        return v
    }()
    private let cores = ProcessInfo.processInfo.activeProcessorCount

    func read() -> Reading {
        var r = Reading()
        r.cores = cores
        r.memTotal = memTotal

        // Procesador: diferencia de ticks desde la lectura anterior.
        var cpu = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &cpu) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        if kr == KERN_SUCCESS {
            let now = (user: UInt64(cpu.cpu_ticks.0), system: UInt64(cpu.cpu_ticks.1),
                       idle: UInt64(cpu.cpu_ticks.2), nice: UInt64(cpu.cpu_ticks.3))
            if let p = prevTicks {
                let busy = (now.user &- p.user) + (now.system &- p.system) + (now.nice &- p.nice)
                let total = busy + (now.idle &- p.idle)
                if total > 0 { lastCPU = Double(busy) / Double(total) * 100 }
            }
            prevTicks = now
        }
        r.cpuPercent = lastCPU

        // Memoria usada como la muestra el Monitor de Actividad: apps + reservada + comprimida.
        var vm = vm_statistics64()
        var vmCount = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let kr2 = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &vmCount)
            }
        }
        if kr2 == KERN_SUCCESS {
            let app = UInt64(vm.internal_page_count) &- UInt64(vm.purgeable_count)
            let used = (app + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)) * pageSize
            r.memUsed = min(used, memTotal)
            if memTotal > 0 { r.memPercent = Double(r.memUsed) / Double(memTotal) * 100 }
        }

        var level: Int32 = 1
        var len = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &len, nil, 0) == 0 {
            r.pressure = Int(level)
        }

        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) > 0 { r.load1 = loads[0] }
        return r
    }
}

enum Level: Int, Comparable {
    case normal = 0, warn = 1, critical = 2
    static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }

    static func cpu(_ percent: Double) -> Level {
        percent >= Config.cpuCritical ? .critical : (percent >= Config.cpuWarn ? .warn : .normal)
    }

    static func mem(_ percent: Double, pressure: Int) -> Level {
        if percent >= Config.memCritical || pressure >= 4 { return .critical }
        if percent >= Config.memWarn || pressure >= 2 { return .warn }
        return .normal
    }
}
