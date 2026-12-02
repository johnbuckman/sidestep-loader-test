@_exported import PayloadManifest

#if canImport(UIKit)
import UIKit

public extension LoadedPayload {
    /// `UIViewController *sidestep_payload_root(void)`, returned retained: the payload's UI.
    func rootViewController() -> UIViewController? {
        guard let s = symbol("sidestep_payload_root") else { return nil }
        typealias F = @convention(c) () -> UnsafeMutableRawPointer?
        guard let p = unsafeBitCast(s, to: F.self)() else { return nil }
        return Unmanaged<UIViewController>.fromOpaque(p).takeRetainedValue()
    }
}
#endif
