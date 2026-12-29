import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Settings

enum Key {
    static let library = "libraryPath", drive = "drivePath", move = "moveToDrive", split = "autoSplit"
    static let keep = "keepRecording", loud = "normaliseLoudness", target = "loudnessTarget"
    static let blue = "blueMinutes", bitrate = "bitrateMbps", monitor = "monitorSound"
    static let recordGain = "recordingGainDB", listen = "listenVolume"
    static let video = "videoDevice", audio = "audioDevice"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            library: NSHomeDirectory() + "/Desktop/VHS captures", drive: "", move: false, split: true,
            keep: true, loud: true, target: -16.0, blue: 2.0, bitrate: 8, monitor: true, video: "", audio: "",
            recordGain: 0.0, listen: 1.0,
        ])
    }
}

/// Decides, from one look per second, when the tape has run out.
struct TapeWatch {
    let limit: Int
    var seenFootage = false
    var blankFor = 0

    /// Blank is the VCR's blue screen or a black picture, as a Video8 camera gives.
    mutating func see(blank: Bool) -> Bool {
        blankFor = blank ? blankFor + 1 : 0
        seenFootage = seenFootage || !blank
        return seenFootage && blankFor >= limit
    }
}

// MARK: - Level meter

/// Input level per channel in dBFS. Its own object, so ten updates a second redraw only the meter.
final class Meter: ObservableObject {
    static let floor: Float = -60
    @Published var levels: [Float] = []
    @Published var peaks: [Float] = []

    /// Position on the bar: 0 at the floor or below, 1 at full scale.
    static func fraction(_ decibels: Float) -> Double {
        Double(max(0, min(1, (decibels - floor) / -floor)))
    }
}

struct LevelMeter: View {
    @ObservedObject var meter: Meter

    private var loudest: Float { meter.peaks.max() ?? -160 }

    var body: some View {
        HStack(spacing: 10) {
            Text("Input level").frame(width: 120, alignment: .leading)
            VStack(spacing: 3) {
                ForEach(0..<max(1, meter.levels.count), id: \.self) { channel in bar(channel) }
            }
            Text(loudest >= -1 ? "Clipping" : loudest <= Meter.floor ? "Silent" : String(format: "%.0f dB", loudest))
                .monospacedDigit()
                .foregroundStyle(loudest >= -1 ? Color.red : Color.primary)
                .frame(width: 62, alignment: .trailing)
        }
        .help("Loudness coming in from the capture card, before any volume setting. Peaks between -12 and -3 dB are ideal.")
    }

    private func bar(_ channel: Int) -> some View {
        GeometryReader { area in
            let width = area.size.width
            let level = channel < meter.levels.count ? Meter.fraction(meter.levels[channel]) : 0
            let peak = channel < meter.peaks.count ? Meter.fraction(meter.peaks[channel]) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Color.gray.opacity(0.25))
                // Green up to -12 dB, yellow to -3 dB, red above.
                LinearGradient(stops: [
                    .init(color: .green, location: 0), .init(color: .green, location: 0.8),
                    .init(color: .yellow, location: 0.8), .init(color: .yellow, location: 0.95),
                    .init(color: .red, location: 0.95),
                ], startPoint: .leading, endPoint: .trailing)
                    .mask(alignment: .leading) { Capsule().frame(width: width * level) }
                if peak > 0 {
                    Rectangle().fill(Color.primary).frame(width: 2).offset(x: (width - 2) * peak)
                }
            }
        }
        .frame(height: 6)
    }
}

// MARK: - Tools

/// A self-contained copy carries its own Python and ffmpeg; otherwise Homebrew's are used.
func bundledTools() -> (python: String, path: String) {
    #if arch(arm64)
    let arch = "arm64"
    #else
    let arch = "x86_64"
    #endif
    let folder = (Bundle.main.resourcePath ?? "") + "/tools/" + arch
    let own = folder + "/python/bin/python3"
    if FileManager.default.isExecutableFile(atPath: own) {
        return (own, folder + ":/usr/bin:/bin")
    }
    // Homebrew lives in /opt/homebrew on Apple Silicon and /usr/local on Intel.
    let brew = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3"]
        .first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/python3"
    return (brew, "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin")
}

