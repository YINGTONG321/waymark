import MapKit
import SelfspaceUI
import SwiftUI
import WaymarkCore

struct SafeZonesView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.selfspaceTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @State private var showAddZone = false

    var body: some View {
        let palette = theme.palette(for: colorScheme)

        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                // Stitch custom navigation row: "< Map" on left, "+ Add" primary pill on right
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
                        .foregroundStyle(Color(hex: palette.accentSecondary))
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        showAddZone = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 13, weight: .bold))
                            Text("Add")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(Color(hex: palette.onAccent))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color(hex: palette.accent), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                // Standalone large title (no subtitle)
                Text("Safe Zones")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Color(hex: palette.textPrimary))

                // Shared Family Places
                VStack(alignment: .leading, spacing: 10) {
                    Text("Shared Family Places")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(hex: palette.textSecondary))
                        .padding(.horizontal, 4)

                    VStack(spacing: 0) {
                        if appState.sharedPlaces.isEmpty {
                            HStack {
                                Text("None")
                                    .font(.system(size: 15))
                                    .foregroundStyle(Color(hex: palette.textSecondary))
                                Spacer()
                            }
                            .padding(16)
                        } else {
                            ForEach(Array(appState.sharedPlaces.enumerated()), id: \.element.id) { index, place in
                                HStack(spacing: 12) {
                                    Image(systemName: "house.fill")
                                        .font(.system(size: 17))
                                        .foregroundStyle(Color(hex: palette.accent))
                                        .frame(width: 24)
                                    Text(place.payload.name)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Color(hex: palette.textPrimary))
                                    Spacer()
                                    Text("\(Int(place.payload.radius)) m")
                                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                                        .foregroundStyle(Color(hex: palette.textSecondary))
                                    if appState.myRole.isAdmin {
                                        Menu {
                                            Button("Delete", role: .destructive) {
                                                Task { try? await appState.deleteSharedPlace(place.id) }
                                            }
                                        } label: {
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(Color(hex: palette.textSecondary))
                                        }
                                    }
                                }
                                .padding(16)

                                if index < appState.sharedPlaces.count - 1 {
                                    Divider()
                                        .overlay(Color(hex: palette.divider).opacity(0.35))
                                        .padding(.leading, 52)
                                }
                            }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: theme.cornerRadius.card, style: .continuous)
                            .fill(Color(hex: palette.surface))
                    )
                }

                // Personal Safe Zones
                VStack(alignment: .leading, spacing: 10) {
                    Text("Personal Safe Zones")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(hex: palette.textSecondary))
                        .padding(.horizontal, 4)

                    VStack(spacing: 0) {
                        if appState.personalZones.isEmpty {
                            HStack {
                                Text("None")
                                    .font(.system(size: 15))
                                    .foregroundStyle(Color(hex: palette.textSecondary))
                                Spacer()
                            }
                            .padding(16)
                        } else {
                            ForEach(Array(appState.personalZones.enumerated()), id: \.element.id) { index, zone in
                                HStack(spacing: 12) {
                                    Image(systemName: "briefcase.fill")
                                        .font(.system(size: 16))
                                        .foregroundStyle(Color(hex: palette.accentSecondary))
                                        .frame(width: 24)
                                    Text(zone.name)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Color(hex: palette.textPrimary))
                                    Spacer()
                                    Text("\(Int(zone.radius)) m")
                                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                                        .foregroundStyle(Color(hex: palette.textSecondary))
                                    Menu {
                                        Button("Delete", role: .destructive) {
                                            appState.deletePersonalSafeZone(zone.id)
                                        }
                                    } label: {
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(Color(hex: palette.textSecondary))
                                    }
                                }
                                .padding(16)

                                if index < appState.personalZones.count - 1 {
                                    Divider()
                                        .overlay(Color(hex: palette.divider).opacity(0.35))
                                        .padding(.leading, 52)
                                }
                            }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: theme.cornerRadius.card, style: .continuous)
                            .fill(Color(hex: palette.surface))
                    )
                }
            }
            .padding(.horizontal, theme.density.horizontalPadding)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .background(Color(hex: palette.background).ignoresSafeArea())
        .sheet(isPresented: $showAddZone) {
            AddSafeZoneSheet()
        }
    }
}

