import SwiftUI
import AVFoundation
import WebRTC

enum CallMode {
    case voice, video

    init(offer: String) {
        let lines = offer.split(whereSeparator: \.isNewline)
        let hasVideo = lines.indices.contains { index in
            let fields = lines[index].split(separator: " ")
            guard fields.first == "m=video", fields.count >= 4, let port = UInt16(fields[1]) else { return false }
            let attributes = lines.dropFirst(index + 1).prefix { !$0.hasPrefix("m=") }
            return (port > 0 || attributes.contains("a=bundle-only")) && !attributes.contains("a=inactive")
        }
        self = hasVideo ? .video : .voice
    }
}

private struct CallInvitation: Identifiable {
    let id: UUID
    let owner: UUID
    let peer: UUID
    let mode: CallMode
    let incoming: CallRecord?
}

@MainActor
final class CallRouter: ObservableObject {
    static let shared = CallRouter()
    @Published fileprivate var invitation: CallInvitation?
    private var ignored: [UUID: Date] = [:]

    func start(peer: UUID, mode: CallMode, model: KiliModel) {
        guard let me = model.userID, model.friends.contains(where: { $0.id == peer }) else {
            model.alert("Follow each other to start a call.")
            return
        }
        guard invitation == nil else { return }
        invitation = CallInvitation(id: UUID(), owner: me, peer: peer, mode: mode, incoming: nil)
    }

    fileprivate func offerIncoming(_ calls: [CallRecord], model: KiliModel) {
        let now = Date()
        ignored = ignored.filter { $0.value > now }
        guard invitation == nil, let me = model.userID,
              let call = calls.filter({ $0.person == me && !$0.ended && $0.answer == nil && now.timeIntervalSince($0.created_at) < 55 && ignored[$0.id] == nil })
                .sorted(by: { $0.created_at < $1.created_at }).first,
              model.friends.contains(where: { $0.id == call.actor }) else { return }
        invitation = CallInvitation(id: call.id, owner: me, peer: call.actor, mode: CallMode(offer: call.offer), incoming: call)
    }

    fileprivate func close(_ id: UUID) {
        ignored[id] = Date().addingTimeInterval(70)
        if invitation?.id == id { invitation = nil }
    }
}

struct IncomingCallHost: View {
    @EnvironmentObject private var model: KiliModel
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var router = CallRouter.shared
    @State private var pollError: String?
    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .fullScreenCover(item: $router.invitation) { invitation in
                CallScreen(invitation: invitation).environmentObject(model).interactiveDismissDisabled()
            }
            .task(id: "\(model.userID?.uuidString ?? "")-\(phase == .active)") {
                guard phase == .active, let owner = model.userID else { return }
                while !Task.isCancelled && model.userID == owner {
                    do {
                        try await model.refreshCalls()
                        try Task.checkCancellation()
                        guard model.userID == owner else { return }
                        pollError = nil
                        router.offerIncoming(model.calls, model: model)
                    } catch {
                        guard !Task.isCancelled, model.userID == owner else { return }
                        if pollError != error.localizedDescription {
                            pollError = error.localizedDescription
                            model.alert("Calls could not refresh. " + error.localizedDescription)
                        }
                    }
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                }
            }
    }
}

private enum CallPhase: String {
    case incoming
    case preparing = "Starting call…"
    case ringing = "Calling…"
    case connecting = "Connecting…"
    case connected = "Connected"
    case reconnecting = "Reconnecting…"
    case finished = "Call ended"
}

private struct CallScreen: View {
    let invitation: CallInvitation
    @EnvironmentObject private var model: KiliModel
    @Environment(\.scenePhase) private var scene
    @StateObject private var media = CallMedia()
    @State private var phase: CallPhase
    @State private var incomingAccepted = false
    @State private var finishing = false
    @State private var outgoingSubmission: Task<Void, Error>?
    @State private var sawSignal = false
    @State private var answerApplied = false
    @State private var ringingDeadline: Date?
    @State private var connectionDeadline: Date?
    @State private var renderedRemote: ObjectIdentifier?
    @State private var hadLiveMedia = false
    @State private var controlsBusy = false
    @State private var permission: CallPermission?

