import CoreImage.CIFilterBuiltins
import SelfspaceUI
import SwiftUI
import UniformTypeIdentifiers
import WaymarkCore

struct FamilyManageView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var themeStore: SelfspaceThemeStore
    @Environment(\.selfspaceTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @Namespace private var appearanceNamespace
    @State private var inviteQRString: String?
    @State private var isGeneratingInvite = false
    @State private var showThemeImporter = false
    @State private var showSignOutConfirm = false
    @State private var errorText: String?

    var body: some View {
        let palette = theme.palette(for: colorScheme)
        let linkColor = Color(hex: colorScheme == .dark ? palette.accent : palette.accentSecondary)
        let isDefaultTheme = themeStore.currentTheme.id == SelfspaceTheme.defaultPrussian.id

        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 16, weight: .semibold))
                            Text("Map")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(linkColor)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }

                // Standalone large title (no subtitle)
                Text("Family")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Color(hex: palette.textPrimary))

                // Members + Invite Member
                VStack(alignment: .leading, spacing: 10) {
                    Text("Members")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(hex: palette.textSecondary))
                        .padding(.horizontal, 4)

                    VStack(spacing: 0) {
                        ForEach(Array(appState.members.enumerated()), id: \.element.id) { index, member in
                            HStack(spacing: 12) {
                                Circle()
                                    .fill(palette.pinColor(at: index))
                                    .frame(width: 36, height: 36)
                                    .overlay(
                                        Text(String(member.profile.displayName.prefix(1)).uppercased())
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(.white)
                                    )

                                Text(member.profile.displayName)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Color(hex: palette.textPrimary))

                                Spacer()

                                Text(member.role.displayTitle)
                                    .font(.system(size: 14))
                                    .foregroundStyle(Color(hex: palette.textSecondary))

                                if appState.myRole == .leader && member.role != .leader {
                                    Menu {
                                        if member.role == .member {
                                            Button("Promote to Co-Leader") {
                                                Task { try? await appState.setMemberRole(memberID: member.id, role: .coLeader) }
                                            }
                                        } else if member.role == .coLeader {
                                            Button("Demote to Member") {
                                                Task { try? await appState.setMemberRole(memberID: member.id, role: .member) }
                                            }
                                        }
                                        Button("Remove", role: .destructive) {
                                            Task { try? await appState.rotateFamilyKey(removingMemberID: member.id) }
                                        }
                                    } label: {
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(Color(hex: palette.textSecondary))
                                    }
                                } else if appState.myRole == .coLeader && member.role == .member {
                                    Menu {
                                        Button("Remove", role: .destructive) {
                                            Task { try? await appState.rotateFamilyKey(removingMemberID: member.id) }
                                        }
                                    } label: {
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(Color(hex: palette.textSecondary))
                                    }
                                }
                            }
                            .padding(16)

                            if index < appState.members.count - 1 || appState.myRole.isAdmin {
                                Divider()
                                    .overlay(Color(hex: palette.divider).opacity(0.35))
                                    .padding(.leading, 64)
                            }
                        }

                        if appState.myRole.isAdmin {
                            Button {
                                Task { await generateInvite() }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "person.badge.plus")
                                        .font(.system(size: 17, weight: .semibold))
                                        .foregroundStyle(Color(hex: palette.accent))
                                        .frame(width: 36)
                                    if isGeneratingInvite {
                                        ProgressView()
                                    } else {
                                        Text("Invite Member")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(Color(hex: palette.textPrimary))
                                    }
                                    Spacer()
                                }
                                .padding(16)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: theme.cornerRadius.card, style: .continuous)
                            .fill(Color(hex: palette.surface))
                    )
                }

                // History Retention
                VStack(spacing: 0) {
                    HStack {
                        Text("History Retention")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color(hex: palette.textPrimary))
                        Spacer()
                        if appState.myRole.isAdmin {
                            Menu {
                                ForEach(RetentionPolicy.allCases, id: \.self) { policy in
                                    Button(policy.displayTitle) {
                                        Task { try? await appState.setRetention(policy) }
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(appState.retention.displayTitle)
                                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                                        .foregroundStyle(Color(hex: palette.textSecondary))
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Color(hex: palette.textSecondary))
                                }
                            }
                        } else {
                            Text(appState.retention.displayTitle)
                                .font(.system(size: 13, weight: .medium).monospacedDigit())
                                .foregroundStyle(Color(hex: palette.textSecondary))
                        }
                    }
                    .padding(16)
                }
                .background(
                    RoundedRectangle(cornerRadius: theme.cornerRadius.card, style: .continuous)
                        .fill(Color(hex: palette.surface))
                )

                // Appearance (Light / Dark / System) + Themes (Default vs Import)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Appearance")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(hex: palette.textSecondary))
                        .padding(.horizontal, 4)

                    // Sliding System / Light / Dark switcher
                    HStack(spacing: 4) {
                        ForEach(SelfspaceAppearance.allCases, id: \.self) { mode in
                            let selected = themeStore.appearanceOverride == mode
                            Button {
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                                    themeStore.setAppearance(mode)
                                }
                            } label: {
                                Text(mode.rawValue.capitalized)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(selected ? .white : Color(hex: palette.textSecondary))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background {
                                        if selected {
                                            RoundedRectangle(cornerRadius: theme.cornerRadius.card - 4, style: .continuous)
                                                .fill(Color(hex: palette.accent))
                                                .matchedGeometryEffect(id: "appearancePill", in: appearanceNamespace)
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

                    // Default theme + separate Import Theme row
                    VStack(spacing: 0) {
                        Button {
                            themeStore.resetToDefault()
                        } label: {
                            HStack {
                                Text("Default")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Color(hex: palette.textPrimary))
                                Spacer()
                                if isDefaultTheme {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(Color(hex: palette.accent))
                                }
                            }
                            .padding(16)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Divider()
                            .overlay(Color(hex: palette.divider).opacity(0.35))
                            .padding(.leading, 16)

                        Button {
                            showThemeImporter = true
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "square.and.arrow.down")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Color(hex: palette.accent))
                                Text("Import Theme")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Color(hex: palette.textPrimary))
                                Spacer()
                                if !isDefaultTheme {
                                    Text(themeStore.currentTheme.name)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(Color(hex: palette.textSecondary))
                                }
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Color(hex: palette.textSecondary))
                            }
                            .padding(16)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .background(
                        RoundedRectangle(cornerRadius: theme.cornerRadius.card, style: .continuous)
                            .fill(Color(hex: palette.surface))
                    )
                }

                if let errorText {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(Color(hex: palette.danger))
                        .padding(.horizontal, 4)
                }

                // Sign Out isolated at the bottom with mandatory confirmation alert
                Button {
                    showSignOutConfirm = true
                } label: {
                    Text("Sign Out")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color(hex: palette.danger))
                        .frame(maxWidth: .infinity)
                        .padding(16)
                        .background(
                            RoundedRectangle(cornerRadius: theme.cornerRadius.card, style: .continuous)
                                .fill(Color(hex: palette.surface))
                        )
                }
                .buttonStyle(.plain)
                .padding(.top, 28)
            }
            .padding(.horizontal, theme.density.horizontalPadding)
            .padding(.top, 20)
            .padding(.bottom, 32)
        }
        .background(Color(hex: palette.background).ignoresSafeArea())
        .preferredColorScheme(themeStore.appearanceOverride.colorScheme)
        .alert("Sign Out of Waymark?", isPresented: $showSignOutConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Sign Out", role: .destructive) {
                appState.signOutLocally()
                dismiss()
            }
        } message: {
            Text("This removes your family keys from this iPhone. You will need a new invite QR code or your Recovery Key to sign back in.")
        }
        .fileImporter(
            isPresented: $showThemeImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            do {
                guard let url = try result.get().first else { return }
                try themeStore.importTheme(from: url)
                errorText = nil
            } catch {
                errorText = "Invalid theme file: \(error.localizedDescription)"
            }
        }
        .sheet(isPresented: Binding(
            get: { inviteQRString != nil },
            set: { if !$0 { inviteQRString = nil } }
        )) {
            if let qr = inviteQRString {
                InviteQRCodeSheet(uri: qr, palette: palette)
            }
        }
    }

    private func generateInvite() async {
        errorText = nil
        isGeneratingInvite = true
        defer { isGeneratingInvite = false }
        do {
            inviteQRString = try await appState.createJoinQRString()
        } catch {
            errorText = "Could not create invite: \(error.localizedDescription)"
        }
    }
}

struct InviteQRCodeSheet: View {
    let uri: String
    let palette: SelfspacePalette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                if let image = makeQRImage(from: uri) {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 240, height: 240)
                        .padding()
                        .background(.white, in: RoundedRectangle(cornerRadius: 16))
                        .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
                }

                Button {
                    UIPasteboard.general.string = uri
                } label: {
                    Label("Copy Link", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Spacer()
            }
            .padding()
            .background(Color(hex: palette.background))
            .navigationTitle("Invite Member")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func makeQRImage(from string: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let cgImage = context.createCGImage(output, from: output.extent) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}
