import AlbaCore
import CoreImage
import SwiftUI

@MainActor @Observable
final class PresetPreviews {
    private(set) var images: [String: CGImage] = [:]
    /// Presets that suit the current photo, best first.
    private(set) var suggestions: [PresetAdvisor.Suggestion] = []
    @ObservationIgnored private var asked: Question?
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var key: Key?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let worker = PreviewWorker()
    nonisolated static let none = "none"
    nonisolated static let shape = CGSize(width: 72, height: 54)

    struct Key: Equatable {
        var photo: UUID
        var settings: EditSettings
        var analysis: PhotoAnalysis?
        var presets: [Preset]
    }

    /// Only what changes the answer, so the list stays still while other settings move.
    struct Question: Equatable {
        var photo: UUID
        var automatic: Bool
        var manual: Adjustments
        var analysis: PhotoAnalysis
        var presets: [Preset]
    }

    private func suggest(_ model: AppModel, _ p: Photo) {
        guard let analysis = p.analysis else {
            if asked?.photo != p.id { (asked, suggestions) = (nil, []) }
            return
        }
        let s = model.settings
        let new = Question(photo: p.id, automatic: s.autoEnabled, manual: s.manual, analysis: analysis, presets: model.presets)
        if new == asked { return }
        if new.photo != asked?.photo { suggestions = [] }
        asked = new
        asking?.cancel()
        let luts = Dictionary(model.presets.compactMap { q in model.presetStore.lut(for: q).map { (q.id, $0) } }) { a, _ in a }
        let url = p.url, worker = worker, pipeline = model.pipeline
        asking = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 40_000_000)
            if Task.isCancelled { return }
            let found = await worker.suggest(url, new.presets, s, analysis, luts, pipeline)
            if !Task.isCancelled { self?.suggestions = found }
        }
    }

    /// Forgets what was drawn, so the next update draws all of it again.
    func restart() { (key, images) = (nil, [:]) }

    func update(_ model: AppModel) {
        guard model.tool == .preset, let p = model.photo else { return }
        suggest(model, p)
        var s = model.settings
        s.presetID = nil
        s.presetAmount = 1
        s.frame = FrameSettings()
        s.skin = 0
        s.eyes = 0
        s.teeth = 0
        s.spots = []
        s.areas = []
        s.noise = 0
        let new = Key(photo: p.id, settings: s, analysis: p.analysis, presets: model.presets)
        if new == key { return }
        if new.photo != key?.photo { images = [:] }
        key = new
        task?.cancel()
        let jobs: [(String, RenderRequest)] = ([nil] + model.presetGroups.flatMap(\.1).map(Optional.some)).map { preset in
            var one = s
            one.presetID = preset?.id
            return (preset?.id ?? Self.none, model.request(one, p.analysis, p.info))
        }
        let url = p.url, worker = worker, pipeline = model.pipeline
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000)
            for start in stride(from: 0, to: jobs.count, by: 6) {
                if Task.isCancelled { return }
                let part = Array(jobs[start..<min(start + 6, jobs.count)])
                let done = await worker.draw(url, part, pipeline)
                if Task.isCancelled { return }
                self?.images.merge(done) { $1 }
            }
        }
    }
}

final class PreviewWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "preset.previews", qos: .utility)
    private let renderer = Renderer()

    func draw(_ url: URL, _ jobs: [(String, RenderRequest)], _ pipeline: RenderPipeline) async -> [String: CGImage] {
        await withCheckedContinuation { next in
            queue.async { [self] in
                var out: [String: CGImage] = [:]
                autoreleasepool {
                    if let base = try? pipeline.small(url) {
                        for (id, r) in jobs { out[id] = renderer.cgImage(crop(renderer.develop(base, r, fast: true), base.extent.size, r)) }
                    }
                }
                next.resume(returning: out)
            }
        }
    }

    func suggest(_ url: URL, _ presets: [Preset], _ settings: EditSettings, _ analysis: PhotoAnalysis, _ luts: [String: CubeLUT], _ pipeline: RenderPipeline) async -> [PresetAdvisor.Suggestion] {
        await withCheckedContinuation { next in
            queue.async { [self] in
                let pixels = autoreleasepool { (try? pipeline.small(url)).map { PresetAdvisor.pixels($0, context: renderer.context) } ?? [] }
                next.resume(returning: PresetAdvisor.suggest(presets, pixels: pixels, settings: settings, analysis: analysis) { luts[$0.id] })
            }
        }
    }

    private func crop(_ image: CIImage, _ size: CGSize, _ r: RenderRequest) -> CIImage {
        let e = image.extent, ratio = PresetPreviews.shape.width / PresetPreviews.shape.height
        var w = min(e.width, e.height * ratio), center = CGPoint(x: e.midX, y: e.midY)
        if let f = r.analysis.faces?.first {
            center = CGPoint(x: f.center.x * size.width, y: f.center.y * size.height).applying(r.geometry(for: size).transform)
            w = min(w, max(f.height * max(size.width, size.height) * 2.4 * ratio, 90))
        }
        let h = w / ratio
        let box = CGRect(x: min(max(center.x - w / 2, e.minX), e.maxX - w), y: min(max(center.y - h / 2, e.minY), e.maxY - h), width: w, height: h).integral.intersection(e)
        return image.cropped(to: box)
    }
}

struct PresetPicture: View {
    @Environment(AppModel.self) private var model
    let id: String
    let icon: String
    var body: some View {
        ZStack {
            Color.primary.opacity(0.06)
            if let image = model.photo == nil ? nil : model.previews.images[id] {
                Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill()
            } else { Image(systemName: icon).foregroundStyle(.secondary) }
        }
        .frame(width: PresetPreviews.shape.width, height: PresetPreviews.shape.height)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .accessibilityHidden(true)
    }
}
