import Foundation
import ServiceManagement

/// Abrir el monitor al iniciar sesión. Hay dos formas y se usa una sola (ver `mode`):
/// - `.system`: el interruptor de macOS (Ajustes del Sistema > General > Ítems de inicio).
/// - `.agent`: un agente de inicio clásico, un archivo en ~/Library/LaunchAgents.
enum LoginItem {
    enum Mode { case system, agent }
    static let mode: Mode = .system

    static var agentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(Config.bundleID).plist")
    }

    static var isEnabled: Bool {
        switch mode {
        case .system: return SMAppService.mainApp.status == .enabled
        case .agent: return FileManager.default.fileExists(atPath: agentURL.path)
        }
    }

    static var statusText: String {
        switch mode {
        case .system:
            switch SMAppService.mainApp.status {
            case .enabled: return "activado (ítem de inicio de macOS)"
            case .notRegistered, .notFound: return "desactivado"
            case .requiresApproval: return "pendiente: actívalo en Ajustes del Sistema > General > Ítems de inicio"
            @unknown default: return "desconocido"
            }
        case .agent:
            return isEnabled ? "activado (agente en \(agentURL.path))" : "desactivado"
        }
    }

    static func setEnabled(_ on: Bool) throws {
        switch mode {
        case .system:
            if on {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else if [.enabled, .requiresApproval].contains(SMAppService.mainApp.status) {
                try SMAppService.mainApp.unregister()
            }
        case .agent:
            if on {
                let plist: [String: Any] = [
                    "Label": Config.bundleID,
                    "ProgramArguments": ["/usr/bin/open", "-g", Bundle.main.bundlePath],
                    "RunAtLoad": true,
                    "LimitLoadToSessionType": "Aqua",
                ]
                let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                try FileManager.default.createDirectory(at: agentURL.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try data.write(to: agentURL, options: .atomic)
            } else if FileManager.default.fileExists(atPath: agentURL.path) {
                try FileManager.default.removeItem(at: agentURL)
            }
        }
    }
}
