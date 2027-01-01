import MapKit
import QuartzCore
import SelfspaceUI
import SwiftUI
import WaymarkCore

struct FamilyMapView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.selfspaceTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var glideController = CameraGlideController()
    @State private var showSafeZones = false
    @State private var showFamilySheet = false
    @State private var sheetExpanded = false
    @State private var dragOffset: CGFloat = 0

    var body: some View {
        let palette = theme.palette(for: colorScheme)

        ZStack(alignment: .bottom) {
            // 60% full-bleed map canvas
            Map(position: $cameraPosition) {
                ForEach(appState.allMonitoredZones) { zone in
                    MapCircle(
                        center: CLLocationCoordinate2D(latitude: zone.lat, longitude: zone.lon),
                        radius: zone.radius
                    )
                    .foregroundStyle(Color(hex: zone.isShared ? palette.accent : palette.accentSecondary).opacity(0.14))
                    .stroke(Color(hex: zone.isShared ? palette.accent : palette.accentSecondary).opacity(0.65), lineWidth: 1.5)
                }

                ForEach(Array(appState.members.enumerated()), id: \.element.id) { index, member in
                    if let loc = member.location {
                        Annotation(
                            member.profile.displayName,
                            coordinate: CLLocationCoordinate2D(latitude: loc.lat, longitude: loc.lon)
                        ) {
                            MemberPinView(
                                member: member,
                                location: loc,
                                pinColor: palette.pinColor(at: index),
                                palette: palette
                            )
                            .animation(.easeInOut(duration: 0.7), value: loc.lat)
                            .animation(.easeInOut(duration: 0.7), value: loc.lon)
                        }
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted))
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
            .ignoresSafeArea()

            // Minimal floating top chrome (Option B)
            VStack {
                HStack {
                    Button {
                        showSafeZones = true
                    } label: {
                        Label("Safe Zones", systemImage: "house")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color(hex: palette.textPrimary))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(
                                SelfspaceSurfaceBackground(
                                    palette: palette,
                                    theme: theme,
                                    cornerRadius: theme.cornerRadius.pill,
                                    useSecondary: true
                                )
                            )
                            .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.10), radius: 10, y: 3)
                    }

                    Spacer()

                    Button {
                        showFamilySheet = true
                    } label: {
                        Image(systemName: "person.2")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color(hex: palette.textPrimary))
                            .frame(width: 40, height: 40)
                            .background(
                                SelfspaceSurfaceBackground(
                                    palette: palette,
                                    theme: theme,
                                    cornerRadius: theme.cornerRadius.pill,
                                    useSecondary: true
                                )
                            )
                            .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.10), radius: 10, y: 3)
                    }
                    .accessibilityLabel("Family")
                }
                .padding(.horizontal, theme.density.horizontalPadding)
                .padding(.top, 10)

                Spacer()
            }

            // Option B: Peekable rounded bottom sheet (no subtitles, no middle dots)
            BottomFamilySheet(
                members: appState.members,
                palette: palette,
                theme: theme,
                isExpanded: $sheetExpanded,
                dragOffset: $dragOffset,
                onSelectMember: { member in
                    focus(on: member)
                }
            )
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
                RecoveryKeySheet(recoveryKey: key, palette: palette) {
                    appState.pendingRecoveryKeyToSave = nil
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

private struct BottomFamilySheet: View {
    let members: [DecryptedMember]
    let palette: SelfspacePalette
    let theme: SelfspaceTheme
    @Binding var isExpanded: Bool
    @Binding var dragOffset: CGFloat
    let onSelectMember: (DecryptedMember) -> Void

    var body: some View {
        let visibleMembers = isExpanded ? members : Array(members.prefix(3))
        let sheetRadius = theme.cornerRadius.sheet

        VStack(spacing: 0) {
            // Grabber handle
            Capsule()
                .fill(Color(hex: palette.textSecondary).opacity(0.35))
                .frame(width: 36, height: 4)
                .padding(.top, 10)
                .padding(.bottom, 12)

            // Standing-alone heading (strictly no subtitle)
            HStack {
                Text("Family")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Color(hex: palette.textPrimary))
                Spacer()
                if members.count > 3 {
                    Button {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                            isExpanded.toggle()
                        }
                    } label: {
                        Text(isExpanded ? "Less" : "All")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color(hex: palette.accentSecondary))
                    }
                }
            }
            .padding(.horizontal, theme.density.horizontalPadding)
            .padding(.bottom, 12)

            // Flat grouped member list (no nested boxes, no middle dots)
            VStack(spacing: 0) {
                ForEach(Array(visibleMembers.enumerated()), id: \.element.id) { index, member in
                    Button {
                        onSelectMember(member)
                    } label: {
                        MemberRowView(
                            member: member,
                            pinColor: palette.pinColor(at: index),
                            palette: palette,
                            theme: theme
                        )
                    }
                    .buttonStyle(.plain)

                    if index < visibleMembers.count - 1 {
                        Divider()
                            .overlay(Color(hex: palette.divider).opacity(0.45))
                            .padding(.leading, 64)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: theme.cornerRadius.card, style: .continuous)
                    .fill(Color(hex: palette.surfaceSecondary))
            )
            .padding(.horizontal, theme.density.horizontalPadding)
            .padding(.bottom, 14)
        }
        .background(
            SelfspaceSurfaceBackground(
                palette: palette,
                theme: theme,
                cornerRadius: sheetRadius,
                useSecondary: false
            )
            .ignoresSafeArea(edges: .bottom)
        )
        .shadow(color: .black.opacity(0.12), radius: 18, y: -4)
        .offset(y: max(-24, dragOffset))
        .gesture(
            DragGesture()
                .onChanged { value in
                    dragOffset = value.translation.height * 0.4
                }
                .onEnded { value in
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                        if value.translation.height < -40 {
                            isExpanded = true
                        } else if value.translation.height > 40 {
                            isExpanded = false
                        }
                        dragOffset = 0
                    }
                }
        )
    }
}

