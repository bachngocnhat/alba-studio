import CoreImage
import Foundation
import AlbaCore

struct RenderResult {
    var display: CGImage
    var clean: CGImage
    var histogram: Histogram
}

final class RenderPipeline {
    let renderer = Renderer()
    private let queue = DispatchQueue(label: "render", qos: .userInteractive)
    private let work = OperationQueue()
    private let lock = NSLock()
    private var tokens: [String: Int] = [:]
    private var bases: [(key: String, image: CIImage)] = []
    private var smalls: [String: CIImage] = [:]
    private var smallOrder: [String] = []

    init() {
        work.maxConcurrentOperationCount = 3
        work.qualityOfService = .userInitiated
    }

    private func base(_ url: URL, _ size: CGFloat) throws -> CIImage {
        let key = "\(url.path)|\(size)"
        lock.lock()
        if let i = bases.firstIndex(where: { $0.key == key }) {
            let hit = bases.remove(at: i)
            bases.append(hit)
            lock.unlock()
            return hit.image
        }
        lock.unlock()
        let image = renderer.materialize(try ImageLoader.load(url, maxPixel: size))
        lock.lock()
        bases.append((key, image))
        if bases.count > 8 { bases.removeFirst() }
        lock.unlock()
        return image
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

    func preview(_ channel: String, _ url: URL, _ request: RenderRequest, size: CGFloat, original: Bool, clipping: Bool,
                 done: @escaping (Result<RenderResult, Error>) -> Void) {
        lock.lock()
        let token = tokens[channel, default: 0] + 1
        tokens[channel] = token
        lock.unlock()
        queue.async { [self] in
            lock.lock()
            let live = tokens[channel] == token
            lock.unlock()
            guard live else { return }
            let result = Result<RenderResult, Error> {
                let b = try base(url, size)
                let developed = renderer.materialize(renderer.develop(b, request))
                guard let clean = renderer.cgImage(renderer.framed(developed, request)) else { throw Exporter.ExportError.render }
                var display = clean
                if original, let o = renderer.cgImage(b) { display = o }
                else if clipping, let c = renderer.cgImage(renderer.framed(renderer.clipping(developed), request)) { display = c }
                return RenderResult(display: display, clean: clean, histogram: renderer.histogram(original ? b : developed))
            }
            DispatchQueue.main.async { done(result) }
        }
    }

    func full(_ url: URL, _ request: RenderRequest, done: @escaping (CGImage?) -> Void) {
        lock.lock()
        let token = tokens["full", default: 0] + 1
        tokens["full"] = token
        lock.unlock()
        work.addOperation { [self] in
            lock.lock()
            let live = tokens["full"] == token
            lock.unlock()
            guard live else { return }
            let image = autoreleasepool { (try? ImageLoader.load(url)).flatMap { renderer.cgImage(renderer.render($0, request)) } }
            lock.lock()
            let current = tokens["full"] == token
            lock.unlock()
            if current { DispatchQueue.main.async { done(image) } }
        }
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