    init(invitation: CallInvitation) {
        self.invitation = invitation
        _phase = State(initialValue: invitation.incoming == nil ? .preparing : .incoming)
        _ringingDeadline = State(initialValue: invitation.incoming?.created_at.addingTimeInterval(55))
    }

    private var status: String {
        switch phase {
        case .incoming: return invitation.mode == .video ? "Incoming video call" : "Incoming voice call"
        default: return phase.rawValue
        }
    }

    private var remoteVisible: Bool {
        guard phase == .connected, let remote = media.remote else { return false }
        return renderedRemote == ObjectIdentifier(remote)
    }

    var body: some View {
        let person = model.person(invitation.peer)
        ZStack {
            LinearGradient(colors: [Color(red: 0.24, green: 0.19, blue: 0.36), .black],
                           startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
            if let local = media.local, media.cameraEnabled, !remoteVisible {
                CallVideoSurface(track: local, mirrored: media.front)
                    .ignoresSafeArea().accessibilityLabel("Your camera")
            } else if !remoteVisible {
                PersonAvatar(person: person, size: 112)
            }
            if let remote = media.remote, phase == .connected {
                CallVideoSurface(track: remote, mirrored: false) {
                    renderedRemote = ObjectIdentifier(remote)
                }.id(ObjectIdentifier(remote)).ignoresSafeArea()
                    .opacity(remoteVisible ? 1 : 0).accessibilityHidden(true)
            }
            VStack(spacing: 12) {
                VStack(spacing: 4) {
                    Text(person?.name ?? "Member").font(.title2.bold())
                    Text(status).font(.subheadline)
                }
                .foregroundStyle(.white).multilineTextAlignment(.center)
                .padding(.horizontal, 18).padding(.vertical, 9)
                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 16))
                if remoteVisible, let local = media.local, media.cameraEnabled {
                    CallVideoSurface(track: local, mirrored: media.front)
                        .frame(width: 97, height: 147).clipShape(RoundedRectangle(cornerRadius: 13))
                        .frame(maxWidth: .infinity, alignment: .trailing).accessibilityLabel("Your camera")
                }
                Spacer()
                if media.cameraEnabled && !remoteVisible {
                    Text("You").font(.caption.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 4).background(.black.opacity(0.55), in: Capsule())
                }
                if phase == .incoming {
                    HStack(spacing: 40) {
                        Button("Decline", role: .destructive) { finish(nil) }
                            .buttonStyle(.borderedProminent).tint(.red)
                        Button("Answer") {
                            phase = .preparing
                            incomingAccepted = true
                        }
                            .buttonStyle(.borderedProminent).tint(.green)
                    }.font(.headline)
                } else {
                    HStack {
                        if invitation.mode == .video {
                            control("Switch camera", media.cameraEnabled ? "Flip" : "FlipOff") {
                                changeCamera { try await media.flip() }
                            }.disabled(!media.canFlip || controlsBusy)
                            Spacer()
                            control(media.cameraEnabled ? "Turn camera off" : "Turn camera on", media.cameraEnabled ? "Camera" : "CameraOff") {
                                changeCamera { try await media.toggleCamera() }
                            }.disabled(!media.hasCamera || controlsBusy || phase == .preparing)
                            Spacer()
                        }
                        if invitation.mode == .voice {
                            speakerControl
                            Spacer()
                        }
                        control("End call", "Phone", prominent: true) { finish(nil) }
                        Spacer()
                        if invitation.mode == .video {
                            speakerControl
                            Spacer()
                        }
                        control(media.microphoneEnabled ? "Mute microphone" : "Unmute microphone", media.microphoneEnabled ? "Mic" : "MicOff") {
                            media.toggleMicrophone()
                        }
                    }.frame(maxWidth: invitation.mode == .voice ? 235 : .infinity)
                }
            }.padding(.horizontal, 17).padding(.vertical, 18)
        }
        .preferredColorScheme(.dark)
        .task(id: incomingAccepted) {
            guard invitation.incoming == nil || incomingAccepted else { return }
            await prepare()
        }
        .task {
            while !Task.isCancelled && !finishing {
                if model.userID != invitation.owner || !model.friends.contains(where: { $0.id == invitation.peer }) {
                    finish("This call is no longer available.")
                    return
                }
                if [.ringing, .incoming].contains(phase), let ringingDeadline, Date() >= ringingDeadline {
                    finish("The call was not answered.")
                    return
                }
                if let deadline = connectionDeadline, Date() > deadline, phase != .connected {
                    finish("The call connection timed out.")
                    return
                }
                if let row = model.calls.first(where: { $0.id == invitation.id }) {
                    sawSignal = true
                    if row.ended { finish(hadLiveMedia ? nil : "The call has ended.", notifyPeer: false); return }
                    if invitation.incoming == nil, !answerApplied, let answer = row.answer {
                        answerApplied = true
                        phase = .connecting
                        connectionDeadline = Date().addingTimeInterval(30)
                        do { try await media.receive(answer: answer) }
                        catch { if !finishing { finish("The call could not connect.") }; return }
                    }
                } else if sawSignal || invitation.incoming != nil {
                    // Once a visible call disappears, its participants no longer have access.
                    finish(nil, notifyPeer: false)
                    return
                }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
        .onChange(of: media.ice) { _, state in
            guard !finishing else { return }
            switch state {
            case .connected, .completed:
                phase = .connected
                hadLiveMedia = true
                connectionDeadline = nil
            case .disconnected:
                phase = .reconnecting
                connectionDeadline = Date().addingTimeInterval(15)
            case .failed, .closed: finish("The call connection was interrupted.")
            default: break
            }
        }
        .onChange(of: scene) { _, next in if next == .background { finish(nil) } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
            if media.isReady { media.updateAudioRoute() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if media.isReady, let value = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
               AVAudioSession.InterruptionType(rawValue: value) == .began { finish("The call was interrupted.") }
        }
        .onDisappear { media.stop() }
        .alert(item: $permission) { device in
            Alert(title: Text("Access needed"), message: Text("Allow \(device.rawValue) access in Settings."),
                  primaryButton: .default(Text("Open Settings")) {
                      if device == .microphone { finish(nil) }
                      if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                  }, secondaryButton: .cancel {
                      if device == .microphone && invitation.incoming == nil { finish(nil) }
                  })
        }
    }

    private func control(_ label: String, _ asset: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            AssetIcon(asset, size: prominent ? 61 : 46).frame(minWidth: 44, minHeight: 48)
        }.buttonStyle(.plain).accessibilityLabel(label)
    }

    private var speakerControl: some View {
        control(media.speaker ? "Use receiver or headphones" : "Use speaker", media.speaker ? "Speaker" : "SpeakerOff") {
            do { try media.toggleSpeaker() } catch { model.alert("The audio output could not change.") }
        }
    }

    private func changeCamera(_ action: @escaping @MainActor () async throws -> Void) {
        guard !controlsBusy else { return }
        controlsBusy = true
        Task { @MainActor in
            defer { controlsBusy = false }
            do { try await action() }
            catch CallPermission.camera { if !finishing { permission = .camera } }
            catch { if !finishing { model.alert(error.localizedDescription) } }
        }
    }

    @MainActor private func prepare() async {
        do {
            guard model.userID == invitation.owner, model.friends.contains(where: { $0.id == invitation.peer }) else {
                throw KiliFailure("Follow each other to start a call.")
            }
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                guard !finishing, !Task.isCancelled else { return }
                if invitation.incoming != nil {
                    phase = .incoming
                    incomingAccepted = false
                }
                permission = .microphone
                return
            }
            try Task.checkCancellation()
            guard !finishing else { return }
            if invitation.mode == .video { await media.prepareCamera() }
            try Task.checkCancellation()
            guard !finishing else { return }
            try media.start(mode: invitation.mode, isCaller: invitation.incoming == nil)
            try Task.checkCancellation()
            guard !finishing else { media.stop(); return }
            if let incoming = invitation.incoming {
                let sdp = try await media.answer(offer: incoming.offer)
                try Task.checkCancellation()
                guard !finishing else { return }
                try await model.answerCall(invitation.id, sdp: sdp)
                if !finishing && phase != .connected {
                    phase = .connecting
                    connectionDeadline = Date().addingTimeInterval(30)
                }
            } else {
                let sdp = try await media.offer()
                try Task.checkCancellation()
                guard !finishing else { return }
                let submission = Task { @MainActor in
                    guard model.userID == invitation.owner else { throw CancellationError() }
                    try await model.startCall(id: invitation.id, to: invitation.peer, offer: sdp)
                }
                outgoingSubmission = submission
                try await submission.value
                if !finishing && !answerApplied && !hadLiveMedia {
                    ringingDeadline = Date().addingTimeInterval(55)
                    phase = .ringing
                }
            }
        } catch is CancellationError { media.stop() }
        catch { if !finishing { finish(error.localizedDescription) } }
    }

