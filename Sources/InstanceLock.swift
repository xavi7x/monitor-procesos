import Foundation
import Darwin

/// Garantiza una sola copia del monitor en la barra de menú. Usa un candado de archivo que el
/// sistema suelta solo cuando el proceso termina, así que nunca queda trabado. Los modos de
/// línea de comandos (--estado, --dump, etc.) no lo toman.
enum InstanceLock {
    private static let path = NSTemporaryDirectory() + "monitor-procesos.lock"
    private static var fd: Int32 = -1

    /// Lo toma para esta copia. Falso si ya hay otra corriendo.
    static func acquire() -> Bool {
        let f = open(path, O_CREAT | O_RDWR, 0o600)
        guard f >= 0 else { return true }   // sin archivo no hay cómo saber: se deja arrancar
        if flock(f, LOCK_EX | LOCK_NB) != 0 {
            close(f)
            return false
        }
        fd = f
        return true
    }

    /// ¿Hay una copia corriendo en la barra de menú?
    static var isHeld: Bool {
        let f = open(path, O_CREAT | O_RDWR, 0o600)
        guard f >= 0 else { return false }
        defer { close(f) }
        if flock(f, LOCK_EX | LOCK_NB) == 0 {
            flock(f, LOCK_UN)
            return false
        }
        return true
    }
}
