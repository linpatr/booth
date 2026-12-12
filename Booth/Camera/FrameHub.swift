import CoreImage
import Foundation

/// Holds the newest camera frame so the capture queue can hand it to the views without waiting on them.
final class FrameHub: @unchecked Sendable {
    struct Snapshot {
        /// The frame as shown: mirrored if mirroring is on, with the effect applied.
        let image: CIImage?
        /// The same frame before the effect, used to draw the effect thumbnails.
        let plain: CIImage?
        /// Goes up by one for every frame, so a view can tell whether it has drawn this one.
        let sequence: UInt64
    }

    private let lock = NSLock()
    private var image: CIImage?
    private var plain: CIImage?
    private var sequence: UInt64 = 0

    func publish(image: CIImage, plain: CIImage) {
        lock.lock()
        self.image = image
        self.plain = plain
        sequence &+= 1
        lock.unlock()
    }

    func snapshot() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        return Snapshot(image: image, plain: plain, sequence: sequence)
    }

    func clear() {
        lock.lock()
        image = nil
        plain = nil
        sequence &+= 1
        lock.unlock()
    }
}
