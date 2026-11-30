import Foundation

// Arbiter applets (api doc/ARBITER_APPLETS.md): each thing Arbiter does on a worker Mac for an audience instead of the
// server (cut-outs, poster backgrounds, the sponsored content checker) is one applet. On the Mac an applet is one
// `ArbiterApplet`: a manifest, whether it's ready, and how it decides one piece of work. Arbiter's applet host starts
// a worker for each, tells the API which are ready (`AppletReport`), and lists their models for download.

/// What an applet declares on the Mac. Its `key` is its evaluation type on the API, where the other half of its
/// manifest (fallback, settling, erasing) lives.
public struct AppletManifest: Sendable, Hashable, Identifiable {
    /// How much of the Mac a piece of work takes. At most one heavy piece runs at a time across every applet and
    /// audience, so two big models never load together.
    public enum Resource: String, Sendable, Hashable { case light, heavy }

    public let key: String
    public let version: Int
    /// Shown in Settings.
    public let name: String
    /// The console's Workers page row that turns it on and sets its hours (the API's manifest `worker.key`).
    public let workerKey: String
    public let resource: Resource
    /// Whether it reads with the decisions model chosen in Settings, rather than (or as well as) its own files.
    public let usesDecisionsModel: Bool
    /// The files it needs, which Settings → Models offers to download.
    public let models: [AppletModelFile]

    public var id: String { key }

    public init(key: String, version: Int = 1, name: String, workerKey: String, resource: Resource = .light,
                usesDecisionsModel: Bool = false, models: [AppletModelFile] = []) {
        self.key = key; self.version = version; self.name = name; self.workerKey = workerKey
        self.resource = resource; self.usesDecisionsModel = usesDecisionsModel; self.models = models
    }
}

/// One file an applet can download: where from, what it must hash to, and the terms it comes under. Only weights whose
/// license allows commercial use belong here (`commercialUse`); the applet tests refuse any other.
public struct AppletModelFile: Sendable, Hashable, Identifiable {
    public let name: String
    public let use: String
    public let url: URL
    public let bytes: Int64?
    /// The SHA-256 the file must have, checked before it's moved into place; nil until it has been pinned.
    public let sha256: String?
    /// The folder in Arbiter's models folder it goes into.
    public let subfolder: String?
    /// The SPDX id of the weights' license (MIT, Apache-2.0), or the name of the model's own terms.
    public let license: String
    public let commercialUse: Bool
    /// What the notices must say about it, when its license asks for more than the name (Settings → Acknowledgements).
    public let notice: String?
    /// Whether the applet can run without it (a better model when it's there, a built-in one when it isn't).
    public let optional: Bool

    public var id: String { url.lastPathComponent }
    public var file: String { url.lastPathComponent }

    public init(name: String, use: String, url: URL, bytes: Int64? = nil, sha256: String? = nil,
                subfolder: String? = nil, license: String, commercialUse: Bool, notice: String? = nil,
                optional: Bool = false) {
        self.name = name; self.use = use; self.url = url; self.bytes = bytes; self.sha256 = sha256
        self.subfolder = subfolder; self.license = license; self.commercialUse = commercialUse; self.notice = notice
        self.optional = optional
    }
}

/// Whether an applet can take work on this Mac now.
public enum AppletReadiness: Sendable, Hashable {
    case ready
    /// Files it needs aren't downloaded yet (their names).
    case missingModels([String])
    /// It can't run here at all, or not yet: why.
    case unavailable(String)

    public var isReady: Bool { self == .ready }

    public var line: String {
        switch self {
        case .ready: return "Ready"
        case .missingModels(let names): return "Needs " + names.joined(separator: ", ")
        case .unavailable(let why): return why
        }
    }
}

/// What a Mac tells the API about one applet (Mutation.reportArbiterApplets).
public struct AppletReport: Sendable, Hashable, Codable {
    public let key: String
    public let version: Int
    public let ready: Bool

    public init(key: String, version: Int, ready: Bool) { self.key = key; self.version = version; self.ready = ready }
}

/// One applet on the Mac: it decides one piece of its work at a time, like any DecisionEngine.
public protocol ArbiterApplet: DecisionEngine {
    var manifest: AppletManifest { get }
    func readiness() -> AppletReadiness
}

extension ArbiterApplet {
    public var report: AppletReport {
        AppletReport(key: manifest.key, version: manifest.version, ready: readiness().isReady)
    }
}

/// Where applets report what they have ready; the cable queue does (StaffKitServices' CableWorkerQueue).
public protocol AppletReporter: Sendable {
    /// Tells the API which applets this Mac has, ready or not; answers the keys it may now be sent work for.
    func report(_ applets: [AppletReport]) async throws -> [String]
}
