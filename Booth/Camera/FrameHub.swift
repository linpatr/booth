import CoreImage
import Foundation

/// Holds the newest camera frame so the capture queue can hand it to the views without waiting on them.
final class FrameHub: @unchecked Sendable {
    struct Snapshot {
        /// The frame as shown: mirrored if mirroring is on, with the effect applied.
        let image: CIImage?
        /// The same frame before the effect, used to draw the effect thumbnails.
        let plain: CIImage?
        /// The camera's whole picture, before the cut, the zoom, mirroring and the effect. A camera still is
        /// compared with it to find the same picture in the still.
        let source: CIImage?
        /// Goes up by one for every frame, so a view can tell whether it has drawn this one.
        let sequence: UInt64
    }

    private let lock = NSLock()
    private var image: CIImage?
    private var plain: CIImage?
    private var source: CIImage?
    private var sequence: UInt64 = 0

    func publish(image: CIImage, plain: CIImage, source: CIImage) {
        lock.lock()
        self.image = image
        self.plain = plain
        self.source = source
        sequence &+= 1
        lock.unlock()
    }

    func snapshot() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        return Snapshot(image: image, plain: plain, source: source, sequence: sequence)
    }

    func clear() {
        lock.lock()
        image = nil
        plain = nil
        source = nil
        sequence &+= 1
        lock.unlock()
    }
}
