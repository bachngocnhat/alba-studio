import CoreImage
import Foundation
import AlbaCore

final class RenderPipeline {
    let renderer = Renderer()
    private let work = OperationQueue()
    private let lock = NSLock()
    private var smalls: [String: CIImage] = [:]
    private var smallOrder: [String] = []

    init() {
        work.maxConcurrentOperationCount = 3
        work.qualityOfService = .userInitiated
    }

    private func small(_ url: URL) throws -> CIImage {
        lock.lock()
        let hit = smalls[url.path]
        lock.unlock()
        if let hit { return hit }
        let image = renderer.materialize(try ImageLoader.load(url, maxPixel: 360))
        lock.lock()
        smalls[url.path] = image
        smallOrder.append(url.path)
        if smallOrder.count > 300 { smalls[smallOrder.removeFirst()] = nil }
        lock.unlock()
        return image
    }

    func thumbnail(_ url: URL, _ request: RenderRequest, done: @escaping (CGImage?) -> Void) {
        work.addOperation { [self] in
            let image = autoreleasepool { (try? small(url)).flatMap { renderer.cgImage(renderer.render($0, request)) } }
            DispatchQueue.main.async { done(image) }
        }
    }

    func inspect(_ url: URL, done: @escaping (PhotoInfo, PhotoAnalysis?) -> Void) {
        work.addOperation { [self] in
            autoreleasepool {
                let info = ImageLoader.info(url)
                let analysis = (try? ImageLoader.load(url, maxPixel: 1200)).map { Analyzer.analyze(renderer.materialize($0), context: renderer.context) }
                DispatchQueue.main.async { done(info, analysis) }
            }
        }
    }
}
