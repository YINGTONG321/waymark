import MapKit
import QuartzCore
import SelfspaceUI
import SwiftUI
import UniformTypeIdentifiers
import WaymarkCore

struct FamilyMapView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var themeStore: SelfspaceThemeStore
    @Environment(\.selfspaceTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var glideController = CameraGlideController()
    @State private var mapHeading: Double = 0
    @State private var cameraDistance: Double = 1200
    @State private var showSafeZones = false
    @State private var showFamilyScreen = false
    @State private var sheetExpanded = false
    @State private var dragTranslation: CGFloat = 0

    var body: some View {
        let palette = theme.palette(for: colorScheme)
        let pinCoords = computeDisplayCoordinates(members: appState.members, cameraDistance: cameraDistance)

        ZStack(alignment: .bottom) {
            // Full-bleed map canvas (no stock Apple controls — custom themed controls replace them)
            Map(position: $cameraPosition) {
                ForEach(appState.allMonitoredZones) { zone in
                    MapCircle(
                        center: CLLocationCoordinate2D(latitude: zone.lat, longitude: zone.lon),
                        radius: zone.radius
                    )
                    .foregroundStyle(Color(hex: zone.isShared ? palette.accent : palette.accentSecondary).opacity(0.16))
                    .stroke(Color(hex: zone.isShared ? palette.accent : palette.accentSecondary).opacity(0.6), lineWidth: 1.5)
                }

                ForEach(Array(appState.members.enumerated()), id: \.element.id) { index, member in
                    if let loc = member.location, let coord = pinCoords[member.id] {
                        Annotation(
                            "",
                            coordinate: coord
                        ) {
                            StitchMemberPinView(
                                member: member,
                                location: loc,
                                pinColor: palette.pinColor(at: index),
                                palette: palette
                            )
                            .onTapGesture {
                                focus(on: member)
                            }
                            .animation(.easeInOut(duration: 0.35), value: coord.latitude)
                            .animation(.easeInOut(duration: 0.35), value: coord.longitude)
                        }
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted))
            .mapControls { }
            .onMapCameraChange(frequency: .continuous) { context in
                glideController.currentCamera = context.camera
                mapHeading = context.camera.heading
                let newDist = context.camera.distance
                // Only update SwiftUI state when zoom changes meaningfully so pin fan-out stays responsive without frame churn.
                if abs(newDist - cameraDistance) / max(cameraDistance, 1) > 0.12 {
                    cameraDistance = newDist
                }
            }
            .onDisappear {
                glideController.stop()
            }
            .ignoresSafeArea()

            // Top-right custom themed controls (replaces Apple's built-in recenter & compass)
            VStack {
                HStack {
                    Spacer()
                    VStack(spacing: 10) {
                        Button {
                            recenterOnUser()
                        } label: {
                            Image(systemName: "location")
                                .font(.system(size: 17, weight: .semibold))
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
                                .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.12), radius: 8, y: 2)
                        }
                        .accessibilityLabel("Center map")

                        if abs(mapHeading) > 1.0 {
                            Button {
                                resetCompassNorth()
                            } label: {
                                Image(systemName: "safari")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(Color(hex: palette.accent))
                                    .rotationEffect(.degrees(-mapHeading))
                                    .frame(width: 40, height: 40)
                                    .background(
                                        SelfspaceSurfaceBackground(
                                            palette: palette,
                                            theme: theme,
                                            cornerRadius: theme.cornerRadius.pill,
                                            useSecondary: true
                                        )
                                    )
                                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.12), radius: 8, y: 2)
                            }
                            .accessibilityLabel("Reset compass north")
                            .transition(.scale.combined(with: .opacity))
                        }
                    }
                }
                .padding(.horizontal, theme.density.horizontalPadding)
                .padding(.top, 12)

                Spacer()
            }

            // Stitch Option B: Peekable & genuinely draggable bottom sheet
            PeekableFamilySheet(
                palette: palette,
                theme: theme,
                isExpanded: $sheetExpanded,
                dragTranslation: $dragTranslation,
                onSelectMember: { member in
                    if sheetExpanded {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                            sheetExpanded = false
                        }
                    }
                    focus(on: member)
                },
                onOpenSafeZones: { showSafeZones = true },
                onOpenFamilyScreen: { showFamilyScreen = true }
            )
        }
        .fullScreenCover(isPresented: $showSafeZones) {
            SafeZonesView()
        }
        .fullScreenCover(isPresented: $showFamilyScreen) {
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

    private func recenterOnUser() {
        if let coord = appState.locationEngine.lastCoordinate {
            glideController.glide(to: coord, targetDistance: 1200) { camera in
                cameraPosition = .camera(camera)
            }
        } else if let me = appState.members.first(where: { $0.id == appState.myMemberID }) {
            focus(on: me)
        } else {
            appState.locationEngine.requestCurrentCoordinate()
        }
    }

    private func resetCompassNorth() {
        guard let cur = glideController.currentCamera else { return }
        let northCamera = MapCamera(
            centerCoordinate: cur.centerCoordinate,
            distance: cur.distance,
            heading: 0,
            pitch: cur.pitch
        )
        withAnimation(.easeInOut(duration: 0.3)) {
            cameraPosition = .camera(northCamera)
        }
    }

    /// Fans out co-located members (including everyone inside the same Safe Zone) symmetrically so pins never stack.
    private func computeDisplayCoordinates(
        members: [DecryptedMember],
        cameraDistance: Double
    ) -> [String: CLLocationCoordinate2D] {
        var result: [String: CLLocationCoordinate2D] = [:]
        var groups: [[DecryptedMember]] = []

        for m in members {
            guard let loc = m.location else { continue }
            if let idx = groups.firstIndex(where: { group in
                guard let first = group.first?.location else { return false }
                if let z1 = first.safeZone?.name, let z2 = loc.safeZone?.name, z1 == z2 {
                    return true
                }
                return SafeZoneRules.distanceMeters(
                    lat1: first.lat, lon1: first.lon,
                    lat2: loc.lat, lon2: loc.lon
                ) < 35.0
            }) {
                groups[idx].append(m)
            } else {
                groups.append([m])
            }
        }

        // Convert visual spacing (~32pt offset) into meters based on current camera distance.
        let spreadMeters = max(18.0, cameraDistance * 0.032)

        for group in groups {
            if group.count == 1, let only = group.first, let loc = only.location {
                result[only.id] = CLLocationCoordinate2D(latitude: loc.lat, longitude: loc.lon)
                continue
            }

            let centerLat = group.compactMap { $0.location?.lat }.reduce(0, +) / Double(group.count)
            let centerLon = group.compactMap { $0.location?.lon }.reduce(0, +) / Double(group.count)
            let metersPerDegLat = 111_320.0
            let metersPerDegLon = max(1.0, 111_320.0 * cos(centerLat * .pi / 180.0))

            for (i, member) in group.enumerated() {
                let angle: Double
                if group.count == 2 {
                    // Two people sit cleanly side-by-side horizontally.
                    angle = (i == 0) ? .pi : 0.0
                } else {
                    // Three or more arrange symmetrically around the Safe Zone center.
                    angle = (2.0 * .pi * Double(i)) / Double(group.count) - (.pi / 2.0)
                }
                let dLat = (sin(angle) * spreadMeters) / metersPerDegLat
                let dLon = (cos(angle) * spreadMeters) / metersPerDegLon
                result[member.id] = CLLocationCoordinate2D(
                    latitude: centerLat + dLat,
                    longitude: centerLon + dLon
                )
            }
        }

        return result
    }
}

