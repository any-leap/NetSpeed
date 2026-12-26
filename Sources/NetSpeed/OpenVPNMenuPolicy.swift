enum OpenVPNMenuAction: Equatable {
    case none
    case connect
    case disconnect
}

enum OpenVPNMenuPolicy {
    static func action(isOpenVPNConfigured: Bool, isOpenVPNRunning: Bool) -> OpenVPNMenuAction {
        guard isOpenVPNConfigured else { return .none }
        return isOpenVPNRunning ? .disconnect : .connect
    }
}
