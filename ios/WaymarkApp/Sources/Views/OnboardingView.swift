import SwiftUI
import WaymarkCore

struct OnboardingView: View {
    @EnvironmentObject private var appState: AppState

    enum Mode: String, CaseIterable, Identifiable {
        case join = "Join Family"
        case setup = "Set Up Server"
        case recover = "Recover Leader"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .join
    @State private var displayName = ""
    @State private var uriInput = ""
    @State private var serverURLInput = ""
    @State private var recoveryKeyInput = ""
    @State private var showScanner = false
    @State private var isWorking = false
    @State private var localError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Waymark")
                            .font(.largeTitle.bold())
                        Text("Private, low-battery, end-to-end encrypted family locator.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)

                    Picker("Mode", selection: $mode) {
                        ForEach(Mode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Your Name") {
                    TextField("e.g., Alex", text: $displayName)
                        .textContentType(.givenName)
                }

                switch mode {
                case .join:
                    Section("Family Leader QR Code") {
                        Button {
                            showScanner = true
                        } label: {
                            Label("Scan Family QR Code", systemImage: "qrcode.viewfinder")
                        }
                        TextField("Or paste waymark://join?...", text: $uriInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                case .setup:
                    Section("Self-Hosted Server Setup") {
                        Button {
                            showScanner = true
                        } label: {
                            Label("Scan Server Bootstrap QR", systemImage: "qrcode.viewfinder")
                        }
                        TextField("Paste waymark://bootstrap?...", text: $uriInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                case .recover:
                    Section("Leader Recovery") {
                        TextField("Server URL (https://...)", text: $serverURLInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        TextField("WMK-XXXX-XXXX-...", text: $recoveryKeyInput)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .font(.system(.body, design: .monospaced))
                    }
                }

                if let localError {
                    Section {
                        Text(localError)
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                }

                Section {
                    Button {
                        Task { await submit() }
                    } label: {
                        if isWorking {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                        } else {
                            Text(buttonTitle)
                                .frame(maxWidth: .infinity)
                                .bold()
                        }
                    }
                    .disabled(isWorking || displayName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .navigationTitle("Welcome")
            .sheet(isPresented: $showScanner) {
                NavigationStack {
                    QRScannerView { code in
                        uriInput = code
                        showScanner = false
                    }
                    .ignoresSafeArea()
                    .navigationTitle("Scan QR Code")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { showScanner = false }
                        }
                    }
                }
            }
        }
    }

    private var buttonTitle: String {
        switch mode {
        case .join: return "Join Family"
        case .setup: return "Claim Family Leader"
        case .recover: return "Recover Leadership"
        }
    }

    private func submit() async {
        localError = nil
        isWorking = true
        defer { isWorking = false }
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            switch mode {
            case .join:
                try await appState.joinFamily(joinURI: uriInput, displayName: name)
            case .setup:
                try await appState.bootstrapAsLeader(bootstrapURI: uriInput, displayName: name)
            case .recover:
                try await appState.recoverLeader(
                    serverURLString: serverURLInput,
                    recoveryKeyString: recoveryKeyInput,
                    displayName: name
                )
            }
        } catch {
            localError = "Setup failed: \(error.localizedDescription)"
        }
    }
}
