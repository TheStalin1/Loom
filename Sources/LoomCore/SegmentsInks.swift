import Foundation

public struct LoomSegmentsInks: Equatable {
    public static let disabledOpacity: CGFloat = 0.45

    public let isWhite: Bool
    public let pillAlpha: CGFloat

    public init(backdrop: Value, darkTheme: Bool) {
        let tinted = LoomSegmentsGeometry.isTinted(backdrop), dark = LoomSegmentsGeometry.isDark(backdrop)
        isWhite = tinted || dark
        pillAlpha = tinted ? 0.15 : dark || darkTheme ? 0.1 : 0.075
    }
}
