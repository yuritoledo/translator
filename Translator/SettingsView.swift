import AppKit
import ServiceManagement
import SwiftUI

@MainActor
enum SettingsWindow {
    private static var window: NSWindow?

    static var isShown: Bool {
        guard let window else { return false }
        let windowIsVisible = window.isVisible
        return windowIsVisible
    }

    static func show() {
        StatusBar.shared.close(restoreFocus: false, clearOriginFocus: true)
        Popup.close(restoreFocus: false, clearOriginFocus: true)

        let settingsWindow = resolvedWindow()
        if !settingsWindow.isVisible {
            settingsWindow.contentViewController = NSHostingController(rootView: SettingsView())
        }

        NSApp.activate(ignoringOtherApps: true)
        settingsWindow.makeKeyAndOrderFront(nil)
    }

    static func close() {
        window?.close()
    }

    private static func resolvedWindow() -> NSWindow {
        if let existingWindow = window {
            return existingWindow
        }

        let createdWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 500),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        createdWindow.title = "Translator Settings"
        createdWindow.isReleasedWhenClosed = false
        createdWindow.center()
        window = createdWindow

        return createdWindow
    }
}

struct SettingsView: View {
    @AppStorage(PopupPosition.defaultsKey) private var position: PopupPosition = .pointer
    @State private var targetLanguages: TargetLanguages
    @State private var supportedLanguages: [Locale.Language] = []
    @State private var isLoadingLanguages = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    private let availabilityChecker: LanguageAvailabilityChecking

    init(
        targetLanguages: TargetLanguages = .shared,
        availabilityChecker: LanguageAvailabilityChecking = SystemLanguageAvailabilityChecker()
    ) {
        _targetLanguages = State(initialValue: targetLanguages)
        self.availabilityChecker = availabilityChecker
    }

    private var addableLanguages: [Locale.Language] {
        let available = targetLanguages.availableLanguagesToAdd(from: supportedLanguages)
        return available
    }

    private var launchAtLoginBinding: Binding<Bool> {
        let binding = Binding(
            get: { launchAtLogin },
            set: { enabled in
                updateLaunchAtLogin(enabled: enabled)
            }
        )
        return binding
    }

    var body: some View {
        Form {
            Section {
                ForEach(Array(targetLanguages.languages.enumerated()), id: \.element) { index, language in
                    TargetLanguageRow(
                        index: index,
                        totalCount: targetLanguages.languages.count,
                        displayName: TargetLanguages.displayName(for: language),
                        canRemove: targetLanguages.canRemove(at: index),
                        onMoveUp: { targetLanguages.moveUp(at: index) },
                        onMoveDown: { targetLanguages.moveDown(at: index) },
                        onRemove: { targetLanguages.remove(at: index) }
                    )
                }

                HStack {
                    if isLoadingLanguages {
                        ProgressView()
                            .controlSize(.small)
                        Text("Loading supported languages…")
                            .foregroundStyle(.secondary)
                    } else {
                        Menu {
                            ForEach(addableLanguages, id: \.self) { language in
                                Button(TargetLanguages.displayName(for: language)) {
                                    targetLanguages.add(language)
                                }
                            }
                        } label: {
                            Label("Add language…", systemImage: "plus")
                        }
                        .disabled(addableLanguages.isEmpty)
                    }
                    Spacer()
                }
            } header: {
                Text("Target Languages")
            } footer: {
                Text(
                    "Selections translate into the highest-priority target language that differs from the detected source language. Keep at least two distinct languages so every Selection has a valid target."
                )
            }

            Section("General") {
                Picker("Selection popup position", selection: $position) {
                    ForEach(PopupPosition.allCases, id: \.self) { popupPosition in
                        Text(popupPosition.label).tag(popupPosition)
                    }
                }
                Text("Selection bounds unavailable? Uses pointer.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Launch at login", isOn: launchAtLoginBinding)

                if let loginError {
                    Text(loginError)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button("Accessibility settings…") {
                    openAccessibilitySettings()
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 500)
        .task {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            let loadedLanguages = await availabilityChecker.supportedLanguages()
            supportedLanguages = loadedLanguages
            isLoadingLanguages = false
        }
    }

    private func updateLaunchAtLogin(enabled: Bool) {
        launchAtLogin = enabled
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            if SMAppService.mainApp.status == .requiresApproval {
                loginError = "Approve Translator in System Settings → General → Login Items."
            } else {
                loginError = nil
            }
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            loginError = error.localizedDescription
        }
    }

    private func openAccessibilitySettings() {
        guard
            let settingsURL = URL(
                string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            )
        else { return }
        NSWorkspace.shared.open(settingsURL)
    }
}

private struct TargetLanguageRow: View {
    let index: Int
    let totalCount: Int
    let displayName: String
    let canRemove: Bool
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text("\(index + 1)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 18, alignment: .trailing)

            Text(displayName)

            if index == 0 {
                Text("Primary")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }

            Spacer()

            Button("Move up", systemImage: "chevron.up", action: onMoveUp)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(index == 0)
                .help("Move up")

            Button("Move down", systemImage: "chevron.down", action: onMoveDown)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(index >= totalCount - 1)
                .help("Move down")

            Button("Remove", systemImage: "minus.circle", action: onRemove)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(!canRemove)
                .help(canRemove ? "Remove target language" : "Keep at least two distinct languages")
        }
    }
}
