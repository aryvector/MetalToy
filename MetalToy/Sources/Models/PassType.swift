import Foundation

enum PassType: String, CaseIterable, Codable, Hashable, Comparable {
    case bufferA = "Buffer A"
    case bufferB = "Buffer B"
    case bufferC = "Buffer C"
    case bufferD = "Buffer D"
    case image = "Image"

    var shortName: String {
        switch self {
        case .bufferA: return "A"
        case .bufferB: return "B"
        case .bufferC: return "C"
        case .bufferD: return "D"
        case .image: return "Img"
        }
    }

    static var bufferPasses: [PassType] { [.bufferA, .bufferB, .bufferC, .bufferD] }

    static var renderOrder: [PassType] { [.bufferA, .bufferB, .bufferC, .bufferD, .image] }

    private var sortIndex: Int {
        switch self {
        case .bufferA: return 0
        case .bufferB: return 1
        case .bufferC: return 2
        case .bufferD: return 3
        case .image: return 4
        }
    }

    static func < (lhs: PassType, rhs: PassType) -> Bool {
        lhs.sortIndex < rhs.sortIndex
    }
}

enum ChannelInput: Codable, Hashable {
    case none
    case buffer(PassType)
    case texture(URL)

    var displayName: String {
        switch self {
        case .none: return "None"
        case .buffer(let pass): return pass.rawValue
        case .texture(let url): return url.lastPathComponent
        }
    }
}

struct PassConfig: Codable {
    var channels: [ChannelInput]

    init() {
        channels = [.none, .none, .none, .none]
    }
}

struct MultiPassManifest: Codable {
    var enabledPasses: [PassType]
    var passConfigs: [PassType: PassConfig]
}
