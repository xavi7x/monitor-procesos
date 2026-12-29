import Foundation

/// Ajustes del monitor. Cambia un valor aquí y vuelve a correr `./instalar.sh`.
enum Config {
    static let bundleID = "local.monitor-procesos"
    static let appName = "Monitor de Procesos"

    // Cada cuánto se actualiza (segundos).
    static let intervalOpen: TimeInterval = 2      // con el menú abierto
    static let firstOpenDelay: TimeInterval = 1    // primera medición al abrir
    static let intervalClosed: TimeInterval = 10   // con el menú cerrado (solo totales)

    // Lectura lenta con `top` (kernel_task y memoria real de los procesos del sistema), en segundos.
    static let topSecondRun: UInt64 = 5
    static let topInterval: UInt64 = 30

    // Cuántas filas muestra la lista.
    static let rows = 8

    // Umbrales del ícono de la barra de menú (porcentaje del total del equipo).
    static let cpuWarn = 70.0
    static let cpuCritical = 90.0
    static let memWarn = 85.0
    static let memCritical = 93.0

    // Cuánto se espera después del cierre amable antes de ofrecer el forzado.
    static let graceSeconds: TimeInterval = 5

    // Cada cuánto se vuelven a leer el comando y la carpeta de un proceso.
    static let staticInfoTTL: TimeInterval = 30

    /// Rutas donde viven los procesos del sistema. Nunca se ofrece detenerlos.
    static let systemPrefixes = [
        "/System/Library/", "/usr/libexec/", "/usr/sbin/", "/sbin/",
        "/Library/Apple/", "/System/Cryptexes/OS/", "/System/Volumes/Preboot/Cryptexes/OS/",
        "/System/iOSSupport/", "/System/Installation/",
    ]

    /// Nombres de procesos del sistema, por si corren desde otra ruta.
    static let systemNames: Set<String> = [
        "kernel_task", "launchd", "WindowServer", "loginwindow", "trustd", "mds", "mds_stores",
        "mdworker", "mdworker_shared", "mdsync", "XprotectService", "XProtect", "syspolicyd",
        "securityd", "opendirectoryd", "coreaudiod", "cfprefsd", "distnoted", "logd", "notifyd",
        "configd", "powerd", "bluetoothd", "airportd", "Finder", "Dock", "SystemUIServer",
        "ControlCenter", "NotificationCenter", "Spotlight", "WindowManager", "universalaccessd",
        "launchservicesd", "tccd", "runningboardd", "coreservicesd", "sysmond", "hidd",
        "UserEventAgent", "backupd", "softwareupdated", "nsurlsessiond", "apsd", "mDNSResponder",
        "symptomsd", "sandboxd", "endpointsecurityd", "amfid", "diskarbitrationd", "fseventsd",
        "corebrightnessd", "thermalmonitord", "locationd", "sharingd", "rapportd",
        "identityservicesd", "cloudd", "bird", "accountsd", "secd", "lsd", "pboard", "usernoted",
        "TextInputMenuAgent", "AirPlayXPCHelper", "corespotlightd", "spotlightknowledged",
    ]

    /// Procesos del sistema que se muestran juntos bajo un mismo nombre.
    static let families: [String: String] = [
        "mds": "Spotlight", "mds_stores": "Spotlight", "mdworker": "Spotlight",
        "mdworker_shared": "Spotlight", "mdsync": "Spotlight", "corespotlightd": "Spotlight",
        "spotlightknowledged": "Spotlight",
        "XprotectService": "XProtect", "XProtect": "XProtect", "XProtectPluginService": "XProtect",
        "XProtectBehaviorService": "XProtect",
    ]

    /// Qué hace cada proceso del sistema, en simple.
    static let hints: [String: String] = [
        "Spotlight": "indexa archivos para la búsqueda",
        "XProtect": "antivirus de macOS",
        "kernel_task": "núcleo de macOS",
        "WindowServer": "dibuja la pantalla",
        "trustd": "revisa certificados y firmas",
        "syspolicyd": "revisa apps y archivos nuevos (Gatekeeper)",
        "launchd": "arranca los servicios de macOS",
        "sysmond": "da datos al Monitor de Actividad",
        "coreaudiod": "sonido",
        "bluetoothd": "Bluetooth",
        "cloudd": "iCloud",
        "bird": "iCloud Drive",
        "backupd": "Time Machine",
        "softwareupdated": "actualizaciones de macOS",
        "logd": "registros del sistema",
        "fseventsd": "avisa de cambios en archivos",
        "mDNSResponder": "red local y DNS",
        "nsurlsessiond": "descargas en segundo plano",
        "tccd": "permisos de privacidad",
        "runningboardd": "administra las apps abiertas",
        "Finder": "Finder",
        "Dock": "Dock",
    ]

    /// Herramientas de desarrollo cuyo corte a la mitad se nota (pruebas, builds, servidores).
    static let jsRuntimes: Set<String> = ["node", "bun", "deno", "tsx", "ts-node", "nodejs"]
    static let packageRunners: Set<String> = ["npm", "npx", "pnpm", "pnpx", "yarn", "bunx"]
    static let shells: Set<String> = ["zsh", "bash", "sh", "fish", "dash", "ksh", "tcsh"]
}