// MARK: - Capture

final class Recorder: NSObject, ObservableObject, AVCaptureFileOutputRecordingDelegate,
                      AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    let meter = Meter()
    private let movie = AVCaptureMovieFileOutput()
    private let frames = AVCaptureVideoDataOutput()
    private let monitor = AVCaptureAudioPreviewOutput()
    private let queue = DispatchQueue(label: "capture")

    @Published var videoDevices: [AVCaptureDevice] = []
    @Published var audioDevices: [AVCaptureDevice] = []
    @Published var isRecording = false
    @Published var isBusy = false
    @Published var hasPicture = false
    @Published var isBlank = false
    @Published var elapsed = 0
    @Published var freeGB = 0.0
    @Published var message = "Connect the capture card, then press Record and press play on the VCR."
    @Published var log: [String] = []

    private var lastFrame = Date.distantPast
    private var lastLook = Date.distantPast
    private var watch = TapeWatch(limit: 120)
    private var activity: NSObjectProtocol?
    private var timer: Timer?
    private var started = Date()
    var whenFinished: (() -> Void)?

    private var defaults: UserDefaults { .standard }
    var library: URL { URL(fileURLWithPath: defaults.string(forKey: Key.library)!) }

    func start() {
        guard timer == nil else { return }
        AVCaptureDevice.requestAccess(for: .video) { video in
            AVCaptureDevice.requestAccess(for: .audio) { audio in
                DispatchQueue.main.async {
                    if !video || !audio {
                        self.message = "Allow Camera and Microphone for VHS Recorder in System Settings → Privacy & Security, then reopen the app."
                    }
                    self.refreshDevices()
                    self.configure()
                }
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        let levels = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.readLevels() }
        RunLoop.main.add(levels, forMode: .common)  // keeps moving while a slider is dragged
        for name in [NSNotification.Name.AVCaptureDeviceWasConnected, .AVCaptureDeviceWasDisconnected] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refreshDevices()
                if self?.isRecording == false { self?.configure() }
            }
        }
    }

    func refreshDevices() {
        // The older listing call: it works from macOS 12 up and includes USB capture cards.
        videoDevices = AVCaptureDevice.devices(for: .video)
        audioDevices = AVCaptureDevice.devices(for: .audio)
    }

    /// The saved choice, else the capture card. Never silently the Mac's own camera or microphone.
    private func pick(_ devices: [AVCaptureDevice], saved: String, card: String) -> AVCaptureDevice? {
        devices.first { $0.uniqueID == defaults.string(forKey: saved) }
            ?? devices.first { $0.localizedName == card }
    }

    func applyListening() {
        monitor.volume = defaults.bool(forKey: Key.monitor) ? Float(defaults.double(forKey: Key.listen)) : 0
    }

    func configure() {
        let video = pick(videoDevices, saved: Key.video, card: "USB Video")
        let audio = pick(audioDevices, saved: Key.audio, card: "USB Digital Audio")
        queue.async {
            self.session.beginConfiguration()
            self.session.inputs.forEach(self.session.removeInput)
            for device in [video, audio].compactMap({ $0 }) {
                if let input = try? AVCaptureDeviceInput(device: device), self.session.canAddInput(input) {
                    self.session.addInput(input)
                }
            }
            self.frames.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            self.frames.setSampleBufferDelegate(self, queue: self.queue)
            for output in [self.movie, self.frames, self.monitor] as [AVCaptureOutput]
            where !self.session.outputs.contains(output) && self.session.canAddOutput(output) {
                self.session.addOutput(output)
            }
            self.movie.movieFragmentInterval = CMTime(seconds: 10, preferredTimescale: 600)
            self.session.commitConfiguration()
            self.applyListening()
            if !self.session.isRunning { self.session.startRunning() }
        }
        if video == nil { message = "No capture card found. Plug it in, or choose a device in Settings." }
    }

    private func readLevels() {
        let channels = movie.connection(with: .audio)?.audioChannels ?? []
        meter.levels = channels.map(\.averagePowerLevel)
        meter.peaks = channels.map(\.peakHoldLevel)
    }

    private func tick() {
        hasPicture = Date().timeIntervalSince(lastFrame) < 2
        let values = try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        freeGB = Double(values?.volumeAvailableCapacityForImportantUsage ?? 0) / 1e9
        guard isRecording else { return }
        elapsed = Int(Date().timeIntervalSince(started))
        if freeGB < 4 {
            stop(reason: "Stopped: the disk is almost full.")
        } else if hasPicture && watch.see(blank: isBlank) {
            stop(reason: "The tape has ended.")
        } else if !hasPicture && elapsed > 15 {
            stop(reason: "Stopped: no picture from the capture card. Is another app using it?")
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = Date()
        guard now.timeIntervalSince(lastLook) > 0.5, let image = CMSampleBufferGetImageBuffer(buffer) else { return }
        lastLook = now
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(image) else { return }
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(image)
        var blue = 0, black = 0, total = 0
        for y in stride(from: 0, to: CVPixelBufferGetHeight(image), by: 20) {
            for x in stride(from: 0, to: CVPixelBufferGetWidth(image), by: 20) {
                let p = y * row + x * 4
                let b = Int(bytes[p]), g = Int(bytes[p + 1]), r = Int(bytes[p + 2])
                if b > 120 && b - max(r, g) > 90 { blue += 1 }
                if max(r, g, b) < 45 { black += 1 }
                total += 1
            }
        }
        let result = blue * 10 > total * 9 || black * 100 > total * 99
        DispatchQueue.main.async { self.lastFrame = now; self.isBlank = result }
    }

    // MARK: Recording

    func record() {
        guard hasPicture else { message = "No picture from the capture card yet."; return }
        guard freeGB > 6 else { message = "Less than 6 GB free; make room first."; return }
        let folder = library.appendingPathComponent("recordings")
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { message = "Cannot use the library folder: \(error.localizedDescription)"; return }
        let format = DateFormatter()
        format.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let file = folder.appendingPathComponent("Tape \(format.string(from: Date())).mov")
        guard let connection = movie.connection(with: .video) else { message = "The capture card is not ready."; return }
        movie.setOutputSettings([
            AVVideoCodecKey: AVVideoCodecType.h264,
            // The card upscales VHS to 1080p; 720p loses nothing and saves space.
            AVVideoWidthKey: 1280, AVVideoHeightKey: 720,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: defaults.integer(forKey: Key.bitrate) * 1_000_000],
        ], for: connection)
        watch = TapeWatch(limit: max(30, Int(defaults.double(forKey: Key.blue) * 60)))
        started = Date()
        elapsed = 0
        isRecording = true
        message = "Recording. Press play on the VCR."
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled, .idleDisplaySleepDisabled],
            reason: "Recording a tape")
        movie.startRecording(to: file, recordingDelegate: self)
    }

    func stop(reason: String = "Stopped.") {
        guard isRecording else { return }
        isRecording = false
        isBusy = true
        message = reason
        movie.stopRecording()
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo file: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        DispatchQueue.main.async {
            self.isRecording = false
            if let activity = self.activity { ProcessInfo.processInfo.endActivity(activity) }
            self.activity = nil
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard size > 0 else {
                self.message = "Nothing was recorded: \(error?.localizedDescription ?? "unknown error")"
                self.finish()
                return
            }
            self.log = ["Saved \(file.lastPathComponent)"]
            if self.whenFinished != nil { self.finish(); return }  // quitting: keep the file, skip processing
            self.process(file, isOwnRecording: true)
        }
    }

    // MARK: Processing

    /// Split, optionally drop the full recording, then optionally move everything to the drive.
    func process(_ file: URL, isOwnRecording: Bool) {
        isBusy = true
        let split = defaults.bool(forKey: Key.split) || !isOwnRecording
        let gain = isOwnRecording ? defaults.double(forKey: Key.recordGain) : 0
        let adjustRecording = {
            if gain == 0 || !FileManager.default.fileExists(atPath: file.path) { self.moveToDrive(); return }
            self.message = "Setting the recording volume."
            self.run(["gain.py", file.path, "\(gain)"]) { succeeded in
                if !succeeded { self.log.append("Volume not changed; the recording is as captured.") }
                self.moveToDrive()
            }
        }
        guard split else { adjustRecording(); return }
        var arguments = ["split.py", file.path, "--out", library.path,
                         "--bitrate", "\(defaults.integer(forKey: Key.bitrate))M",
                         "--gain=\(gain)"]
        if defaults.bool(forKey: Key.loud) {
            arguments.append("--loudness=\(defaults.double(forKey: Key.target))")
        }
        message = "Splitting into clips. This takes a few minutes."
        run(arguments) { succeeded in
            guard succeeded else {
                self.message = "Splitting failed; the recording is kept. See the details below."
                self.finish()
                return
            }
            let foundClips = !(self.log.last ?? "").hasPrefix("0 clips")
            if isOwnRecording && foundClips && !self.defaults.bool(forKey: Key.keep) {
                try? FileManager.default.removeItem(at: file)
                self.log.append("Removed the full recording; the clips are kept.")
            }
            adjustRecording()
        }
    }

    func moveToDrive() {
        let drive = defaults.string(forKey: Key.drive) ?? ""
        guard defaults.bool(forKey: Key.move), !drive.isEmpty else {
            message = "Done."
            finish()
            return
        }
        isBusy = true
        message = "Copying to the drive and checking the copies."
        run(["move.py", library.path, drive]) { succeeded in
            self.message = succeeded ? "Done. Moved to the drive."
                : "Not moved: the files are still on this Mac. Use Move Now when the drive is connected."
            self.finish()
        }
    }

    private func finish() {
        isBusy = false
        whenFinished?()
    }

    private func run(_ arguments: [String], then: @escaping (Bool) -> Void) {
        let process = Process(), pipe = Pipe()
        let tools = bundledTools()
        process.executableURL = URL(fileURLWithPath: tools.python)
        process.arguments = ["-u"] + arguments
        process.currentDirectoryURL = Bundle.main.resourceURL
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = tools.path
        environment["PYTHONDONTWRITEBYTECODE"] = "1"
        process.environment = environment
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch {
            log.append("Cannot start Python: \(error.localizedDescription)")
            then(false)
            return
        }
        DispatchQueue.global().async {
            var pending = Data()
            while case let data = pipe.fileHandleForReading.availableData, !data.isEmpty {
                pending.append(data)
                while let newline = pending.firstIndex(of: 10) {
                    let line = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
                    pending.removeSubrange(pending.startIndex...newline)
                    DispatchQueue.main.async { self.log.append(line) }
                }
            }
            process.waitUntilExit()
            DispatchQueue.main.async { then(process.terminationStatus == 0) }
        }
    }
}

