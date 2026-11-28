import Foundation

/// Why the phone could not take the picture the tutor asked for (`capture_request`). Sent as
/// `photo{requestId, error}` (PROTOCOL section 4): the tutor reads `reason` and tells the student it cannot see,
/// instead of waiting out its timeout. One short line in Vietnamese, the tutor's language.
public enum CaptureFailure: String, Sendable, CaseIterable {
    /// The student turned the camera off in the call.
    case cameraOff
    /// The app is in Picture in Picture and the phone does not give the camera to it there.
    case background
    /// No camera permission.
    case permission
    /// The capture session was interrupted (a phone call, another app using the camera).
    case interrupted
    /// No camera, or it is busy or broken.
    case unavailable
    /// The capture itself failed (or the picture could not be encoded).
    case failed

    public var reason: String {
        switch self {
        case .cameraOff: return "Học sinh đang tắt camera."
        case .background: return "App đang thu nhỏ nên điện thoại không cho dùng camera."
        case .permission: return "App chưa được cấp quyền dùng camera."
        case .interrupted: return "Camera đang bị gián đoạn (cuộc gọi hoặc app khác đang dùng)."
        case .unavailable: return "Camera của điện thoại không dùng được lúc này."
        case .failed: return "Chụp ảnh bị lỗi."
        }
    }
}
