import Foundation

/// Where something is processed. The app always says it with the same words.
enum ProcessingPlace: Equatable, Sendable {
    case thisMac
    /// A model that Ollama offers and the computers of someone else run.
    case cloud(host: String)

    var isThisMac: Bool { self == .thisMac }

    var text: String {
        switch self {
        case .thisMac: return TXL.t("place.thisMac", "en este Mac")
        case .cloud(let host): return TXL.f("place.cloud", "en la nube (%@)", host)
        }
    }
}

/// A model that the user can choose for the AI.
struct AIModel: Equatable, Sendable {
    let name: String
    let place: ProcessingPlace

    /// For a menu: the ones of the cloud say so.
    var title: String { place.isThisMac ? name : TXL.f("ai.model.cloud", "%@ · en la nube", name) }
}

/// What Ollama tells about a model in `/api/tags`. The ones of its cloud say who runs them.
struct OllamaModel: Decodable, Equatable {
    let name: String
    let remoteHost: String?

    enum CodingKeys: String, CodingKey {
        case name
        case remoteHost = "remote_host"
    }

    var place: ProcessingPlace {
        if let remoteHost, !remoteHost.isEmpty { return .cloud(host: URL(string: remoteHost)?.host() ?? remoteHost) }
        // «gpt-oss:120b-cloud», in the versions that only say it in the name.
        return name.lowercased().hasSuffix("cloud") ? .cloud(host: "ollama.com") : .thisMac
    }
}

/// The models of the cloud that the user has allowed. Nothing is sent to the others.
enum CloudPermission {
    static let key = "ai.cloud.allowed"

    private static var allowed: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    static func isAllowed(_ model: String) -> Bool { allowed.contains(model) }

    static func set(_ model: String, isAllowed: Bool) {
        UserDefaults.standard.set(allowed.filter { $0 != model } + (isAllowed ? [model] : []), forKey: key)
    }
}