// MARK: - Views

struct Preview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = NSColor.black.cgColor
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

struct SettingsButton: View {
    var body: some View {
        if #available(macOS 14, *) {
            SettingsLink { Text("Settings…") }
        } else {
            Button("Settings…") {
                let name = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 13
                    ? "showSettingsWindow:" : "showPreferencesWindow:"
                NSApp.sendAction(Selector((name)), to: nil, from: nil)
            }
        }
    }
}

extension View {
    @ViewBuilder func groupedForm() -> some View {
        if #available(macOS 13, *) { formStyle(.grouped) } else { padding(20) }
    }
}

func chooseFolder() -> String? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    return panel.runModal() == .OK ? panel.url?.path : nil
}

struct MainView: View {
    @ObservedObject var recorder: Recorder
    @AppStorage(Key.library) private var library = ""
    @AppStorage(Key.move) private var move = false
    @AppStorage(Key.recordGain) private var recordGain = 0.0
    @AppStorage(Key.listen) private var listen = 1.0
    @AppStorage(Key.monitor) private var listening = true

    private var idle: Bool { !recorder.isRecording && !recorder.isBusy }

    var body: some View {
        VStack(spacing: 12) {
            Preview(session: recorder.session)
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if !recorder.hasPicture { Text("No picture").foregroundStyle(.white) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            HStack {
                Button(recorder.isRecording ? "Stop" : "Record") {
                    recorder.isRecording ? recorder.stop() : recorder.record()
                }
                .keyboardShortcut("r")
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
                .disabled(recorder.isBusy || (!recorder.isRecording && !recorder.hasPicture))
                if recorder.isRecording {
                    Text(String(format: "%d:%02d", recorder.elapsed / 60, recorder.elapsed % 60))
                        .monospacedDigit().font(.title2)
                    if recorder.isBlank { Text("blank screen").foregroundStyle(.blue) }
                }
                if recorder.isBusy { ProgressView().controlSize(.small) }
                Spacer()
                Text(String(format: "%.0f GB free", recorder.freeGB)).foregroundStyle(.secondary)
            }
            LevelMeter(meter: recorder.meter)
            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    Text("Recording volume").frame(width: 120, alignment: .leading)
                    Slider(value: $recordGain, in: -12...12, step: 1)
                    Text(recordGain == 0 ? "0 dB" : String(format: "%+.0f dB", recordGain))
                        .monospacedDigit().frame(width: 52, alignment: .trailing)
                }
                .help("Added to the saved files after recording. You will not hear it in the preview.")
                HStack(spacing: 10) {
                    Text("Listening volume").frame(width: 120, alignment: .leading)
                    Slider(value: $listen, in: 0...1).disabled(!listening)
                    Button { listening.toggle() } label: {
                        Image(systemName: listening ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    }
                    .frame(width: 52, alignment: .trailing)
                    .help("Mute the preview. The recording keeps its sound.")
                }
            }
            .onChange(of: listen) { _ in recorder.applyListening() }
            .onChange(of: listening) { _ in recorder.applyListening() }
            Text(recorder.message).frame(maxWidth: .infinity, alignment: .leading)
            if let last = recorder.log.last {
                Text(last).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(recorder.log.suffix(15).joined(separator: "\n"))
            }
            HStack {
                Button("Split a Video…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.movie]
                    if panel.runModal() == .OK, let url = panel.url { split(url) }
                }
                .disabled(!idle)
                if move { Button("Move Now") { recorder.moveToDrive() }.disabled(!idle) }
                Spacer()
                Button("Open Library") {
                    try? FileManager.default.createDirectory(atPath: library, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(URL(fileURLWithPath: library))
                }
                SettingsButton()
            }
        }
        .padding()
        .frame(minWidth: 640, minHeight: 640)
        .onAppear { recorder.start() }
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            guard idle, let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { DispatchQueue.main.async { split(url) } }
            }
            return true
        }
    }

    private func split(_ url: URL) {
        recorder.log = []
        recorder.process(url, isOwnRecording: false)
    }
}

