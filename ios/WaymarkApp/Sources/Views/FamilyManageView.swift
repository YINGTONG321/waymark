import CoreImage.CIFilterBuiltins
import SwiftUI
import WaymarkCore

struct FamilyManageView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var inviteQRString: String?
    @State private var isGeneratingInvite = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            List {
                if appState.myRole.isAdmin {
                    Section("Invite Family Member") {
                        Button {
                            Task { await generateInvite() }
                        } label: {
                            if isGeneratingInvite {
                                ProgressView()
                            } else {
                                Label("Show Invite QR Code", systemImage: "qrcode")
                            }
                        }
                    }
                }

                Section("Family Members (Key Epoch \(appState.currentEpoch))") {
                    ForEach(appState.members) { member in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(member.profile.displayName)
                                    .font(.headline)
                                Text(member.role.displayTitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if appState.myRole == .leader && member.role != .leader {
                                Menu("Manage") {
                                    if member.role == .member {
                                        Button("Promote to Co-Leader") {
                                            Task { try? await appState.setMemberRole(memberID: member.id, role: .coLeader) }
                                        }
                                    } else if member.role == .coLeader {
                                        Button("Demote to Member") {
                                            Task { try? await appState.setMemberRole(memberID: member.id, role: .member) }
                                        }
                                    }
                                    Button("Remove & Rotate Key", role: .destructive) {
                                        Task { try? await appState.rotateFamilyKey(removingMemberID: member.id) }
                                    }
                                }
                                .font(.subheadline)
                            } else if appState.myRole == .coLeader && member.role == .member {
                                Button("Remove", role: .destructive) {
                                    Task { try? await appState.rotateFamilyKey(removingMemberID: member.id) }
                                }
                                .font(.subheadline)
                            }
                        }
                    }
                }

                Section("Encrypted History Retention") {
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

                if let errorText {
                    Section {
                        Text(errorText).foregroundStyle(.red).font(.footnote)
                    }
                }

                Section {
                    Button("Sign Out of This Device", role: .destructive) {
                        appState.signOutLocally()
                        dismiss()
                    }
                }
            }
            .navigationTitle("Family")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: Binding(
                get: { inviteQRString != nil },
                set: { if !$0 { inviteQRString = nil } }
            )) {
                if let qr = inviteQRString {
                    InviteQRCodeSheet(uri: qr)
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
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Text("Scan on the new family member's iPhone")
                    .font(.headline)
                Text("Single-use invite valid for 10 minutes. Transfers the Family Key directly camera-to-camera.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                if let image = makeQRImage(from: uri) {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 240, height: 240)
                        .padding()
                        .background(.white, in: RoundedRectangle(cornerRadius: 16))
                        .shadow(radius: 4)
                }

                Button {
                    UIPasteboard.general.string = uri
                } label: {
                    Label("Copy Invite Link", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)

                Spacer()
            }
            .padding()
            .navigationTitle("Family Invite")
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