    private func finish(_ reason: String?, notifyPeer: Bool = true) {
        guard !finishing else { return }
        finishing = true
        phase = .finished
        media.stop()
        let submission = outgoingSubmission
        CallRouter.shared.close(invitation.id)
        Task { @MainActor in
            if notifyPeer && (submission != nil || invitation.incoming != nil) {
                // An immediate hang-up can arrive while the invitation is still being written.
                if let submission { _ = await submission.result }
                guard model.userID == invitation.owner else { return }
                do { try await model.endCall(invitation.id) }
                catch { model.alert(error.localizedDescription); return }
            }
            if let reason, model.userID == invitation.owner { model.alert(reason) }
        }
    }
}

private struct CallVideoSurface: UIViewRepresentable {
    let track: RTCVideoTrack
    let mirrored: Bool
    var onFirstFrame: (() -> Void)? = nil

    final class Coordinator: NSObject, RTCVideoViewDelegate {
        weak var attached: RTCVideoTrack?
        var onFirstFrame: (() -> Void)?
        func videoView(_ videoView: RTCVideoRenderer, didChangeVideoSize size: CGSize) {
            guard size.width > 0, size.height > 0 else { return }
            DispatchQueue.main.async { [weak self] in self?.onFirstFrame?() }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView(frame: .zero)
        view.delegate = context.coordinator
        view.videoContentMode = .scaleAspectFill
        return view
    }
    func updateUIView(_ view: RTCMTLVideoView, context: Context) {
        context.coordinator.onFirstFrame = onFirstFrame
        if context.coordinator.attached !== track {
            context.coordinator.attached?.remove(view)
            track.add(view)
            context.coordinator.attached = track
        }
        view.transform = CGAffineTransform(scaleX: mirrored ? -1 : 1, y: 1)
    }
    static func dismantleUIView(_ view: RTCMTLVideoView, coordinator: Coordinator) {
        view.delegate = nil
        coordinator.onFirstFrame = nil
        coordinator.attached?.remove(view)
    }
}

private enum CallPermission: String, Error, Identifiable {
    case camera, microphone
    var id: Self { self }
}

@MainActor
private final class CallMedia: ObservableObject {
    @Published var local: RTCVideoTrack?
    @Published var remote: RTCVideoTrack?
    @Published var ice = RTCIceConnectionState.new
    @Published var microphoneEnabled = true
    @Published var cameraEnabled = false
    @Published var front = true
    @Published var speaker = true
    @Published var isReady = false
    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory())
    }()
    private let observer = PeerObserver()
    private let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
    private var connection: RTCPeerConnection?
    private var capturer: RTCCameraVideoCapturer?
    private var audio: RTCAudioTrack?
    private var ownsAudioSession = false
    private var stopped = false

    private var devices: [AVCaptureDevice] { RTCCameraVideoCapturer.captureDevices() }
    var hasCamera: Bool { !devices.isEmpty }
    var canFlip: Bool {
        cameraEnabled && devices.contains { $0.position == (front ? .back : .front) }
    }

    func prepareCamera() async {
        guard let device = devices.first(where: { $0.position == .front }) ?? devices.first else { return }
        front = device.position != .back
        let source = Self.factory.videoSource()
        let track = Self.factory.videoTrack(with: source, trackId: "camera")
        track.isEnabled = false
        local = track
        capturer = RTCCameraVideoCapturer(delegate: source)
        // Camera access is optional. The call can still receive video and carry audio.
        try? await toggleCamera()
    }

    func start(mode: CallMode, isCaller: Bool) throws {
        guard !stopped else { throw CancellationError() }
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.iceServers = [RTCIceServer(urlStrings: ["stun:stun.l.google.com:19302"])]
        config.continualGatheringPolicy = .gatherOnce
        guard let peer = Self.factory.peerConnection(with: config, constraints: constraints, delegate: observer) else {
            throw KiliFailure("The call could not start.")
        }
        connection = peer
        observer.owner = self
        let rtcAudio = RTCAudioSession.sharedInstance()
        try configureAudio(rtcAudio)
        let microphone = Self.factory.audioTrack(withTrackId: "microphone")
        microphone.isEnabled = microphoneEnabled
        guard peer.add(microphone, streamIds: ["kili-media"]) != nil else {
            throw KiliFailure("The microphone could not join this call.")
        }
        audio = microphone
        if mode == .video {
            if let local {
                guard peer.add(local, streamIds: ["kili-media"]) != nil else {
                    throw KiliFailure("The camera could not join this call.")
                }
            } else if isCaller {
                let video = RTCRtpTransceiverInit()
                video.direction = .recvOnly
                peer.addTransceiver(of: .video, init: video)
            }
        }
        isReady = true
    }

    private func configureAudio(_ session: RTCAudioSession) throws {
        session.lockForConfiguration()
        defer { session.unlockForConfiguration() }
        try session.setCategory(.playAndRecord,
                                mode: .voiceChat,
                                options: [.allowBluetooth])
        try session.setActive(true)
        ownsAudioSession = true
        try session.overrideOutputAudioPort(speaker ? .speaker : .none)
        updateAudioRoute()
    }

    private func capture(front: Bool) async throws {
        guard !stopped, let capturer,
              let device = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position == (front ? .front : .back) })
        else { throw KiliFailure("This camera is unavailable.") }
        let formats = RTCCameraVideoCapturer.supportedFormats(for: device)
        let eligible = formats.filter { !$0.videoSupportedFrameRateRanges.isEmpty }
        guard let format = eligible.min(by: {
            abs(Int(CMVideoFormatDescriptionGetDimensions($0.formatDescription).width) - 640)
            < abs(Int(CMVideoFormatDescriptionGetDimensions($1.formatDescription).width) - 640)
        }), let range = format.videoSupportedFrameRateRanges.first else { throw KiliFailure("This camera could not start.") }
        let frameRate = max(Int(ceil(range.minFrameRate)), min(30, Int(range.maxFrameRate)))
        try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, Error>) in
            capturer.startCapture(with: device, format: format, fps: frameRate) { error in
                if let error { result.resume(throwing: error) } else { result.resume() }
            }
        }
        if stopped { await capturer.stopCapture(); throw CancellationError() }
        guard capturer.captureSession.isRunning,
              capturer.captureSession.inputs.compactMap({ ($0 as? AVCaptureDeviceInput)?.device.uniqueID }).contains(device.uniqueID)
        else { throw KiliFailure("This camera could not start.") }
    }

    func flip() async throws {
        guard cameraEnabled else { return }
        let original = front
        do {
            try await capture(front: !original)
            front = !original
        } catch {
            if !stopped {
                do { try await capture(front: original) }
                catch { cameraEnabled = false; local?.isEnabled = false; await capturer?.stopCapture() }
            }
            throw error
        }
    }

    func toggleCamera() async throws {
        if cameraEnabled {
            local?.isEnabled = false
            await capturer?.stopCapture()
            cameraEnabled = false
        } else {
            guard await AVCaptureDevice.requestAccess(for: .video) else { throw CallPermission.camera }
            try Task.checkCancellation()
            guard !stopped else { throw CancellationError() }
            try await capture(front: front)
            local?.isEnabled = true
            cameraEnabled = true
        }
    }

    func toggleMicrophone() {
        microphoneEnabled.toggle()
        audio?.isEnabled = microphoneEnabled
    }

    func toggleSpeaker() throws {
        if !isReady {
            speaker.toggle()
            return
        }
        let session = RTCAudioSession.sharedInstance()
        session.lockForConfiguration()
        defer { session.unlockForConfiguration() }
        try session.overrideOutputAudioPort(speaker ? .none : .speaker)
        updateAudioRoute()
    }

    func updateAudioRoute() {
        speaker = AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .builtInSpeaker }
    }

    func offer() async throws -> String { try await makeDescription(answering: nil) }
    func answer(offer: String) async throws -> String { try await makeDescription(answering: offer) }
    func receive(answer: String) async throws {
        guard let connection else { throw CancellationError() }
        try await setRemote(RTCSessionDescription(type: .answer, sdp: answer), connection)
    }

    private func makeDescription(answering offer: String?) async throws -> String {
        guard let connection else { throw CancellationError() }
        if let offer { try await setRemote(RTCSessionDescription(type: .offer, sdp: offer), connection) }
        let description: RTCSessionDescription = try await withCheckedThrowingContinuation { result in
            let completion: (RTCSessionDescription?, Error?) -> Void = { description, error in
                if let description { result.resume(returning: description) }
                else { result.resume(throwing: error ?? KiliFailure("The call connection could not be prepared.")) }
            }
            if offer == nil { connection.offer(for: constraints, completionHandler: completion) }
            else { connection.answer(for: constraints, completionHandler: completion) }
        }
        try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, Error>) in
            connection.setLocalDescription(description) { error in
                if let error { result.resume(throwing: error) } else { result.resume() }
            }
        }
        // Publish one complete SDP. The receiver can establish ICE without a second candidate channel.
        let deadline = Date().addingTimeInterval(15)
        while connection.iceGatheringState != .complete && Date() < deadline {
            guard !stopped else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(125))
        }
        guard let sdp = connection.localDescription?.sdp, sdp.contains("a=candidate:") else {
            throw KiliFailure("No network path was found for this call.")
        }
        return sdp
    }

    private func setRemote(_ remote: RTCSessionDescription, _ peer: RTCPeerConnection) async throws {
        try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, Error>) in
            peer.setRemoteDescription(remote) { error in
                if let error { result.resume(throwing: error) } else { result.resume() }
            }
        }
        self.remote = peer.receivers.compactMap { $0.track as? RTCVideoTrack }.first
    }

    fileprivate func changed(_ peer: RTCPeerConnection, state: RTCIceConnectionState) {
        guard connection === peer else { return }
        ice = state
        if state == .connected || state == .completed {
            remote = peer.receivers.compactMap { $0.track as? RTCVideoTrack }.first
        }
    }
    fileprivate func received(_ peer: RTCPeerConnection, track: RTCVideoTrack) {
        if connection === peer { remote = track }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        isReady = false
        observer.owner = nil
        local?.isEnabled = false
        audio?.isEnabled = false
        capturer?.stopCapture()
        capturer = nil
        connection?.close()
        connection = nil
        remote = nil
        local = nil
        audio = nil
        if ownsAudioSession {
            let session = RTCAudioSession.sharedInstance()
            session.lockForConfiguration()
            do { try session.overrideOutputAudioPort(.none); try session.setActive(false) }
            catch { /* AVAudioSession may already have released the route during interruption. */ }
            session.unlockForConfiguration()
            ownsAudioSession = false
        }
    }
}

private final class PeerObserver: NSObject, RTCPeerConnectionDelegate {
    weak var owner: CallMedia?
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        Task { @MainActor [weak self] in self?.owner?.changed(peerConnection, state: newState) }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams: [RTCMediaStream]) {
        guard let track = rtpReceiver.track as? RTCVideoTrack else { return }
        Task { @MainActor [weak self] in self?.owner?.received(peerConnection, track: track) }
    }
}

