import AVFoundation
import AudioToolbox
import FluidAudio
import SwiftUI

struct Caption: Codable, Identifiable {
    var id: Int { index }
    let index: Int
    let start: Double
    let end: Double
    let text: String
    var words: [WordTiming]? = nil
}

struct Recording: Codable, Identifiable {
    let id: UUID
    var title: String
    let createdAt: Date
    let audioName: String
    let subtitleName: String
    var captions: [Caption]
    var folder: URL { LibraryStore.root.appendingPathComponent(id.uuidString, isDirectory: true) }
    var audioURL: URL { folder.appendingPathComponent(audioName) }
    var subtitleURL: URL { folder.appendingPathComponent(subtitleName) }
}

struct InputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let name: String
    let sampleRate: Double
    let channels: UInt32
    // Prefer the highest capture rate, then a practical channel count as a tie breaker.
    var quality: Double { sampleRate * 100 + Double(min(channels, 2)) }
}

enum LibraryStore {
    static let root: URL = {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("ParakeetStudio", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func load() -> [Recording] {
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        return dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("session.json")),
                  let item = try? JSONDecoder.iso.decode(Recording.self, from: data) else { return nil }
            return item
        }.sorted { $0.createdAt > $1.createdAt }
    }

    static func save(_ recording: Recording) throws {
        try JSONEncoder.pretty.encode(recording).write(to: recording.folder.appendingPathComponent("session.json"), options: .atomic)
        try makeSRT(recording.captions).write(to: recording.subtitleURL, atomically: true, encoding: .utf8)
    }

    static func makeSRT(_ captions: [Caption]) -> String {
        captions.map { c in
            "\(c.index)\n\(stamp(c.start)) --> \(stamp(c.end))\n\(c.text)"
        }.joined(separator: "\n\n") + (captions.isEmpty ? "" : "\n")
    }

    private static func stamp(_ value: Double) -> String {
        let ms = max(0, Int(value * 1000)), h = ms / 3_600_000, m = (ms / 60_000) % 60, s = (ms / 1000) % 60
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, ms % 1000)
    }
}

private extension JSONEncoder {
    static var pretty: JSONEncoder { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601; return e }
}
private extension JSONDecoder {
    static var iso: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}

@MainActor
final class StudioModel: ObservableObject {
    @Published var recordings = LibraryStore.load()
    @Published var selectedRecording: Recording? = LibraryStore.load().first
    @Published var devices = DeviceCatalog.inputs()
    @Published var selectedDevice: AudioDeviceID? = nil
    @Published var isRecording = false
    @Published var isProcessing = false
    @Published var isModelReady = false
    @Published var status = "Preparing local Parakeet model…"
    @Published var liveText = ""
    @Published var playbackTime: Double = 0
    @Published var isPlaying = false
    @Published var latency = Latency()
    @Published var speed: Float = 1 {
        didSet { if isPlaying { player.rate = speed } }
    }
    private var resampleOffset = 0.0
    private var captureStart: Double?
    let player = AVPlayer()

    private var engine: AVAudioEngine?
    private var audioFile: AVAudioFile?
    private var asr: AsrManager?
    private var samples16k: [Float] = []
    private var captions: [Caption] = []
    private var transcribeTimer: Timer?
    private var lastSubmittedSample = 0
    private var transcriptionInFlight = false
    private var reuseContext = BatchWindowReuseContext()
    private var sessionFolder: URL?
    private var sessionID: UUID?
    private var startedAt = Date()
    private var playerObserver: Any?
    var deviceChoiceIsAutomatic = true

