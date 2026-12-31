import Foundation
import ImageCaptureCore
import AlbaCore

final class ICTransport: PTPTransport {
    private let device: ICCameraDevice
    private var transaction: UInt32 = 1
    private var waiting: [UInt32: CheckedContinuation<PTPResponse, Error>] = [:]
    private var closed = false

    init(device: ICCameraDevice) { self.device = device }

    func transact(_ operation: UInt16, _ parameters: [UInt32], out: Data?) async throws -> PTPResponse {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.main.async { [self] in
                guard !closed else { return continuation.resume(throwing: CameraError.disconnected) }
                transaction += 1
                let id = transaction
                waiting[id] = continuation
                device.requestSendPTPCommand(PTPWire.command(operation, id, parameters), outData: out) { first, second, error in
                    DispatchQueue.main.async {
                        guard let c = self.waiting.removeValue(forKey: id) else { return }
                        if let error { c.resume(throwing: error) }
                        else if let r = PTPWire.decode(first, second, operation: operation) { c.resume(returning: r) }
                        else { c.resume(throwing: PTPError.malformed) }
                    }
                }
            }
        }
    }

    func close() {
        closed = true
        let all = waiting.values
        waiting = [:]
        all.forEach { $0.resume(throwing: CameraError.disconnected) }
    }
}

enum CameraError: LocalizedError {
    case disconnected, notReady, cannotShoot
    var errorDescription: String? {
        switch self {
        case .disconnected: return tr("Máy ảnh đã ngắt kết nối", "The camera was disconnected")
        case .notReady: return tr("Máy ảnh chưa sẵn sàng", "The camera is not ready")
        case .cannotShoot: return tr("Máy này không cho chụp từ app, hãy bấm nút chụp trên máy ảnh", "This camera cannot be triggered from the app. Use its shutter button.")
        }
    }
}

enum CameraState: Equatable {
    case searching, connecting, ready, needsRemoteMode, notAllowed, failed(String)
}

@MainActor
@Observable
final class CameraService: NSObject {
    private(set) var state: CameraState = .searching
    private(set) var status = CameraStatus()
    private(set) var devices: [ICCameraDevice] = []
    private(set) var current: ICCameraDevice?
    private(set) var shooting = false

    @ObservationIgnored var onFile: ((String, Data) -> Void)?
    @ObservationIgnored var onDownloaded: ((String, URL) -> Void)?
    /// The make and model, told as soon as the cable is in and before the first shot.
    @ObservationIgnored var onFound: ((String, String) -> Void)?
    @ObservationIgnored var onError: ((String) -> Void)?

    @ObservationIgnored private let browser = ICDeviceBrowser()
    @ObservationIgnored private var remote: SonyRemote?
    @ObservationIgnored private var transport: ICTransport?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var catalogReady = false
    @ObservationIgnored private var seen: [String: Set<String>] = [:]
    @ObservationIgnored private var preferred: String?

    private static let sonyVendor = 0x054C
    private static let cameraVendors: Set<Int> = [0x054C, 0x04A9, 0x04B0, 0x04CB, 0x04DA, 0x07B4, 0x33A2, 0x1A98, 0x1003, 0x0A17, 0x25FB]

    func start() {
        browser.delegate = self
        #if os(macOS)
        browser.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue) ?? .camera
        browser.start()
        #else
        // The simulator has no cameras and lacks these calls.
        guard browser.responds(to: #selector(ICDeviceBrowser.requestContentsAuthorization(completion:))) else { return }
        // iPadOS asks once whether the app may read and control a connected camera.
        browser.requestContentsAuthorization { [browser] _ in
            browser.requestControlAuthorization { [browser] status in
                DispatchQueue.main.async {
                    browser.start()
                    MainActor.assumeIsolated { if status == .denied { self.state = .notAllowed } }
                }
            }
        }
        #endif
    }

    private func key(_ d: ICDevice) -> String {
        #if os(macOS)
        d.persistentIDString ?? d.serialNumberString ?? d.name ?? "camera"
        #else
        d.uuidString ?? d.name ?? "camera"
        #endif
    }
    private func fileKey(_ f: ICCameraFile) -> String { "\(f.name ?? "")|\(f.fileSize)" }

    func connect(_ device: ICCameraDevice) {
        if let c = current { drop(c) }
        current = device
        preferred = key(device)
        state = .connecting
        status = CameraStatus()
        status.model = device.name ?? tr("Máy ảnh", "Camera")
        catalogReady = false
        device.delegate = self
        device.requestOpenSession()
    }

    private func drop(_ device: ICCameraDevice) {
        pollTask?.cancel()
        pollTask = nil
        transport?.close()
        transport = nil
        remote = nil
        shooting = false
        if device.hasOpenSession { device.requestCloseSession() }
        current = nil
        state = .searching
    }

