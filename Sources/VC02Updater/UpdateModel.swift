import AppKit
import SwiftUI
import UniformTypeIdentifiers
import UpdaterCore

/// Everything the window shows. Changed only on the main thread.
final class UpdateModel: ObservableObject {
    enum Phase: Equatable { case idle, waiting, erasing, writing, done, failed(String) }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var progress: Double = 0
    @Published private(set) var firmware: Firmware?
    @Published private(set) var fileProblem: String?
    @Published private(set) var ports: [String] = []
    @Published var port: String = ""
    @Published var isDropTarget = false

    private var cancelFlag: CancelFlag?

    init() { refreshPorts() }

    var isBusy: Bool { phase == .waiting || phase == .erasing || phase == .writing }
    var canStart: Bool { firmware != nil && ports.contains(port) && !isBusy }

    // MARK: Choosing

    @MainActor
    func chooseFile() {
        let panel = NSOpenPanel()
        panel.title = "Choose Firmware"
        panel.message = "Choose the firmware file ending in _update.bin"
        panel.allowedContentTypes = [UTType(filenameExtension: "bin") ?? .data]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { load(url) }
    }

    func load(_ url: URL) {
        guard !isBusy else { return }
        phase = .idle
        do {
            firmware = try Firmware(url: url)
            fileProblem = nil
        } catch {
            firmware = nil
            fileProblem = error.localizedDescription
        }
    }

    func refreshPorts() {
        guard !isBusy else { return }
        let found = SerialPort.available()
        if found != ports { ports = found }
        if !found.contains(port) {
            // Only preselect something that looks like a USB adapter.
            port = found.first(where: SerialPort.looksLikeUSB) ?? ""
        }
    }

    // MARK: Updating

    func start() {
        guard canStart, let firmware = firmware else { return }
        let flag = CancelFlag()
        let path = port
        cancelFlag = flag
        progress = 0
        phase = .waiting

        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Updating firmware")
        let worker = Thread { [weak self] in
            var problem: Error?
            do {
                let serial = try SerialPort(path: path)
                defer { serial.close() }
                try Updater(port: serial, cancel: flag) { event in
                    DispatchQueue.main.async { self?.handle(event) }
                }.run(firmware)
            } catch {
                problem = error
            }
            let outcome = problem
            DispatchQueue.main.async {
                ProcessInfo.processInfo.endActivity(activity)
                self?.finish(outcome)
            }
        }
        worker.qualityOfService = .userInitiated
        worker.start()
    }

    func stop() { cancelFlag?.cancel() }

    private func handle(_ event: Updater.Event) {
        switch event {
        case .waitingForBoard: phase = .waiting
        case .erasing: phase = .erasing
        case .progress(let sent, let total):
            phase = .writing
            progress = Double(sent) / Double(total)
        case .retry, .finished: break
        }
    }

    private func finish(_ problem: Error?) {
        let hadStarted = phase == .erasing || phase == .writing
        cancelFlag = nil
        switch problem {
        case nil:
            phase = .done
        case .some(UpdateError.cancelled) where !hadStarted:
            phase = .idle
        case .some(let error):
            let recovery = hadStarted ? " The board needs a complete update before it will start." : ""
            phase = .failed(error.localizedDescription + recovery)
        }
    }
}