    init() {
        if let first = devices.first { selectedDevice = first.id }
        if let selectedRecording { select(selectedRecording) }
        playerObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.04, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, time.seconds.isFinite else { return }
                playbackTime = time.seconds
                if isPlaying && duration > 0 && playbackTime >= duration - 0.001 { isPlaying = false }
            }
        }
        Task { await prepareModel() }
    }

    func prepareModel() async {
        do {
            let models = try await AsrModels.downloadAndLoad(version: .v3)
            let manager = AsrManager()
            try await manager.loadModels(models)
            asr = manager
            isModelReady = true
            status = "Parakeet TDT ready · audio stays on this Mac"
        } catch { status = "Model setup failed: \(error.localizedDescription)" }
    }

    func refreshDevices() {
        devices = DeviceCatalog.inputs()
        if deviceChoiceIsAutomatic { selectedDevice = devices.first?.id }
    }

    func startRecording() {
        guard isModelReady, !isRecording, !isProcessing else { return }
        do {
            let id = UUID(), folder = LibraryStore.root.appendingPathComponent(id.uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            player.pause()
            isPlaying = false
            latency = Latency()
            captureStart = nil
            resampleOffset = 0
            sessionFolder = folder; sessionID = id; startedAt = Date(); samples16k = []; captions = []; liveText = ""; lastSubmittedSample = 0; reuseContext = BatchWindowReuseContext()
            let engine = AVAudioEngine(), input = engine.inputNode
            if let selectedDevice { DeviceCatalog.select(selectedDevice, on: input) }
            let format = input.outputFormat(forBus: 0)
            let fileURL = folder.appendingPathComponent("audio.caf")
            guard format.sampleRate > 0, format.channelCount > 0 else {
                status = "Select an available microphone."
                return
            }
            let file = try AVAudioFile(forWriting: fileURL, settings: format.settings)
            audioFile = file
            input.installTap(onBus: 0, bufferSize: 4096, format: format) { @Sendable [weak self] buffer, when in
                let start = when.isHostTimeValid ? AVAudioTime.seconds(forHostTime: when.hostTime)
                    : ProcessInfo.processInfo.systemUptime - Double(buffer.frameLength) / format.sampleRate
                try? file.write(from: buffer)
                guard let channel = buffer.floatChannelData?.pointee else { return }
                let ratio = format.sampleRate / 16_000
                var mono = [Float](repeating: 0, count: Int(buffer.frameLength))
                if format.channelCount == 1 { mono = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))) }
                else if let channels = buffer.floatChannelData {
                    for i in 0..<Int(buffer.frameLength) { mono[i] = (channels[0][i] + channels[1][i]) * 0.5 }
                }
                let frames = mono
                Task { @MainActor [weak self] in
                    guard let self, sessionID == id else { return }
                    if captureStart == nil { captureStart = start }
                    // Carry fractional frames across taps so timestamps stay aligned with the CAF.
                    var position = resampleOffset
                    while Int(position) < frames.count {
                        samples16k.append(frames[Int(position)])
                        position += ratio
                    }
                    resampleOffset = position - Double(frames.count)
                }
            }
            try engine.start(); self.engine = engine; isRecording = true; status = "Recording · live transcription updates as you speak"
            transcribeTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in await self?.transcribeAvailable(final: false) }
            }
        } catch { status = "Could not start recording: \(error.localizedDescription)" }
    }

    func transcribeFile(_ sourceURL: URL) {
        guard isModelReady, !isRecording, !isProcessing else { return }
        isProcessing = true
        status = "Opening audio file…"
        Task { @MainActor in
            defer { isProcessing = false }
            let hasAccess = sourceURL.startAccessingSecurityScopedResource()
            defer { if hasAccess { sourceURL.stopAccessingSecurityScopedResource() } }
            do {
                guard let asr else { throw NSError(domain: "ParakeetStudio", code: 1, userInfo: [NSLocalizedDescriptionKey: "The Parakeet model is not ready."]) }
                let id = UUID(), folder = LibraryStore.root.appendingPathComponent(id.uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let ext = sourceURL.pathExtension.isEmpty ? "audio" : sourceURL.pathExtension
                let audioName = "audio.\(ext)"
                let audioURL = folder.appendingPathComponent(audioName)
                try FileManager.default.copyItem(at: sourceURL, to: audioURL)

                status = "Preparing audio for local transcription…"
                var decoderState = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
                let result = try await asr.transcribe(audioURL, decoderState: &decoderState)
                let captions = Caption.segments(result, words: buildWordTimings(from: result.tokenTimings ?? []))
                let item = Recording(id: id, title: sourceURL.deletingPathExtension().lastPathComponent, createdAt: Date(), audioName: audioName, subtitleName: "subtitles.srt", captions: captions)
                try LibraryStore.save(item)
                recordings.insert(item, at: 0); select(item)
                status = "Saved source audio and SRT transcript in Documents/ParakeetStudio/\(id.uuidString)"
            } catch {
                status = "Could not transcribe audio: \(error.localizedDescription)"
            }
        }
    }

    func stopRecording() {
        guard isRecording else { return }
        isProcessing = true
        transcribeTimer?.invalidate(); transcribeTimer = nil
        engine?.inputNode.removeTap(onBus: 0); engine?.stop(); engine = nil; audioFile = nil; isRecording = false
        Task {
            while transcriptionInFlight { await Task.yield() }
            await transcribeAvailable(final: true)
            await finishSession()
            isProcessing = false
        }
    }

    private func transcribeAvailable(final: Bool) async {
        guard let asr, !transcriptionInFlight, final || isRecording else { return }
        let end = samples16k.count
        guard end > lastSubmittedSample, (final || end > lastSubmittedSample + 1600) else { return }
        let audio = Array(samples16k[..<end]); lastSubmittedSample = end
        transcriptionInFlight = true
        defer { transcriptionInFlight = false }
        do {
            var decoderState = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
            let began = ProcessInfo.processInfo.systemUptime
            let result = try await asr.transcribe(audio, decoderState: &decoderState, reuse: reuseContext)
            let completed = ProcessInfo.processInfo.systemUptime
            liveText = result.text
            let words = buildWordTimings(from: result.tokenTimings ?? [])
            if let captureStart {
                latency.update(words: words, elapsed: completed - captureStart, inference: completed - began)
            }
            captions = Caption.segments(result, words: words)
            status = final ? "Transcription complete" : "Transcribing locally · \(Int(Double(end) / 16_000)) sec captured"
        } catch { status = "Transcription error: \(error.localizedDescription)" }
    }

    private func finishSession() async {
        guard let id = sessionID, let folder = sessionFolder else { return }
        let item = Recording(id: id, title: "Recording \(DateFormatter.session.string(from: startedAt))", createdAt: startedAt, audioName: "audio.caf", subtitleName: "subtitles.srt", captions: captions)
        do {
            try LibraryStore.save(item); recordings.insert(item, at: 0); select(item)
            status = "Saved audio and subtitles in Documents/ParakeetStudio/\(id.uuidString)"
        } catch { status = "Could not save session: \(error.localizedDescription)" }
        _ = folder
    }

    func select(_ item: Recording) {
        selectedRecording = item
        player.pause(); player.replaceCurrentItem(with: AVPlayerItem(url: item.audioURL)); playbackTime = 0; isPlaying = false
    }
    func togglePlayback() {
        guard selectedRecording != nil else { return }
        if isPlaying { player.pause() } else {
            if duration > 0 && playbackTime >= duration - 0.001 { seek(to: 0) }
            player.playImmediately(atRate: speed)
        }
        isPlaying.toggle()
    }
    func seek(to seconds: Double) { player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
    var activeCaption: Caption? {
        guard let cues = selectedRecording?.captions else { return nil }
        var lower = 0, upper = cues.count
        while lower < upper {
            let mid = (lower + upper) / 2
            if cues[mid].start <= playbackTime { lower = mid + 1 } else { upper = mid }
        }
        guard lower > 0, playbackTime < cues[lower - 1].end else { return nil }
        return cues[lower - 1]
    }
    var duration: Double { player.currentItem?.duration.seconds.isFinite == true ? player.currentItem!.duration.seconds : 0 }

    func exportSubtitles(_ item: Recording) {
        let panel = NSSavePanel(); panel.nameFieldStringValue = item.subtitleName; panel.allowedContentTypes = [.plainText]
        if panel.runModal() == .OK, let url = panel.url { try? LibraryStore.makeSRT(item.captions).write(to: url, atomically: true, encoding: .utf8) }
    }
}

enum DeviceCatalog {
    static func inputs() -> [InputDevice] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0; guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var inputAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &inputAddress, 0, nil, &streamSize) == noErr, streamSize > 0 else { return nil }
            var nameAddress = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var name = "Audio input" as CFString; var nameSize = UInt32(MemoryLayout<CFString>.size)
            _ = withUnsafeMutablePointer(to: &name) { AudioObjectGetPropertyData(id, &nameAddress, 0, nil, &nameSize, $0) }
            var rateAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var rate = 0.0; var rateSize = UInt32(MemoryLayout<Double>.size)
            _ = AudioObjectGetPropertyData(id, &rateAddress, 0, nil, &rateSize, &rate)
            var channelAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
            var channelSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &channelAddress, 0, nil, &channelSize) == noErr,
                  Int(channelSize) >= MemoryLayout<AudioBufferList>.size else { return nil }
            // Core Audio returns a variable-length list, with one buffer per stream.
            let storage = UnsafeMutableRawPointer.allocate(
                byteCount: Int(channelSize), alignment: MemoryLayout<AudioBufferList>.alignment)
            defer { storage.deallocate() }
            guard AudioObjectGetPropertyData(id, &channelAddress, 0, nil, &channelSize, storage) == noErr else { return nil }
            let buffers = UnsafeMutableAudioBufferListPointer(storage.assumingMemoryBound(to: AudioBufferList.self))
            let channels = buffers.reduce(UInt32(0)) { $0 + $1.mNumberChannels }
            guard channels > 0 else { return nil }
            return InputDevice(id: id, name: name as String, sampleRate: rate, channels: channels)
        }.sorted { $0.quality > $1.quality }
    }

    static func select(_ id: AudioDeviceID, on node: AVAudioInputNode) {
        guard let unit = node.audioUnit else { return }
        var device = id
        AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, UInt32(MemoryLayout<AudioDeviceID>.size))
    }
}

private extension DateFormatter {
    static let session: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"; return f }()
}
