import SelfspaceUI
import SwiftUI
import WaymarkCore

struct OnboardingView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.selfspaceTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    enum Mode: String, CaseIterable, Identifiable {
        case join = "Join"
        case setup = "New Server"
        case recover = "Recover"
        var id: String { rawValue }
    }

    @Namespace private var modeNamespace
    @State private var mode: Mode = .join
    @State private var displayName = ""
    @State private var uriInput = ""
    @State private var serverURLInput = ""
    @State private var recoveryKeyInput = ""
    @State private var showScanner = false
    @State private var didScanQR = false
    @State private var isWorking = false
    @State private var localError: String?

    var body: some View {
        let palette = theme.palette(for: colorScheme)

        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                // Clean custom segmented mode switcher with smooth sliding active pill
                HStack(spacing: 4) {
                    ForEach(Mode.allCases) { m in
                        let selected = mode == m
                        Button {
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                                mode = m
                                localError = nil
                            }
                        } label: {
                            Text(m.rawValue)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(selected ? Color(hex: palette.onAccent) : Color(hex: palette.textSecondary))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background {
                                    if selected {
                                        RoundedRectangle(cornerRadius: theme.cornerRadius.card - 4, style: .continuous)
                                            .fill(Color(hex: palette.accentSecondary))
                                            .matchedGeometryEffect(id: "activeModePill", in: modeNamespace)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
                .background(
                    RoundedRectangle(cornerRadius: theme.cornerRadius.card, style: .continuous)
                        .fill(Color(hex: palette.surface))
                )

                // Name input card
                VStack(alignment: .leading, spacing: 8) {
                    Text("Name")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(hex: palette.textSecondary))
                        .padding(.horizontal, 4)

                    TextField("Your name", text: $displayName)
                        .textContentType(.givenName)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color(hex: palette.textPrimary))
                        .padding(16)
                        .background(
                            RoundedRectangle(cornerRadius: theme.cornerRadius.card, style: .continuous)
                                .fill(Color(hex: palette.surface))
                        )
                }

                // Mode-specific card
                switch mode {
                case .join:
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Invite")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(hex: palette.textSecondary))
                            .padding(.horizontal, 4)

                        qrCard(
                            palette: palette,
                            scanTitle: "Scan QR Code",
                            scannedTitle: "Invite QR Scanned",
                            pastePlaceholder: "Paste invite link"
                        )
                    }

                case .setup:
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Server")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(hex: palette.textSecondary))
                            .padding(.horizontal, 4)

                        qrCard(
                            palette: palette,
                            scanTitle: "Scan Setup QR",
                            scannedTitle: "Setup QR Scanned",
                            pastePlaceholder: "Paste setup link"
                        )
                    }

                case .recover:
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Recovery")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(hex: palette.textSecondary))
                            .padding(.horizontal, 4)

                        VStack(spacing: 0) {
                            TextField("https://waymark.example.com", text: $serverURLInput)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .font(.system(size: 15))
                                .foregroundStyle(Color(hex: palette.textPrimary))
                                .padding(16)

                            Divider()
                                .overlay(Color(hex: palette.divider).opacity(0.35))
                                .padding(.leading, 16)

                            TextField("WMK-XXXX-XXXX-...", text: $recoveryKeyInput)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .font(.system(size: 14, design: .monospaced))
                                .foregroundStyle(Color(hex: palette.textPrimary))
                                .padding(16)
                        }
                        .background(
                            RoundedRectangle(cornerRadius: theme.cornerRadius.card, style: .continuous)
                                .fill(Color(hex: palette.surface))
                        )
                    }
                }

                if let localError {
                    Text(localError)
                        .font(.footnote)
                        .foregroundStyle(Color(hex: palette.danger))
                        .padding(.horizontal, 4)
                }

                // Primary action pill (crisp solid white label always)
                Button {
                    Task { await submit() }
                } label: {
                    Group {
                        if isWorking {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Text(buttonTitle)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(
                        Color(hex: palette.accent).opacity(canSubmit ? 1.0 : 0.72),
                        in: RoundedRectangle(cornerRadius: theme.cornerRadius.card, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(!canSubmit || isWorking)
                .padding(.top, 8)
            }
            .padding(.horizontal, theme.density.horizontalPadding)
            .padding(.top, 28)
            .padding(.bottom, 32)
        }
        .background(Color(hex: palette.background).ignoresSafeArea())
        .sheet(isPresented: $showScanner) {
            NavigationStack {
                QRScannerView { code in
                    uriInput = code
                    didScanQR = true
                    autoSelectMode(for: code)
                    showScanner = false
                }
                .ignoresSafeArea()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showScanner = false }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func qrCard(
        palette: SelfspacePalette,
        scanTitle: String,
        scannedTitle: String,
        pastePlaceholder: String
    ) -> some View {
        VStack(spacing: 0) {
            if didScanQR && !uriInput.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Color(hex: palette.success))
                    Text(scannedTitle)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color(hex: palette.textPrimary))
                    Spacer()
                }
                .padding(16)

                Divider()
                    .overlay(Color(hex: palette.divider).opacity(0.35))
                    .padding(.leading, 16)

                Button {
                    showScanner = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color(hex: palette.accent))
                        Text("Scan Different QR")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color(hex: palette.textPrimary))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(hex: palette.textSecondary))
                    }
                    .padding(16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    showScanner = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Color(hex: palette.accent))
                        Text(scanTitle)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color(hex: palette.textPrimary))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(hex: palette.textSecondary))
                    }
                    .padding(16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Divider()
                    .overlay(Color(hex: palette.divider).opacity(0.35))
                    .padding(.leading, 16)

                TextField(pastePlaceholder, text: $uriInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 14))
                    .foregroundStyle(Color(hex: palette.textPrimary))
                    .padding(16)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: theme.cornerRadius.card, style: .continuous)
                .fill(Color(hex: palette.surface))
        )
    }

    private func autoSelectMode(for uri: String) {
        let lower = uri.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
            if lower.hasPrefix("waymark://bootstrap") {
                mode = .setup
            } else if lower.hasPrefix("waymark://join") {
                mode = .join
            }
        }
    }

    private var canSubmit: Bool {
        !displayName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var buttonTitle: String {
        switch mode {
        case .join: return "Join Family"
        case .setup: return "Create Family"
        case .recover: return "Recover"
        }
    }

    private func submit() async {
        localError = nil
        isWorking = true
        defer { isWorking = false }
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        autoSelectMode(for: uriInput)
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