struct SettingsView: View {
    @ObservedObject var recorder: Recorder
    @AppStorage(Key.library) private var library = ""
    @AppStorage(Key.drive) private var drive = ""
    @AppStorage(Key.move) private var move = false
    @AppStorage(Key.split) private var split = true
    @AppStorage(Key.keep) private var keep = true
    @AppStorage(Key.loud) private var loud = true
    @AppStorage(Key.target) private var target = -16.0
    @AppStorage(Key.blue) private var blue = 2.0
    @AppStorage(Key.bitrate) private var bitrate = 8
    @AppStorage(Key.video) private var video = ""
    @AppStorage(Key.audio) private var audio = ""

    var body: some View {
        Form {
            Section("Folders") {
                folderRow("Library on this Mac", path: $library)
                Toggle("Move to an external drive afterwards", isOn: $move)
                if move {
                    folderRow("Folder on the drive", path: $drive)
                    Text("Everything in the library is copied, checked, and then removed from this Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("After recording") {
                Toggle("Split into clips", isOn: $split)
                Toggle("Keep the full recording too", isOn: $keep).disabled(!split)
                Toggle("Normalise loudness (one change per tape)", isOn: $loud)
                Picker("Loudness", selection: $target) {
                    Text("Loud (-14 LUFS)").tag(-14.0)
                    Text("Standard (-16 LUFS)").tag(-16.0)
                    Text("Broadcast (-23 LUFS)").tag(-23.0)
                }.disabled(!loud)
            }
            Section("Recording") {
                Picker("Video quality", selection: $bitrate) {
                    Text("Smaller (5 Mbps, about 2 GB an hour)").tag(5)
                    Text("Standard (8 Mbps, about 4 GB an hour)").tag(8)
                    Text("Best (12 Mbps, about 5.5 GB an hour)").tag(12)
                }
                Stepper("Stop after \(blue, specifier: "%g") min of blue or black screen", value: $blue, in: 0.5...10, step: 0.5)
                devicePicker("Video device", selection: $video, devices: recorder.videoDevices)
                devicePicker("Sound device", selection: $audio, devices: recorder.audioDevices)
            }
        }
        .groupedForm()
        .frame(width: 520, height: 600)
        .onChange(of: video) { _ in recorder.configure() }
        .onChange(of: audio) { _ in recorder.configure() }
        .disabled(recorder.isRecording || recorder.isBusy)
    }

    private func folderRow(_ title: String, path: Binding<String>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(path.wrappedValue.isEmpty ? "Not chosen" : path.wrappedValue)
                .lineLimit(1).truncationMode(.middle)
            Button("Choose…") { if let chosen = chooseFolder() { path.wrappedValue = chosen } }
        }
    }

    private func devicePicker(_ title: String, selection: Binding<String>, devices: [AVCaptureDevice]) -> some View {
        Picker(title, selection: selection) {
            Text("Capture card (automatic)").tag("")
            ForEach(devices, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    let recorder = Recorder()

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if recorder.isRecording {
            // Close the file properly before quitting.
            recorder.whenFinished = { NSApp.reply(toApplicationShouldTerminate: true) }
            recorder.stop(reason: "Saving before quitting.")
            return .terminateLater
        }
        if recorder.isBusy {
            let alert = NSAlert()
            alert.messageText = "Still processing"
            alert.informativeText = "Quitting now may leave the clips unfinished. The recording is kept."
            alert.addButton(withTitle: "Keep Working")
            alert.addButton(withTitle: "Quit Anyway")
            return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
        }
        return .terminateNow
    }
}

struct VHSRecorderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("VHS Recorder") { MainView(recorder: delegate.recorder) }
            .commands { CommandGroup(replacing: .newItem) {} }  // one window only
        Settings { SettingsView(recorder: delegate.recorder) }
    }
}

@main
enum Main {
    static func main() {
        if CommandLine.arguments.contains("--self-test") {
            var waiting = TapeWatch(limit: 3)
            precondition((0..<10).allSatisfy { _ in !waiting.see(blank: true) }, "waits for play")
            var ending = TapeWatch(limit: 3)
            precondition([false, true, true, true].map { ending.see(blank: $0) } == [false, false, false, true])
            precondition([-160, -60, -30, 0, 3].map { Meter.fraction($0) } == [0, 0, 0.5, 1, 1], "meter scale")
            print("self-test passed")
            return
        }
        Key.registerDefaults()
        VHSRecorderApp.main()
    }
}
