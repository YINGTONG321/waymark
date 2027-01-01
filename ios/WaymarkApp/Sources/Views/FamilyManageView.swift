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

    @State private var inviteQRString: String?
    @State private var isGeneratingInvite = false
    @State private var showThemeImporter = false
    @State private var errorText: String?

    var body: some View {
        let palette = theme.palette(for: colorScheme)

        NavigationStack {
            List {
                if appState.myRole.isAdmin {
                    Section {
                        Button {
                            Task { await generateInvite() }
                        } label: {
                            if isGeneratingInvite {
                                ProgressView()
                            } else {
                                Label("Invite Member", systemImage: "qrcode")
                                    .fontWeight(.medium)
                            }
                        }
                    }
                }

                Section("Members") {
                    ForEach(Array(appState.members.enumerated()), id: \.element.id) { index, member in
                        HStack(spacing: 12) {
                            Circle()
                                .fill(palette.pinColor(at: index))
                                .frame(width: 34, height: 34)
                                .overlay(
                                    Text(String(member.profile.displayName.prefix(1)).uppercased())
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(Color(hex: palette.onAccent))
                                )

                            Text(member.profile.displayName)
                                .font(.body.weight(.medium))
                                .foregroundStyle(Color(hex: palette.textPrimary))

                            Spacer()

                            Text(member.role.displayTitle)
                                .font(.subheadline)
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
                                    Image(systemName: "ellipsis.circle")
                                        .foregroundStyle(Color(hex: palette.textSecondary))
                                }
                            } else if appState.myRole == .coLeader && member.role == .member {
                                Button("Remove", role: .destructive) {
                                    Task { try? await appState.rotateFamilyKey(removingMemberID: member.id) }
                                }
                                .font(.subheadline)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                Section("History Retention") {
                    if appState.myRole.isAdmin {
                        Picker("Retention", selection: Binding(
                            get: { appState.retention },
                            set: { newValue in
                                Task { try? await appState.setRetention(newValue) }
                            }
                        )) {
                            ForEach(RetentionPolicy.allCases, id: \.self) { policy in
                                Text(policy.displayTitle).tag(policy)
                            }
                        }
                    } else {
                        LabeledContent("Retention", value: appState.retention.displayTitle)
                    }
                }

                Section("Appearance") {
                    LabeledContent("Theme", value: themeStore.currentTheme.name)

                    Button {
                        showThemeImporter = true
                    } label: {
                        Label("Import Theme", systemImage: "square.and.arrow.down")
                    }

                    if themeStore.currentTheme.id != SelfspaceTheme.defaultPrussian.id {
                        Button("Reset to Default") {
                            themeStore.resetToDefault()
                        }
                    }
                }

                if let errorText {
                    Section {
                        Text(errorText)
                            .foregroundStyle(Color(hex: palette.danger))
                            .font(.footnote)
                    }
                }

                Section {
                    Button("Sign Out", role: .destructive) {
                        appState.signOutLocally()
                        dismiss()
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(hex: palette.background))
            .navigationTitle("Family")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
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

private struct InviteQRCodeSheet: View {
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
