import SwiftUI

struct SettingsView: View {
    @Bindable var settings: Settings
    let history: History
    let stage: Stage
    @State private var size: Double
    @State private var asks = false

    init(settings: Settings, history: History, stage: Stage) {
        (self.settings, self.history, self.stage) = (settings, history, stage)
        _size = State(initialValue: stage.size)
    }

    var body: some View {
        Form {
            Section {
                Toggle(text("login"), isOn: $settings.opensAtLogin)
                Slider(value: $size, in: Layout.sizes) {
                    Text(text("size"))
                } minimumValueLabel: {
                    Image(systemName: "pip").imageScale(.small).accessibilityHidden(true)
                } maximumValueLabel: {
                    Image(systemName: "pip").imageScale(.large).accessibilityHidden(true)
                }
                .onChange(of: size) { if abs(stage.size - size) > 0.5 { stage.setSize(size) } }
            }
            Section { Works(settings: settings) }
            Section {
                Toggle(text("record"), isOn: $settings.records)
                Picker(text("keep-for"), selection: $settings.days) {
                    ForEach(Settings.allDays, id: \.self) { Text(text("days-\($0)")).tag($0) }
                }
                Picker(text("at-most"), selection: $settings.gigabytes) {
                    ForEach(Settings.allGigabytes, id: \.self) { Text(verbatim: "\($0) GB").tag($0) }
                }
                LabeledContent(text("used")) {
                    HStack(spacing: 12) {
                        Text(Int64(history.bytes).formatted(.byteCount(style: .file))).monospacedDigit()
                        Button(text("clear")) { asks = true }.disabled(history.tests.isEmpty)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .confirmationDialog(text("clear-all"), isPresented: $asks) {
            Button(text("delete"), role: .destructive) { history.clear() }
        } message: {
            // It would be taken for all of them.
            if history.tests.contains(where: \.isKept) { Text(text("kept-stay")) }
        }
    }
}

/// Where the `peek` command works: in a terminal, and for agents.
struct Works: View {
    @Bindable var settings: Settings
    @State private var asked = false

    var body: some View {
        Group {
            Toggle(text("type"), isOn: Binding(get: { settings.types }, set: { on in
                asked = true
                Task {
                    await settings.setTypes(on)
                    asked = false
                }
            }))
            .disabled(asked)
            Toggle(text("teach"), isOn: $settings.teaches)
        }
        .alert(settings.trouble?.what ?? "", isPresented: Binding(get: { settings.trouble != nil }, set: { if !$0 { settings.trouble = nil } })) {
        } message: {
            Text(settings.trouble?.why ?? "")
        }
    }
}
