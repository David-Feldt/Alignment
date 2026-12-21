import AlignmentCore
import SwiftUI

public extension ActivityPurpose {
    /// Shades of the device's own colour, blue for the Mac and orange for the
    /// iPhone: darkest for Productive, lightest for Other. The same on both apps.
    func color(onMac: Bool) -> Color {
        let shades: [UInt32] = onMac
            ? [0x0D47A1, 0x1976D2, 0x42A5F5, 0x90CAF9, 0xC5DDF2]
            : [0xA84300, 0xE67000, 0xFF9E2C, 0xFFC680, 0xF5DCBF]
        return Color(hex: shades[Self.allCases.firstIndex(of: self) ?? shades.count - 1])
    }
}
