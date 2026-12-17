import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var model: StudioModel
    @AppStorage("showAnalytics") private var showAnalytics = true
    @State private var deviceChoice = "auto"
    @State private var showingAudioImporter = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            mainPanel
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .fileImporter(isPresented: $showingAudioImporter, allowedContentTypes: [.audio], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { model.transcribeFile(url) }
        }
        .onChange(of: deviceChoice) { _, value in
            model.deviceChoiceIsAutomatic = value == "auto"
            model.selectedDevice = value == "auto" ? model.devices.first?.id : model.devices.first(where: { $0.id.description == value })?.id
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "waveform.badge.mic").font(.system(size: 24)).foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 2) { Text("Parakeet Studio").font(.headline); Text("LOCAL TRANSCRIPTION").font(.system(size: 9, weight: .bold)).tracking(1.1).foregroundStyle(.secondary) }
            }.padding(.top, 22)
            HStack { Text("LIBRARY").font(.caption.weight(.semibold)).foregroundStyle(.secondary); Spacer(); Text("\(model.recordings.count)").font(.caption).foregroundStyle(.tertiary) }
            ScrollView {
                LazyVStack(spacing: 5) {
                    ForEach(model.recordings) { item in
                        Button { model.select(item) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Text(item.createdAt, style: .date).font(.caption2).foregroundStyle(.secondary)
                                Text(item.captions.first?.text ?? "No transcript").font(.caption2).foregroundStyle(.tertiary).lineLimit(2)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(9)
                                .background(model.selectedRecording?.id == item.id ? Color.accentColor.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain)
                    }
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .leading, spacing: 8) {
                Label("Microphone", systemImage: "mic").font(.caption.weight(.semibold))
                Picker("Input device", selection: $deviceChoice) {
                    Text("Automatic · best quality").tag("auto")
                    ForEach(model.devices) { device in Text("\(device.name) · \(Int(device.sampleRate / 1000)) kHz · \(device.channels) ch").tag(device.id.description) }
                }.labelsHidden().pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading)
                Text("Auto selects the input with the most channels and highest sample rate.").font(.caption2).foregroundStyle(.secondary)
                Button("Refresh devices") { model.refreshDevices() }.font(.caption)
            }.padding(12).background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(.horizontal, 16).frame(width: 260).background(Color(nsColor: .controlBackgroundColor))
    }

    private var mainPanel: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if showAnalytics {
                AnalyticsView(latency: model.latency)
                Divider()
            }
            if model.selectedRecording == nil && !model.isRecording { emptyState }
            else { recordingView }
            Divider()
            HStack(spacing: 8) {
                Circle().fill(model.isRecording ? .red : (model.isModelReady ? .green : .orange)).frame(width: 7, height: 7)
                Text(model.status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Toggle("Analytics", isOn: $showAnalytics).toggleStyle(.switch).controlSize(.small)
                Text("On-device · Parakeet TDT").font(.caption2).foregroundStyle(.tertiary)
            }.padding(.horizontal, 20).padding(.vertical, 10)
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.isRecording ? "Live session" : (model.selectedRecording?.title ?? "Your recordings")).font(.title3.weight(.semibold))
                Text(model.isRecording ? "Audio is saved as it is captured" : "Record speech or replay a saved session with subtitles").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if model.isRecording {
                Label("REC", systemImage: "record.circle.fill").font(.caption.weight(.bold)).foregroundStyle(.red)
                Button { model.stopRecording() } label: { Label("Stop & save", systemImage: "stop.fill") }.buttonStyle(.borderedProminent).tint(.red)
            } else {
                Button { showingAudioImporter = true } label: { Label("Transcribe audio…", systemImage: "doc.waveform") }.buttonStyle(.bordered).disabled(!model.isModelReady || model.isProcessing)
                Button { model.startRecording() } label: { Label("Record", systemImage: "record.circle") }.buttonStyle(.borderedProminent).disabled(!model.isModelReady || model.isProcessing)
            }
        }.padding(.horizontal, 22).padding(.vertical, 17)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "waveform").font(.system(size: 46)).foregroundStyle(.blue.opacity(0.7))
            Text("Your private media library").font(.title2.weight(.semibold))
            Text("Record live speech with local Parakeet TDT. Audio and SRT subtitles are saved together in Documents/ParakeetStudio.").multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 420)
            HStack {
                Button { model.startRecording() } label: { Label("Record speech", systemImage: "mic.fill") }.buttonStyle(.borderedProminent).disabled(!model.isModelReady)
                Button { showingAudioImporter = true } label: { Label("Open audio", systemImage: "folder") }.buttonStyle(.bordered).disabled(!model.isModelReady)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var recordingView: some View {
        VStack(spacing: 0) {
            if model.isRecording {
                VStack(alignment: .leading, spacing: 12) {
                    HStack { Image(systemName: "waveform").foregroundStyle(.red); Text("LIVE CAPTIONS").font(.caption.weight(.bold)).tracking(1).foregroundStyle(.secondary) }
                    ScrollViewReader { reader in
                        ScrollView { Text(model.liveText.isEmpty ? "Start speaking…" : model.liveText).font(.system(size: 20)).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(model.liveText.isEmpty ? .tertiary : .primary).id("live") }
                        .onChange(of: model.liveText) { reader.scrollTo("live", anchor: .bottom) }
                    }
                }.padding(24).frame(maxHeight: .infinity, alignment: .topLeading)
            } else if let item = model.selectedRecording {
                VStack(spacing: 0) {
                    Spacer()
                    Text(highlight(model.activeCaption)).font(.system(size: 22, weight: .medium)).multilineTextAlignment(.center).padding(.horizontal, 50).frame(minHeight: 100)
                    Text("SUBTITLE PREVIEW").font(.caption2.weight(.bold)).tracking(1.2).foregroundStyle(.tertiary)
                    Spacer()
                    playbackControls(item)
                    Divider()
                    transcriptList(item)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func playbackControls(_ item: Recording) -> some View {
        VStack(spacing: 10) {
            HStack { Text(clock(model.playbackTime)); Slider(value: Binding(get: { model.playbackTime }, set: { model.seek(to: $0) }), in: 0...max(model.duration, 1)); Text(clock(model.duration)) }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            HStack(spacing: 16) {
                Button { model.togglePlayback() } label: { Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").font(.title2) }.buttonStyle(.plain)
                Picker("Speed", selection: $model.speed) {
                    ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { rate in
                        Text(String(format: "%g×", rate)).tag(rate)
                    }
                }.frame(width: 126)
                Text(item.title).font(.caption.weight(.medium)).lineLimit(1); Spacer()
                Button { model.exportSubtitles(item) } label: { Label("Export SRT", systemImage: "captions.bubble") }.buttonStyle(.bordered)
            }
        }.padding(18)
    }

    private func transcriptList(_ item: Recording) -> some View {
        ScrollViewReader { reader in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(item.captions) { cue in
                    Button { model.seek(to: cue.start) } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Text(clock(cue.start)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                            Text(highlight(cue)).font(.system(size: 13)).foregroundStyle(.primary).frame(maxWidth: .infinity, alignment: .leading)
                        }.padding(10).background(model.activeCaption?.id == cue.id ? Color.accentColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain).id(cue.id)
                }
                if item.captions.isEmpty { Text("No subtitle cues available.").font(.caption).foregroundStyle(.secondary).padding() }
            }.padding(14)
        }.onChange(of: model.activeCaption?.id) { _, id in
            if let id { reader.scrollTo(id, anchor: .center) }
        }
        }.frame(height: 190).background(Color.primary.opacity(0.025))
    }

    private func highlight(_ cue: Caption?) -> AttributedString {
        guard let cue else { return AttributedString(" ") }
        guard let words = cue.words, model.playbackTime >= cue.start, model.playbackTime < cue.end else {
            return AttributedString(cue.text)
        }
        var line = AttributedString()
        let current = words.lastIndex { $0.startTime <= model.playbackTime }
        for (i, word) in words.enumerated() {
            if i > 0 { line += AttributedString(" ") }
            var part = AttributedString(word.word)
            if i == current && model.playbackTime < max(word.endTime, word.startTime + 0.15) {
                part.backgroundColor = .yellow
                part.foregroundColor = .black
            }
            line += part
        }
        return line
    }

    private func clock(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "00:00" }
        return String(format: "%02d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }
}
