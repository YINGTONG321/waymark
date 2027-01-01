import MapKit
import SwiftUI
import WaymarkCore

struct FamilyMapView: View {
    @EnvironmentObject private var appState: AppState

    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var focusTarget: CameraFocusTarget?
    @State private var cameraTracker = CameraTracker()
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
                .onMapCameraChange(frequency: .continuous) { context in
                    cameraTracker.current = context.camera
                }
                .mapCameraKeyframeAnimator(trigger: focusTarget) { initialCamera in
                    let target = focusTarget?.coordinate ?? initialCamera.centerCoordinate
                    let start = initialCamera.centerCoordinate
                    let meters = SafeZoneRules.distanceMeters(
                        lat1: start.latitude, lon1: start.longitude,
                        lat2: target.latitude, lon2: target.longitude
                    )
                    let targetDistance = 1200.0
                    let isLongHop = meters > 1500
                    let totalDuration = isLongHop ? min(max(0.85, meters / 18_000.0), 1.35) : 0.65
                    let peakDistance = isLongHop
                        ? min(max(meters * 1.9, 3200.0), 60_000.0)
                        : max(initialCamera.distance, targetDistance)

                    KeyframeTrack(\MapCamera.centerCoordinate.latitude) {
                        CubicKeyframe(target.latitude, duration: totalDuration)
                    }
                    KeyframeTrack(\MapCamera.centerCoordinate.longitude) {
                        CubicKeyframe(target.longitude, duration: totalDuration)
                    }
                    KeyframeTrack(\MapCamera.distance) {
                        if isLongHop {
                            // One continuous parabolic glide: gently rise mid-flight and settle back down.
                            CubicKeyframe(peakDistance, duration: totalDuration * 0.45)
                            CubicKeyframe(targetDistance, duration: totalDuration * 0.55)
                        } else {
                            CubicKeyframe(targetDistance, duration: totalDuration)
                        }
                    }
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
        let target = CLLocationCoordinate2D(latitude: loc.lat, longitude: loc.lon)

        // Snap the base camera to the live in-flight position so mid-flight redirects start seamlessly from here.
        if let live = cameraTracker.current {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                cameraPosition = .camera(live)
            }
        }

        DispatchQueue.main.async {
            focusTarget = CameraFocusTarget(coordinate: target)
        }
    }
}

private final class CameraTracker {
    var current: MapCamera?
}

private struct CameraFocusTarget: Equatable {
    let id = UUID()
    let coordinate: CLLocationCoordinate2D

    static func == (lhs: CameraFocusTarget, rhs: CameraFocusTarget) -> Bool {
        lhs.id == rhs.id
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
        let base: String
        if let zone = member.location?.safeZone {
            base = "At \(zone.name)"
        } else if member.location?.mode == .driving {
            base = "Driving"
        } else if member.location != nil {
            base = "Active"
        } else {
            return "Waiting for location"
        }
        guard let updated = member.locationUpdatedAt else { return base }
        return "\(base) · \(Self.relativeAge(since: updated))"
    }

    private static func relativeAge(since date: Date) -> String {
        let sec = max(0, Int(Date().timeIntervalSince(date)))
        if sec < 60 { return "now" }
        let min = sec / 60
        if min < 60 { return "\(min)m ago" }
        let hr = min / 60
        if hr < 24 { return "\(hr)h ago" }
        return "\(hr / 24)d ago"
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