private struct AddSafeZoneSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.selfspaceTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var isShared = false
    @State private var radius: Double = 150
    @State private var selectedCoordinate = CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278)
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var waitingForCurrentLocation = false

    var body: some View {
        let palette = theme.palette(for: colorScheme)

        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Button("Cancel") { dismiss() }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color(hex: palette.accentSecondary))
                    Spacer()
                    Button {
                        saveZone()
                    } label: {
                        Text("Save")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(hex: palette.onAccent))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(
                                Color(hex: palette.accent).opacity(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Text("New Safe Zone")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Color(hex: palette.textPrimary))

                VStack(spacing: 0) {
                    TextField("Name", text: $name)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color(hex: palette.textPrimary))
                        .padding(16)

                    if appState.myRole.isAdmin {
                        Divider().overlay(Color(hex: palette.divider).opacity(0.35)).padding(.leading, 16)
                        Toggle("Shared with Family", isOn: $isShared)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Color(hex: palette.textPrimary))
                            .padding(16)
                    }

                    Divider().overlay(Color(hex: palette.divider).opacity(0.35)).padding(.leading, 16)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Radius")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Color(hex: palette.textPrimary))
                            Spacer()
                            Text("\(Int(radius)) m")
                                .font(.system(size: 13, weight: .medium).monospacedDigit())
                                .foregroundStyle(Color(hex: palette.textSecondary))
                        }
                        Slider(
                            value: $radius,
                            in: SafeZoneRules.minimumRadiusMeters...1000,
                            step: 10
                        )
                    }
                    .padding(16)

                    Divider().overlay(Color(hex: palette.divider).opacity(0.35)).padding(.leading, 16)

                    Button {
                        waitingForCurrentLocation = true
                        appState.locationEngine.requestCurrentCoordinate()
                        if let coord = appState.locationEngine.lastCoordinate {
                            center(on: coord)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "location.fill")
                                .foregroundStyle(Color(hex: palette.accent))
                            Text("Use Current Location")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color(hex: palette.accentSecondary))
                            Spacer()
                            if waitingForCurrentLocation {
                                ProgressView()
                            }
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

                MapReader { proxy in
                    Map(position: $camera) {
                        MapCircle(center: selectedCoordinate, radius: radius)
                            .foregroundStyle(Color(hex: palette.accent).opacity(0.18))
                            .stroke(Color(hex: palette.accent), lineWidth: 2)
                        Marker(name.isEmpty ? "Zone" : name, coordinate: selectedCoordinate)
                            .tint(Color(hex: palette.accentSecondary))
                    }
                    .mapStyle(.standard(elevation: .flat, emphasis: .muted))
                    .mapControls { }
                    .frame(height: 290)
                    .clipShape(RoundedRectangle(cornerRadius: theme.cornerRadius.card, style: .continuous))
                    .onTapGesture { point in
                        if let coord = proxy.convert(point, from: .local) {
                            selectedCoordinate = coord
                        }
                    }
                }
            }
            .padding(.horizontal, theme.density.horizontalPadding)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .background(Color(hex: palette.background).ignoresSafeArea())
        .onAppear {
            if let coord = appState.locationEngine.lastCoordinate {
                center(on: coord)
            }
        }
        .onChange(of: appState.locationEngine.lastCoordinate?.latitude) { _, _ in
            if waitingForCurrentLocation, let coord = appState.locationEngine.lastCoordinate {
                center(on: coord)
                waitingForCurrentLocation = false
            }
        }
    }

    private func saveZone() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if isShared && appState.myRole.isAdmin {
            Task {
                try? await appState.addSharedPlace(
                    name: trimmed,
                    lat: selectedCoordinate.latitude,
                    lon: selectedCoordinate.longitude,
                    radius: radius
                )
                dismiss()
            }
        } else {
            appState.addPersonalSafeZone(
                name: trimmed,
                lat: selectedCoordinate.latitude,
                lon: selectedCoordinate.longitude,
                radius: radius
            )
            dismiss()
        }
    }

    private func center(on coord: CLLocationCoordinate2D) {
        selectedCoordinate = coord
        let spanDelta = max(0.004, (radius * 4.5) / 111_000.0)
        withAnimation(.easeInOut) {
            camera = .region(MKCoordinateRegion(
                center: coord,
                span: MKCoordinateSpan(latitudeDelta: spanDelta, longitudeDelta: spanDelta)
            ))
        }
    }
}