private struct MemberRowView: View {
    let member: DecryptedMember
    let pinColor: Color
    let palette: SelfspacePalette
    let theme: SelfspaceTheme

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(pinColor)
                .frame(width: 38, height: 38)
                .overlay(
                    Text(String(member.profile.displayName.prefix(1)).uppercased())
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color(hex: palette.onAccent))
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(member.profile.displayName)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color(hex: palette.textPrimary))

                Text(statusLabel)
                    .font(.footnote)
                    .foregroundStyle(Color(hex: palette.textSecondary))
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                if let bat = member.location?.bat {
                    let chg = member.location?.chg ?? false
                    HStack(spacing: 4) {
                        Image(systemName: batterySymbol(level: bat, charging: chg))
                            .font(.caption)
                            .foregroundStyle(batteryColor(level: bat, charging: chg, palette: palette))
                        Text("\(Int((bat * 100).rounded()))%")
                            .font(.footnote.monospacedDigit().weight(.medium))
                            .foregroundStyle(Color(hex: palette.textPrimary))
                    }
                }
                if let updated = member.locationUpdatedAt {
                    Text(relativeAge(since: updated))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color(hex: palette.textSecondary))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, theme.density.rowVerticalPadding)
        .contentShape(Rectangle())
    }

    private var statusLabel: String {
        if let zone = member.location?.safeZone {
            return "At \(zone.name)"
        }
        if member.location?.mode == .driving {
            return "Driving"
        }
        if member.location != nil {
            return "Active"
        }
        return "Waiting"
    }

    private func relativeAge(since date: Date) -> String {
        let sec = max(0, Int(Date().timeIntervalSince(date)))
        if sec < 60 { return "Now" }
        let min = sec / 60
        if min < 60 { return "\(min)m ago" }
        let hr = min / 60
        if hr < 24 { return "\(hr)h ago" }
        return "\(hr / 24)d ago"
    }
}

private struct MemberPinView: View {
    let member: DecryptedMember
    let location: LocationPayload
    let pinColor: Color
    let palette: SelfspacePalette

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle()
                    .fill(pinColor)
                    .frame(width: 40, height: 40)
                    .overlay(Circle().stroke(Color(hex: palette.background), lineWidth: 2.5))
                    .shadow(color: .black.opacity(0.22), radius: 5, y: 2)
                Text(String(member.profile.displayName.prefix(1)).uppercased())
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color(hex: palette.onAccent))
            }

            if let bat = location.bat {
                let chg = location.chg ?? false
                HStack(spacing: 3) {
                    Image(systemName: batterySymbol(level: bat, charging: chg))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(batteryColor(level: bat, charging: chg, palette: palette))
                    Text("\(Int((bat * 100).rounded()))%")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color(hex: palette.textPrimary))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color(hex: palette.surfaceSecondary).opacity(0.95), in: Capsule())
                .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
            }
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
            let finalCam = MapCamera(centerCoordinate: targetCoordinate, distance: targetDistance)
            self.currentCamera = finalCam
            onUpdate(finalCam)
            stop()
            return
        }

        let t = rawT < 0.5
            ? 4.0 * rawT * rawT * rawT
            : 1.0 - pow(-2.0 * rawT + 2.0, 3.0) / 2.0

        let lat = start.centerCoordinate.latitude + (targetCoordinate.latitude - start.centerCoordinate.latitude) * t
        let lon = start.centerCoordinate.longitude + (targetCoordinate.longitude - start.centerCoordinate.longitude) * t

        let linearDist = start.distance + (targetDistance - start.distance) * t
        let arc = 4.0 * t * (1.0 - t) * arcBoost
        let distance = max(200.0, linearDist + arc)

        let next = MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon), distance: distance)
        self.currentCamera = next
        onUpdate(next)
    }
}

private struct RecoveryKeySheet: View {
    let recoveryKey: String
    let palette: SelfspacePalette
    let onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Image(systemName: "key.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(Color(hex: palette.accent))
                Text("Recovery Key")
                    .font(.title2.bold())
                    .foregroundStyle(Color(hex: palette.textPrimary))

                Text(recoveryKey)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(Color(hex: palette.textPrimary))
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color(hex: palette.surface), in: RoundedRectangle(cornerRadius: 12))
                    .textSelection(.enabled)

                Button {
                    UIPasteboard.general.string = recoveryKey
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Spacer()

                Button {
                    onDismiss()
                } label: {
                    Text("Done")
                        .frame(maxWidth: .infinity)
                        .bold()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
            .background(Color(hex: palette.background))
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

private func batteryColor(level: Double, charging: Bool, palette: SelfspacePalette) -> Color {
    if charging { return Color(hex: palette.success) }
    if level <= 0.20 { return Color(hex: palette.danger) }
    return Color(hex: palette.textSecondary)
}
