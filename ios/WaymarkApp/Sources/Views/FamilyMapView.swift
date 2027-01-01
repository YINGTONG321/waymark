import MapKit
import QuartzCore
import SwiftUI
import WaymarkCore

struct FamilyMapView: View {
    @EnvironmentObject private var appState: AppState

    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var glideController = CameraGlideController()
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
                    glideController.currentCamera = context.camera
                }
                .onDisappear {
                    glideController.stop()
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
        glideController.glide(to: target, targetDistance: 1200) { camera in
            cameraPosition = .camera(camera)
        }
    }
}

/// 60/120Hz CADisplayLink camera controller for one unbroken parabolic glide that can be redirected mid-flight.
@MainActor
private final class CameraGlideController: NSObject {
    var currentCamera: MapCamera?

    private var displayLink: CADisplayLink?
    private var startCamera: MapCamera?
    private var targetCoordinate = CLLocationCoordinate2D()
    private var targetDistance: Double = 1200
    private var arcBoost: Double = 0
    private var duration: CFTimeInterval = 0.7
    private var startTime: CFTimeInterval = 0
    private var onUpdate: ((MapCamera) -> Void)?

    func glide(to target: CLLocationCoordinate2D, targetDistance: Double, onUpdate: @escaping (MapCamera) -> Void) {
        guard let start = currentCamera else {
            onUpdate(MapCamera(centerCoordinate: target, distance: targetDistance))
            return
        }

        let meters = SafeZoneRules.distanceMeters(
            lat1: start.centerCoordinate.latitude,
            lon1: start.centerCoordinate.longitude,
            lat2: target.latitude,
            lon2: target.longitude
        )

        self.startCamera = start
        self.targetCoordinate = target
        self.targetDistance = targetDistance
        self.onUpdate = onUpdate

        if meters > 1500 {
            self.duration = min(max(0.8, meters / 18_000.0), 1.35)
            let desiredPeak = min(max(meters * 1.85, 3000.0), 60_000.0)
            let baseMid = (start.distance + targetDistance) / 2.0
            self.arcBoost = max(0, desiredPeak - baseMid)
        } else {
            self.duration = 0.55
            self.arcBoost = 0
        }

        self.startTime = CACurrentMediaTime()

        if displayLink == nil {
            let link = CADisplayLink(target: self, selector: #selector(step))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func step() {
        guard let start = startCamera, let onUpdate else {
            stop()
            return
        }

        let rawT = (CACurrentMediaTime() - startTime) / duration
        if rawT >= 1.0 {
            onUpdate(MapCamera(centerCoordinate: targetCoordinate, distance: targetDistance))
            stop()
            return
        }

        // Smooth cubic ease-in-out.
        let t = rawT < 0.5
            ? 4.0 * rawT * rawT * rawT
            : 1.0 - pow(-2.0 * rawT + 2.0, 3.0) / 2.0

        let lat = start.centerCoordinate.latitude + (targetCoordinate.latitude - start.centerCoordinate.latitude) * t
        let lon = start.centerCoordinate.longitude + (targetCoordinate.longitude - start.centerCoordinate.longitude) * t

        // Parabolic altitude lift peaking cleanly at t = 0.5 (zero pause, zero seam).
        let linearDist = start.distance + (targetDistance - start.distance) * t
        let arc = 4.0 * t * (1.0 - t) * arcBoost
        let distance = max(200.0, linearDist + arc)

        let next = MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon), distance: distance)
        self.currentCamera = next
        onUpdate(next)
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
