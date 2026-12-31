import CoreImage
import Foundation
import AlbaCore

final class RenderPipeline {
    let renderer = Renderer()
    private let work = OperationQueue()
    private let quick = OperationQueue()
    private let lock = NSLock()
    private var smalls: [String: CIImage] = [:]
    private var smallOrder: [String] = []
    /// The longest side of the small pictures, and how many of them stay in memory.
    var smallSize: CGFloat = 360, smallCount = 300
    private var warmed: Set<WarmUp.Camera> = []

    init() {
        work.maxConcurrentOperationCount = 3
        work.qualityOfService = .userInitiated
        quick.maxConcurrentOperationCount = 2
        quick.qualityOfService = .userInitiated
    }

    /// The camera's own small picture, shown until the real thumbnail is ready.
    func placeholder(_ url: URL, done: @escaping (CGImage) -> Void) {
        quick.addOperation {
            if let image = autoreleasepool(invoking: { EmbeddedPreview.image(url) }) { DispatchQueue.main.async { done(image) } }
        }
    }

    /// Each camera model once, as soon as it is known that its photos may come.
    func warmUp(_ camera: WarmUp.Camera) {
        lock.lock()
        let new = warmed.insert(camera).inserted
        lock.unlock()
        if new { WarmUp.raw(camera) }
    }

    func warmUp(_ library: URL) {
        DispatchQueue.global(qos: .utility).async { [self] in WarmUp.cameras(in: library).forEach(warmUp) }
        DispatchQueue.global(qos: .utility).async { [renderer] in WarmUp.filters(renderer) }
    }

    func small(_ url: URL) throws -> CIImage {
        lock.lock()
        let hit = smalls[url.path]
        lock.unlock()
        if let hit { return hit }
        let image = renderer.materialize(try ImageLoader.load(url, maxPixel: smallSize))
        lock.lock()
        smalls[url.path] = image
        smallOrder.append(url.path)
        if smallOrder.count > smallCount { smalls[smallOrder.removeFirst()] = nil }
        lock.unlock()
        return image
    }

    /// While the app is in the background nothing new is started, and what was under way is done again later.
    var paused: Bool {
        get { lock.lock(); defer { lock.unlock() }; return resting }
        set {
            lock.lock()
            resting = newValue
            if newValue { (smalls, smallOrder) = ([:], []) }
            lock.unlock()
            work.isSuspended = newValue
        }
    }
    private var resting = false

    func thumbnail(_ url: URL, _ request: RenderRequest, done: @escaping (CGImage?) -> Void) {
        work.addOperation { [self] in
            let image = autoreleasepool { (try? small(url)).flatMap { renderer.cgImage(renderer.render($0, request)) } }
            if paused { return thumbnail(url, request, done: done) }
            DispatchQueue.main.async { done(image) }
        }
    }

    func inspect(_ url: URL, done: @escaping (PhotoInfo, PhotoAnalysis?) -> Void) {
        work.addOperation { [self] in
            autoreleasepool {
                let info = ImageLoader.info(url)
                let analysis = (try? ImageLoader.load(url, maxPixel: 1200)).map { Analyzer.analyze(renderer.materialize($0), context: renderer.context) }
                if paused { return inspect(url, done: done) }
                DispatchQueue.main.async { done(info, analysis) }
            }
        }
    }
}
