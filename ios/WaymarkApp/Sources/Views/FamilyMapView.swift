import MapKit
import SwiftUI
import WaymarkCore

struct FamilyMapView: View {
    @EnvironmentObject private var appState: AppState

    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var showSafeZones = false
    @State private var showFamilySheet = false

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                Map(position: $cameraPosition) {
                    ForEach(appState.allMonitoredZones) { zone in
                        MapCircle(
                            center: CLLocationCoordinate2D(latitude: zone.lat, longitude: zone.lon),
                            radius: zone.radius
                        )
                        .foregroundStyle((zone.isShared ? Color.blue : Color.teal).opacity(0.12))
                        .stroke((zone.isShared ? Color.blue : Color.teal).opacity(0.55), lineWidth: 1.5)
                    }

                    ForEach(appState.members) { member in
                        if let loc = member.location {
                            Annotation(
                                member.profile.displayName,
                                coordinate: CLLocationCoordinate2D(latitude: loc.lat, longitude: loc.lon)
                            ) {
                                MemberPinView(member: member, location: loc)
                                    .animation(.easeInOut(duration: 0.8), value: loc.lat)
                                    .animation(.easeInOut(duration: 0.8), value: loc.lon)
                            }
                        }
                    }
                }
                .mapControls {
                    MapCompass()
                    MapUserLocationButton()
                }

                // Minimal bottom member strip showing Safe Zone & battery status.
                if !appState.members.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(appState.members) { member in
                                Button {
                                    focus(on: member)
                                } label: {
                                    MemberChipView(member: member)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                    .background(.ultraThinMaterial)
                }
            }
            .navigationTitle("Waymark")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSafeZones = true
                    } label: {
                        Label("Safe Zones", systemImage: "house.and.flag")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showFamilySheet = true
                    } label: {
                        Label("Family", systemImage: "person.2")
                    }
                }
            }
            .sheet(isPresented: $showSafeZones) {
                SafeZonesView()
            }
            .sheet(isPresented: $showFamilySheet) {
                FamilyManageView()
            }
            .sheet(isPresented: Binding(
                get: { appState.pendingRecoveryKeyToSave != nil },
                set: { if !$0 { appState.pendingRecoveryKeyToSave = nil } }
            )) {
                if let key = appState.pendingRecoveryKeyToSave {
                    RecoveryKeySheet(recoveryKey: key) {
                        appState.pendingRecoveryKeyToSave = nil
                    }
                }
            }
        }
    }

    private func focus(on member: DecryptedMember) {
        guard let loc = member.location else { return }
        withAnimation(.easeInOut) {
            cameraPosition = .region(MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: loc.lat, longitude: loc.lon),
                span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
            ))
        }
    }
}

private struct MemberPinView: View {
    let member: DecryptedMember
    let location: LocationPayload

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle()
                    .fill(.blue)
                    .frame(width: 38, height: 38)
                    .shadow(radius: 3)
                Text(String(member.profile.displayName.prefix(1)).uppercased())
                    .font(.headline.bold())
                    .foregroundStyle(.white)
            }

            if let bat = location.bat {
                HStack(spacing: 2) {
                    Image(systemName: batterySymbol(level: bat, charging: location.chg ?? false))
                        .font(.caption2)
                        .foregroundStyle(batteryColor(level: bat, charging: location.chg ?? false))
                    Text("\(Int((bat * 100).rounded()))%")
                        .font(.caption2.monospacedDigit().bold())
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.thinMaterial, in: Capsule())
            }
        }
    }
}

private struct MemberChipView: View {
    let member: DecryptedMember

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(.blue.opacity(0.18))
                .frame(width: 32, height: 32)
                .overlay(
                    Text(String(member.profile.displayName.prefix(1)).uppercased())
                        .font(.subheadline.bold())
                        .foregroundStyle(.blue)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(member.profile.displayName)
                    .font(.subheadline.weight(.semibold))
                Text(statusLine)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let bat = member.location?.bat {
                let chg = member.location?.chg ?? false
                HStack(spacing: 2) {
                    Image(systemName: batterySymbol(level: bat, charging: chg))
                        .foregroundStyle(batteryColor(level: bat, charging: chg))
                    Text("\(Int((bat * 100).rounded()))%")
                        .monospacedDigit()
                }
                .font(.caption2.weight(.medium))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.background, in: RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
    }

    private var statusLine: String {
        if let zone = member.location?.safeZone {
            return "At \(zone.name)"
        }
        if member.location != nil {
            return "Active"
        }
        return "Waiting for location"
    }
}

private struct RecoveryKeySheet: View {
    let recoveryKey: String
    let onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: "key.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.orange)
                Text("Save Your Recovery Key")
                    .font(.title2.bold())
                Text("Waymark is zero-knowledge. If you ever lose your iPhone, this key is the only way to recover Family Leader access.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Text(recoveryKey)
                    .font(.system(.callout, design: .monospaced))
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                    .textSelection(.enabled)

                Button {
                    UIPasteboard.general.string = recoveryKey
                } label: {
                    Label("Copy Recovery Key", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Spacer()

                Button {
                    onDismiss()
                } label: {
                    Text("I've Saved It Safely")
                        .frame(maxWidth: .infinity)
                        .bold()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
            .navigationTitle("Leader Recovery Key")
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
    }
}

private func batterySymbol(level: Double, charging: Bool) -> String {
    if charging { return "battery.100.bolt" }
    switch level {
    case 0.85...: return "battery.100"
    case 0.60...: return "battery.75"
    case 0.35...: return "battery.50"
    case 0.15...: return "battery.25"
    default: return "battery.0"
    }
}

private func batteryColor(level: Double, charging: Bool) -> Color {
    if charging { return .green }
    if level <= 0.20 { return .red }
    return .primary
}