    func shoot() async {
        guard let device = current, state == .ready else { return report(CameraError.notReady) }
        guard !shooting else { return }
        shooting = true
        defer { shooting = false }
        do {
            if let remote { try await remote.shoot() }
            else {
                #if os(macOS)
                guard device.capabilities.contains(ICDeviceCapability.cameraDeviceCanTakePicture.rawValue) else { throw CameraError.cannotShoot }
                device.requestTakePicture()
                #else
                throw CameraError.cannotShoot
                #endif
            }
        } catch { report(error) }
    }

    private func report(_ error: Error) { onError?(error.localizedDescription) }

    private func opened(_ device: ICCameraDevice) async {
        let link = ICTransport(device: device)
        transport = link
        var info: PTPDeviceInfo?
        if let r = try? await link.transact(0x1001, [], out: nil), r.code == 0x2001 { info = PTPDeviceInfo(r.data) }
        guard current === device else { return }
        if let info {
            status.model = info.model
            status.maker = info.manufacturer
            status.serial = info.serial
            status.firmware = info.version
        }
        if device.batteryLevelAvailable { status.battery = Int(device.batteryLevel) }
        onFound?(Int(device.usbVendorID) == Self.sonyVendor ? "SONY" : status.maker, status.model)
        guard Int(device.usbVendorID) == Self.sonyVendor else {
            state = .ready
            return
        }
        guard let info, info.operations.contains(SonyRemote.connectOperation) else {
            state = .needsRemoteMode
            return
        }
        let sony = SonyRemote(transport: link, info: info)
        do {
            try await sony.connect()
            guard current === device else { return }
            remote = sony
            state = .ready
            pollTask = Task { [weak self] in await self?.pollLoop(sony) }
        } catch {
            guard current === device else { return }
            state = .failed(error.localizedDescription)
        }
    }

    private func pollLoop(_ sony: SonyRemote) async {
        var failures = 0
        while !Task.isCancelled {
            do {
                let files = try await sony.poll()
                failures = 0
                files.forEach { onFile?($0.name, $0.data) }
                let s = await sony.status
                if s != status { status = s }
            } catch {
                if Task.isCancelled { return }
                failures += 1
                if failures == 5 {
                    report(error)
                    state = .failed(tr("Mất liên lạc với máy ảnh. Đang thử lại…", "Lost contact with the camera. Retrying…"))
                }
            }
            if failures == 0, case .failed = state { state = .ready }
            try? await Task.sleep(nanoseconds: failures == 0 ? 400_000_000 : 1_500_000_000)
        }
    }

    private func download(_ files: [ICCameraFile]) {
        for f in files {
            let name = f.name ?? "anh.jpg"
            guard ImageLoader.isImage(URL(fileURLWithPath: name)) else { continue }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("alba-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            _ = f.requestDownload(options: [.downloadsDirectoryURL: folder, .overwrite: true]) { [weak self] saved, error in
                Task { @MainActor in
                    if let error { self?.report(error); return }
                    self?.onDownloaded?(name, folder.appendingPathComponent(saved ?? name))
                }
            }
        }
    }
}

extension CameraService: ICDeviceBrowserDelegate, ICCameraDeviceDelegate {
    nonisolated private func main(_ work: @escaping @MainActor () -> Void) { DispatchQueue.main.async { MainActor.assumeIsolated(work) } }

    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        guard let camera = device as? ICCameraDevice else { return }
        main { [self] in
            devices.append(camera)
            let known = Self.cameraVendors.contains(Int(camera.usbVendorID))
            if current == nil && (preferred.map { $0 == key(camera) } ?? known || known) { connect(camera) }
        }
    }

    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        main { [self] in
            devices.removeAll { $0 === device }
            if let c = current, c === device {
                drop(c)
                onError?(tr("Mất kết nối với máy ảnh. Cắm lại dây, app sẽ tự nối.", "Camera disconnected. Plug the cable back in and the app will reconnect."))
            }
        }
    }

    nonisolated func didRemove(_ device: ICDevice) {}

    nonisolated func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        main { [self] in
            guard let c = current, c === device else { return }
            if let error { state = .failed(error.localizedDescription) } else { Task { await opened(c) } }
        }
    }

    nonisolated func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {}

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        main { [self] in
            guard current === camera, catalogReady, remote == nil else { return }
            let id = key(camera)
            let fresh = items.compactMap { $0 as? ICCameraFile }.filter { !seen[id, default: []].contains(fileKey($0)) }
            fresh.forEach { seen[id, default: []].insert(fileKey($0)) }
            download(fresh)
        }
    }

    nonisolated func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        main { [self] in
            guard current === device else { return }
            let id = key(device)
            let files = (device.mediaFiles ?? []).compactMap { $0 as? ICCameraFile }
            if let before = seen[id], remote == nil { download(files.filter { !before.contains(fileKey($0)) }) }
            seen[id, default: []].formUnion(files.map { fileKey($0) })
            catalogReady = true
        }
    }

    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: Error?) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: Error?) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
    nonisolated func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
    nonisolated func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}
    nonisolated func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}
}
