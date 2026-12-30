import SwiftUI
import UpdaterCore

@MainActor
struct ContentView: View {
    @ObservedObject var model: UpdateModel
    private let portTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("VC02 Updater")
                .font(.title2.weight(.semibold))
            fileCard
            portCard
            statusCard
            actionButton
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 24)
        .frame(width: 440)
        .background(Backdrop().ignoresSafeArea())
        .onReceive(portTimer) { _ in model.refreshPorts() }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            model.load(url)
            return true
        } isTargeted: { model.isDropTarget = $0 }
    }

    // MARK: Cards

    private var fileCard: some View {
        HStack(spacing: 14) {
            Image(systemName: model.firmware == nil ? "doc.badge.plus" : "doc.fill")
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.firmware?.name ?? "Firmware file")
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(fileDetail)
                    .font(.callout)
                    .foregroundStyle(model.fileProblem == nil ? Color.secondary : Color.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Choose…") { model.chooseFile() }
                .disabled(model.isBusy)
        }
        .glassCard(highlighted: model.isDropTarget)
    }

    private var fileDetail: String {
        if let problem = model.fileProblem { return problem }
        guard let firmware = model.firmware else { return "Choose or drop an _update.bin file" }
        return ByteCountFormatter.string(fromByteCount: Int64(firmware.data.count), countStyle: .file)
    }

    private var portCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "cable.connector")
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 30)
                .accessibilityHidden(true)
            Text("Serial port").font(.headline)
            Spacer(minLength: 8)
            if model.ports.isEmpty {
                Text("No adapter found").foregroundStyle(.secondary)
            } else {
                Picker("Serial port", selection: $model.port) {
                    if model.port.isEmpty { Text("Select").tag("") }
                    ForEach(model.ports, id: \.self) { path in
                        Text(path.replacingOccurrences(of: "/dev/cu.", with: "")).tag(path)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 210)
                .disabled(model.isBusy)
            }
        }
        .glassCard()
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(status.title, systemImage: status.icon)
                    .font(.headline)
                    .foregroundStyle(status.color)
                Spacer()
                if model.phase == .writing {
                    Text(model.progress, format: .percent.precision(.fractionLength(0)))
                        .font(.headline.monospacedDigit())
                }
            }
            if model.phase == .waiting {
                VStack(alignment: .leading, spacing: 8) {
                    hintStep(1, "Press the **BOOT** button")
                    hintStep(2, "Press the **RESET** button")
                }
                .padding(.vertical, 4)
            }
            switch model.phase {
            case .waiting, .erasing: ProgressView().progressViewStyle(.linear)
            case .writing: ProgressView(value: model.progress)
            default: EmptyView()
            }
            Text(status.detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
        .glassCard()
    }

    private func hintStep(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            Text("\(number)")
                .font(.callout.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.accentColor))
            Text(text).font(.title3)
        }
        .accessibilityElement(children: .combine)
    }

    private var status: (title: String, detail: String, icon: String, color: Color) {
        switch model.phase {
        case .idle:
            return ("Ready", "Connect the board, then click Update.", "circle.dashed", .primary)
        case .waiting:
            return ("Waiting for the board", "Writing starts automatically.", "power", .primary)
        case .erasing:
            return ("Erasing", "Keep the board powered and connected.", "eraser", .primary)
        case .writing:
            return ("Writing firmware", "Keep the board powered and connected.", "arrow.down.circle", .primary)
        case .done:
            return ("Update complete", "The board is restarting with the new firmware.", "checkmark.circle.fill", .green)
        case .failed(let message):
            return ("Update failed", message, "exclamationmark.triangle.fill", .red)
        }
    }

    private var actionButton: some View {
        Button {
            if model.isBusy { model.stop() } else { model.start() }
        } label: {
            Text(model.isBusy ? "Stop" : "Update")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(model.isBusy ? Color.red : Color.accentColor)
        .disabled(!model.isBusy && !model.canStart)
    }
}
