import Foundation

/// Rastrea archivos en carpetas vigiladas y determina cuándo han completado su escritura o descarga
/// esperando a que su tamaño y fecha de modificación permanezcan estables durante un intervalo determinado.
public struct FileStabilityTracker: Sendable {

    private struct Observation: Sendable {
        let size: Int64
        let modified: Date
        let firstSeenAt: Date
    }

    public let requiredStableInterval: TimeInterval
    private var observations: [String: Observation] = [:]

    public init(requiredStableInterval: TimeInterval = 2.0) {
        self.requiredStableInterval = requiredStableInterval
    }

    /// Lista de rutas que están actualmente siendo vigiladas a la espera de estabilizarse.
    public var pendingPaths: [String] {
        Array(observations.keys)
    }

    /// Comprueba si una ruta está actualmente en seguimiento pendiente de estabilizarse.
    public func isPending(_ path: String) -> Bool {
        observations[path] != nil
    }

    /// Observa el estado actual de un archivo. Devuelve `true` si el archivo ha estado estable
    /// con el mismo tamaño (> 0) y fecha de modificación durante al menos `requiredStableInterval`.
    @discardableResult
    public mutating func observe(path: String, size: Int64, modified: Date, now: Date) -> Bool {
        guard size > 0 else {
            observations[path] = Observation(size: size, modified: modified, firstSeenAt: now)
            return false
        }

        if let existing = observations[path], existing.size == size, existing.modified == modified {
            if now.timeIntervalSince(existing.firstSeenAt) >= requiredStableInterval {
                observations.removeValue(forKey: path)
                return true
            }
            return false
        } else {
            observations[path] = Observation(size: size, modified: modified, firstSeenAt: now)
            return false
        }
    }

    /// Olvida una observación (por ejemplo si el archivo desaparece o se cancela la copia).
    public mutating func forget(_ path: String) {
        observations.removeValue(forKey: path)
    }

    /// Comprueba si el nombre de archivo corresponde a un archivo temporal, oculto o de descarga incompleta.
    public static func isIgnoredName(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.hasPrefix(".") || lower.hasPrefix("~$") {
            return true
        }

        let ignoredSuffixes = [
            ".part",
            ".partial",
            ".download",
            ".crdownload",
            ".icloud",
            ".tmp",
            ".opdownload"
        ]

        return ignoredSuffixes.contains { lower.hasSuffix($0) }
    }
}
