import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Whether this device has Apple's on-device model, which tags events and
/// writes goal ideas. Nothing it's given leaves the device.
public enum OnDeviceModel {
    public static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }
}
