import SwiftUI

struct FreewheelSetting: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("LTC freewheel", selection: Binding(get: { model.freewheelSeconds }, set: model.setFreewheelSeconds)) {
                Text("Off").tag(0)
                ForEach(1...10, id: \.self) { seconds in
                    Text(seconds == 1 ? "1 second" : "\(seconds) seconds").tag(seconds)
                }
            }
            .disabled(model.isArmed || model.operationBlocked)
            Text(model.freewheelSeconds == 0
                 ? "Follow waits for real LTC during a dropout."
                 : "Follow keeps firing cues if LTC goes silent, even on a pause. When time runs out, it waits for LTC.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SetupButton: View {
    @ObservedObject var model: AppModel
    var compact = false
    var body: some View {
        Button { model.showingSetup.toggle() } label: {
            Label(model.setupStepsReady == 2 ? "Setup" : "Setup \(model.setupStepsReady)/2",
                  systemImage: model.setupStepsReady == 2 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: compact ? 9 : 12, weight: .semibold))
                .fixedSize()
        }
        .foregroundStyle(model.setupStepsReady == 2 ? Color.mint : Color.orange)
        .help("Open startup setup: ProPresenter, timecode input, and output mode")
        .accessibilityLabel("Setup checklist, \(model.setupStepsReady) of 2 connections ready")
        .popover(isPresented: $model.showingSetup, arrowEdge: .bottom) {
            SetupView(model: model).preferredColorScheme(.dark)
        }
    }
}

struct SetupView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Before you start").font(.title2.bold())
                Spacer()
                CheckForUpdatesButton(model: model, updater: model.updater, onlyWhenAvailable: true)
                Button { model.showingSetup = false } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Close setup checklist")
            }
            Text("Your show and window are restored. Reconnect for this session, then choose Record or Follow.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    connectionStep
                    Divider()
                    timecodeStep
                }.padding(.trailing, 3)
            }
            Divider()
            OutputModeControl(model: model, compact: true)
            Text("Each launch starts in Dry Run. Choose Go Live to send slides to ProPresenter.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            HStack(alignment: .center) {
                Text(model.setupStepsReady == 2 ? "Connections ready. Arm when you’re ready." : "You can close this now. Setup stays visible in every view.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Done") { model.showingSetup = false }.buttonStyle(.borderedProminent)
            }
        }
        .padding(18).frame(width: 360, height: 550)
    }

    private var connectionStep: some View {
        VStack(alignment: .leading, spacing: 8) {
            stepTitle("1. Connect ProPresenter", ready: model.setupConnectionReady)
            if model.simulation {
                Text("Demo slides are ready. ProPresenter is optional in the demo.").font(.system(size: 12))
            } else {
                Text(model.connection).font(.system(size: 12)).foregroundStyle(model.connected ? .mint : .secondary)
                HStack {
                    Text("API port").font(.system(size: 12))
                    TextField("Port", text: $model.port).textFieldStyle(.roundedBorder)
                        .accessibilityLabel("ProPresenter API port")
                        .disabled(model.connected || model.connecting || model.operationBlocked)
                    Button(model.connecting ? "Connecting…" : model.connected ? "Connected" : "Connect") { model.connect() }
                        .disabled(model.connected || model.connecting || model.operationBlocked || model.port.isEmpty)
                }
                Text("In ProPresenter → Settings → Network, use the HTTP API Port. The separate TCP/IP port is not used.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    private var timecodeStep: some View {
        VStack(alignment: .leading, spacing: 8) {
            stepTitle("2. Enable timecode", ready: model.setupTimecodeReady)
            if !model.simulation {
                Picker("Timecode source", selection: Binding(get: { model.timecodeSource }, set: model.changeTimecodeSource)) {
                    ForEach(TimecodeSource.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().disabled(model.isArmed || model.operationBlocked)
            }
            if model.usesInternalClock {
                Text("Internal clock ready. No audio input needed. Arm Record or Follow, then use Start Clock to begin.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                Picker("Device", selection: $model.deviceUID) {
                    Text("Select audio input").tag("")
                    if !model.deviceUID.isEmpty && model.selectedDevice == nil {
                        Text("Saved input unavailable").tag(model.deviceUID)
                    }
                    ForEach(model.devices) { Text($0.name).tag($0.uid) }
                }.disabled(model.inputRunning || model.isArmed || model.operationBlocked)
                HStack {
                    Picker("Channel", selection: $model.channel) {
                        ForEach(0..<max(1, model.selectedDevice?.channels ?? 1), id: \.self) { Text("\($0 + 1)").tag($0) }
                    }.disabled(model.inputRunning || model.isArmed || model.operationBlocked)
                    Button { model.refreshDevices() } label: { Image(systemName: "arrow.clockwise") }
                        .help("Refresh audio devices").accessibilityLabel("Refresh audio devices")
                        .disabled(model.inputRunning || model.operationBlocked)
                }
                HStack {
                    Text(model.freewheelLabel ?? (model.inputStarting ? "Waiting for microphone access…" : model.inputRunning ? (model.locked ? "LTC locked" : "Input enabled · waiting for LTC") : "Input is stopped"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(model.isFreewheeling ? Color.yellow : model.inputRunning ? .mint : .orange)
                    Spacer()
                    Button(model.inputStarting ? "Starting…" : model.inputRunning ? "Enabled" : "Start LTC Input") { model.startInput() }
                        .disabled(model.inputRunning || model.selectedDevice == nil || model.operationBlocked)
                }
                Text(model.inputStarting ? "Approve the macOS microphone prompt so ProCue can read this audio input." : "Route Playback’s LTC to this input channel. You can arm before Playback starts; waiting for LTC is normal.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                FreewheelSetting(model: model)
            }
        }
    }

    private func stepTitle(_ title: String, ready: Bool) -> some View {
        Label(title, systemImage: ready ? "checkmark.circle.fill" : "circle")
            .font(.headline).foregroundStyle(ready ? Color.mint : Color.primary)
    }
}
