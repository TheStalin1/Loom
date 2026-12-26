import Foundation
import LoomGeometry
import LoomCore

extension LoomShaderPass {
    static func list(_ value: Value, trusted: Bool, theme: LoomTheme, space: CGColorSpace) -> [LoomShaderPass]? {
        list(value, trusted: trusted) { LoomShaderState.pack($0, theme: theme, space: space) }
    }
}
