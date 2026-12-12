import AVFoundation

/// A camera as the picker shows it.
struct CameraDevice: Identifiable, Hashable {
    enum Kind: Int, Comparable {
        // The order cameras are listed in, and the order Booth falls back through.
        case continuity
        case builtIn
        case external
        case deskView

        static func < (lhs: Kind, rhs: Kind) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    let id: String
    let name: String
    let kind: Kind
    let isTablet: Bool

    init(id: String, name: String, kind: Kind, isTablet: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isTablet = isTablet
    }

    init(_ device: AVCaptureDevice) {
        id = device.uniqueID
        name = device.localizedName
        isTablet = device.modelID.hasPrefix("iPad")
        if device.deviceType == .deskViewCamera {
            kind = .deskView
        } else if device.deviceType == .continuityCamera || device.isContinuityCamera {
            kind = .continuity
        } else if device.deviceType == .builtInWideAngleCamera {
            kind = .builtIn
        } else {
            kind = .external
        }
    }

    var symbol: String {
        switch kind {
        case .continuity: isTablet ? "ipad" : "iphone"
        case .deskView: "deskview"
        case .builtIn: "laptopcomputer"
        case .external: "web.camera"
        }
    }

    /// The line under the name in the picker.
    var detail: String {
        switch kind {
        case .continuity: "\(isTablet ? "iPad" : "iPhone") · Continuity Camera"
        case .deskView: "Looks down at your desk"
        case .builtIn: "Built in"
        case .external: "Connected camera"
        }
    }

    /// Cameras that point at you are shown mirrored. Desk View points at the desk, so it is not.
    var facesUser: Bool { kind != .deskView }
}

struct Microphone: Identifiable, Hashable {
    let id: String
    let name: String
}

/// Which camera the user asked for.
enum CameraChoice: Hashable {
    /// Whichever camera macOS prefers right now. An iPhone brought close takes over, then hands back.
    case automatic
    case device(String)

    init(storage: String?) {
        if let storage, !storage.isEmpty, storage != "automatic" {
            self = .device(storage)
        } else {
            self = .automatic
        }
    }

    var storage: String {
        switch self {
        case .automatic: "automatic"
        case .device(let id): id
        }
    }
}