/// Stitch Option B bottom sheet: peeked shows members + Safe Zones chip + settings icon;
/// pulling up smoothly expands into the full Family management section right inside the sheet.
private struct PeekableFamilySheet: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var themeStore: SelfspaceThemeStore

    let palette: SelfspacePalette
    let theme: SelfspaceTheme
    @Binding var isExpanded: Bool
    @Binding var dragTranslation: CGFloat
    let onSelectMember: (DecryptedMember) -> Void
    let onOpenSafeZones: () -> Void
    let onOpenFamilyScreen: () -> Void

    @State private var inviteQRString: String?
    @State private var isGeneratingInvite = false
    @State private var showThemeImporter = false
    @State private var errorText: String?

    var body: some View {
        let sheetRadius = theme.cornerRadius.sheet

        VStack(spacing: 0) {
            // Dedicated drag handle + header area
            VStack(spacing: 0) {
                Capsule()
                    .fill(Color(hex: palette.divider))
                    .frame(width: 36, height: 4)
                    .padding(.top, 10)
                    .padding(.bottom, 14)

                HStack(spacing: 10) {
                    Text("Family")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Color(hex: palette.textPrimary))

                    Spacer()

                    Button(action: onOpenSafeZones) {
                        HStack(spacing: 6) {
                            Image(systemName: "shield.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color(hex: palette.accent))
                            Text("Safe Zones")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color(hex: palette.textPrimary))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color(hex: palette.surfaceSecondary), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button(action: onOpenFamilyScreen) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color(hex: palette.textSecondary))
                            .frame(width: 32, height: 32)
                            .background(Color(hex: palette.surfaceSecondary), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Family settings")
                }
                .padding(.horizontal, theme.density.horizontalPadding)
                .padding(.bottom, 16)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                    isExpanded.toggle()
                }
            }

            // Scrollable sheet body
            ScrollView(showsIndicators: false) {
                VStack(spacing: 20) {
                    // Grouped member card (matches Stitch list-two-line)
                    VStack(spacing: 0) {
                        ForEach(Array(appState.members.enumerated()), id: \.element.id) { index, member in
                            Button {
                                onSelectMember(member)
                            } label: {
                                StitchMemberRowView(
                                    member: member,
                                    pinColor: palette.pinColor(at: index),
                                    palette: palette,
                                    theme: theme
                                )
                            }
                            .buttonStyle(.plain)

                            if index < appState.members.count - 1 || (isExpanded && appState.myRole.isAdmin) {
                                Divider()
                                    .overlay(Color(hex: palette.divider).opacity(0.35))
                                    .padding(.leading, 68)
                            }
                        }

                        if isExpanded && appState.myRole.isAdmin {
                            Button {
                                Task { await generateInvite() }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "person.badge.plus")
                                        .font(.system(size: 17, weight: .semibold))
                                        .foregroundStyle(Color(hex: palette.accentSecondary))
                                        .frame(width: 40)
                                    if isGeneratingInvite {
                                        ProgressView()
                                    } else {
                                        Text("Invite Member")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(Color(hex: palette.accentSecondary))
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 15)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: theme.cornerRadius.card, style: .continuous)
                            .fill(Color(hex: palette.surfaceSecondary))
                    )

                    // Expanded Family controls right inside the pull-up sheet
                    if isExpanded {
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
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(Color(hex: palette.textSecondary))
                                        }
                                    }
                                } else {
                                    Text(appState.retention.displayTitle)
                                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                                        .foregroundStyle(Color(hex: palette.textSecondary))
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 15)

                            Divider()
                                .overlay(Color(hex: palette.divider).opacity(0.35))
                                .padding(.leading, 16)

                            Button {
                                showThemeImporter = true
                            } label: {
                                HStack {
                                    Text("Theme")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Color(hex: palette.textPrimary))
                                    Spacer()
                                    Text(themeStore.currentTheme.name)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(Color(hex: palette.textSecondary))
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Color(hex: palette.textSecondary))
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 15)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if themeStore.currentTheme.id != SelfspaceTheme.defaultPrussian.id {
                                Divider()
                                    .overlay(Color(hex: palette.divider).opacity(0.35))
                                    .padding(.leading, 16)
                                Button {
                                    themeStore.resetToDefault()
                                } label: {
                                    HStack {
                                        Text("Reset Theme to Default")
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundStyle(Color(hex: palette.accentSecondary))
                                        Spacer()
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 15)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: theme.cornerRadius.card, style: .continuous)
                                .fill(Color(hex: palette.surfaceSecondary))
                        )

                        if let errorText {
                            Text(errorText)
                                .font(.footnote)
                                .foregroundStyle(Color(hex: palette.danger))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 4)
                        }
                    }
                }
                .padding(.horizontal, theme.density.horizontalPadding)
                .padding(.bottom, 22)
            }
            .scrollDisabled(!isExpanded)
            .frame(maxHeight: isExpanded ? 520 : 210)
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
        .shadow(color: .black.opacity(0.14), radius: 20, y: -4)
        .offset(y: max(-40, min(60, dragTranslation * 0.35)))
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    // Only track predominantly vertical swipes anywhere on the sheet.
                    guard abs(value.translation.height) > abs(value.translation.width) else { return }
                    dragTranslation = value.translation.height
                }
                .onEnded { value in
                    guard abs(value.translation.height) > abs(value.translation.width) else {
                        dragTranslation = 0
                        return
                    }
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        if value.translation.height < -32 || value.predictedEndTranslation.height < -70 {
                            isExpanded = true
                        } else if value.translation.height > 36 || value.predictedEndTranslation.height > 80 {
                            isExpanded = false
                        }
                        dragTranslation = 0
                    }
                }
        )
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

