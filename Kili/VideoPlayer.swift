import AVFoundation
import CoreTransferable
import Photos
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ShortFilmPlayback: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var elapsed = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var ready = false
    @Published private(set) var playing = false
    @Published var muted = false { didSet { player.isMuted = muted } }
    private var timeObserver: Any?
    private var statusObserver: NSKeyValueObservation?
    private var transportObserver: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var failedObserver: NSObjectProtocol?
    private(set) var wantsPlayback = false
    private var visible = true

    func load(_ url: URL, autoplay: Bool, startingAt position: Double = 0, onError: @escaping (String) -> Void) {
        clear()
        wantsPlayback = autoplay
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        player.actionAtItemEnd = .none
        var reportedFailure = false
        let report: () -> Void = { [weak self, weak item] in
            guard let self, let item, self.player.currentItem === item, !reportedFailure else { return }
            reportedFailure = true
            self.ready = false
            self.wantsPlayback = false
            self.player.pause()
            onError("This video could not be played. Reopen it to try again.")
        }
        statusObserver = item.observe(\.status, options: [.initial, .new]) { [weak self] observed, _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === observed else { return }
                switch observed.status {
                case .readyToPlay:
                    self.ready = true
                    let seconds = observed.duration.seconds
                    self.duration = seconds.isFinite ? max(0, seconds) : 0
                    if position > 0, position < self.duration { self.seek(position) }
                    self.updateTransport()
                case .failed: report()
                default: break
                }
            }
        }
        transportObserver = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self else { return }
                self.playing = self.player.timeControlStatus == .playing
            }
        }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self, weak item] time in
            Task { @MainActor in
                guard let self, let item, self.player.currentItem === item, time.seconds.isFinite else { return }
                self.elapsed = max(0, time.seconds)
                if item.duration.seconds.isFinite { self.duration = max(0, item.duration.seconds) }
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                self.player.seek(to: .zero)
                self.updateTransport()
            }
        }
        failedObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { _ in
            Task { @MainActor in report() }
        }
    }

    func toggle() {
        wantsPlayback.toggle()
        updateTransport()
    }
    func setVisible(_ value: Bool) {
        visible = value
        updateTransport()
    }
    func seek(_ seconds: Double) {
        guard ready, seconds.isFinite else { return }
        player.seek(to: CMTime(seconds: min(max(0, seconds), duration), preferredTimescale: 600))
    }
    private func updateTransport() {
        if ready && wantsPlayback && visible { player.play() } else { player.pause() }
    }
    func clear() {
        player.pause()
        statusObserver?.invalidate()
        transportObserver?.invalidate()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let failedObserver { NotificationCenter.default.removeObserver(failedObserver) }
        timeObserver = nil
        endObserver = nil
        failedObserver = nil
        player.replaceCurrentItem(with: nil)
        ready = false
        playing = false
        duration = 0
        elapsed = 0
    }
}

struct ShortFilmSurface: UIViewRepresentable {
    let player: AVPlayer
    final class Canvas: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var videoLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        private var displayObserver: NSKeyValueObservation?

        func attach(_ player: AVPlayer?) {
            guard videoLayer.player !== player else { return }
            displayObserver?.invalidate()
            isOpaque = false
            backgroundColor = .clear
            layer.opacity = 0
            videoLayer.player = player
            guard player != nil else { return }
            displayObserver = videoLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in
                    guard let self else { return }
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    self.layer.opacity = self.videoLayer.isReadyForDisplay ? 1 : 0
                    CATransaction.commit()
                }
            }
        }
    }
    func makeUIView(context: Context) -> Canvas {
        let view = Canvas()
        view.videoLayer.videoGravity = .resizeAspectFill
        view.attach(player)
        return view
    }
    func updateUIView(_ view: Canvas, context: Context) { view.attach(player) }
    static func dismantleUIView(_ view: Canvas, coordinator: ()) { view.attach(nil) }
}

struct PickedShortFilm: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { file in
            let original = file.file
            let size = try original.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0 && size <= 100 * 1024 * 1024 else { throw KiliFailure("Choose a video under 100 MB.") }
            let ext = original.pathExtension.isEmpty ? "mov" : original.pathExtension.lowercased()
            guard ["mov", "mp4", "m4v"].contains(ext) else { throw KiliFailure("Choose an MP4 or QuickTime video.") }
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
            try FileManager.default.copyItem(at: original, to: copy)
            return PickedShortFilm(url: copy)
        }
    }
    func cover() async throws -> Data {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let duration = try await asset.load(.duration)
        let playable = try await asset.load(.isPlayable)
        guard playable, !tracks.isEmpty, duration.seconds.isFinite, duration.seconds > 0 else { throw KiliFailure("Choose a playable video.") }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 870, height: 1350)
        let result = try await generator.image(at: CMTime(seconds: min(0.2, duration.seconds / 2), preferredTimescale: 600))
        guard let data = UIImage(cgImage: result.image).jpegData(compressionQuality: 0.82) else { throw KiliFailure("A cover could not be created for this video.") }
        return data
    }
}

final class DraftFilmFiles: ObservableObject {
    private var copy: URL?

    func replace(with next: URL?) {
        if let copy, copy != next { try? FileManager.default.removeItem(at: copy) }
        copy = next
    }

    deinit {
        if let copy { try? FileManager.default.removeItem(at: copy) }
    }
}

func saveFilmToPhotos(from source: URL) async throws {
    let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
    guard status == .authorized || status == .limited else { throw KiliFailure("Allow Kili to add videos in Settings to save this video.") }
    var path = source
    var owned: URL?
    defer { if let owned { try? FileManager.default.removeItem(at: owned) } }
    if !source.isFileURL {
        let (download, response) = try await URLSession.shared.download(from: source)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw KiliFailure("This video is unavailable for download.") }
        let ext = source.pathExtension.lowercased() == "mov" ? "mov" : "mp4"
        path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        try FileManager.default.moveItem(at: download, to: path)
        owned = path
    }
    let fileURL = path
    try await PHPhotoLibrary.shared().performChanges {
        let creation = PHAssetCreationRequest.forAsset()
        creation.addResource(with: .video, fileURL: fileURL, options: nil)
    }
}