private struct StitchMemberRowView: View {
    let member: DecryptedMember
    let pinColor: Color
    let palette: SelfspacePalette
    let theme: SelfspaceTheme

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(pinColor)
                .frame(width: 40, height: 40)
                .overlay(
                    Text(String(member.profile.displayName.prefix(1)).uppercased())
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color(hex: palette.onAccent))
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(member.profile.displayName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(hex: palette.textPrimary))

                Text(statusLabel)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Color(hex: palette.textSecondary))
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 3) {
                if let bat = member.location?.bat {
                    let chg = member.location?.chg ?? false
                    HStack(spacing: 3) {
                        if chg {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color(hex: palette.success))
                        }
                        Text("\(Int((bat * 100).rounded()))%")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(chg ? Color(hex: palette.success) : Color(hex: palette.textPrimary))
                    }
                }
                if let updated = member.locationUpdatedAt {
                    Text(relativeAge(since: updated))
                        .font(.system(size: 12, weight: .regular).monospacedDigit())
                        .foregroundStyle(Color(hex: palette.textSecondary))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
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
        if sec < 60 { return "now" }
        let min = sec / 60
        if min < 60 { return "\(min)m ago" }
        let hr = min / 60
        if hr < 24 { return "\(hr)h ago" }
        return "\(hr / 24)d ago"
    }
}

private struct StitchMemberPinView: View {
    let member: DecryptedMember
    let location: LocationPayload
    let pinColor: Color
    let palette: SelfspacePalette

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .bottomTrailing) {
                Circle()
                    .fill(pinColor)
                    .frame(width: 44, height: 44)
                    .overlay(Circle().stroke(Color(hex: palette.background), lineWidth: 2))
                    .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
                    .overlay(
                        Text(String(member.profile.displayName.prefix(1)).uppercased())
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color(hex: palette.onAccent))
                    )

                if location.chg == true {
                    Circle()
                        .fill(Color(hex: palette.success))
                        .frame(width: 20, height: 20)
                        .overlay(Circle().stroke(Color(hex: palette.background), lineWidth: 1.5))
                        .overlay(
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color(hex: palette.onAccent))
                        )
                        .offset(x: 3, y: 3)
                }
            }

            Text(member.profile.displayName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color(hex: palette.textPrimary))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color(hex: palette.surfaceSecondary).opacity(0.92), in: Capsule())
                .shadow(color: .black.opacity(0.10), radius: 4, y: 1)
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
