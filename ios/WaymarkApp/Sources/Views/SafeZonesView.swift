import MapKit
import SelfspaceUI
import SwiftUI
import WaymarkCore

struct SafeZonesView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.selfspaceTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @State private var addTargetShared: Bool?

    var body: some View {
        let palette = theme.palette(for: colorScheme)
        let linkColor = Color(hex: colorScheme == .dark ? palette.accent : palette.accentSecondary)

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
                        ForEach(Array(appState.sharedPlaces.enumerated()), id: \.element.id) { index, place in
                            let icon = SafeZoneIcon.resolve(place.payload.icon, isShared: true)
                            let rowContent = HStack(spacing: 12) {
                                Image(systemName: icon.symbolName)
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
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Color(hex: palette.textSecondary))
                                }
                            }
                            .padding(16)
                            .contentShape(Rectangle())

                            if appState.myRole.isAdmin {
                                Menu {
                                    Button("Delete", role: .destructive) {
                                        Task { try? await appState.deleteSharedPlace(place.id) }
                                    }
                                } label: {
                                    rowContent
                                }
                                .buttonStyle(.plain)
                            } else {
                                rowContent
                            }

                            if index < appState.sharedPlaces.count - 1 || appState.myRole.isAdmin {
                                Divider()
                                    .overlay(Color(hex: palette.divider).opacity(0.35))
                                    .padding(.leading, 52)
                            }
                        }

                        if appState.myRole.isAdmin {
                            Button {
                                addTargetShared = true
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "plus.circle.fill")
                                        .font(.system(size: 18))
                                        .foregroundStyle(Color(hex: palette.accent))
                                        .frame(width: 24)
                                    Text("Add")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Color(hex: palette.textPrimary))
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

                // Personal Safe Zones
                VStack(alignment: .leading, spacing: 10) {
                    Text("Personal Safe Zones")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(hex: palette.textSecondary))
                        .padding(.horizontal, 4)

                    VStack(spacing: 0) {
                        ForEach(Array(appState.personalZones.enumerated()), id: \.element.id) { index, zone in
                            let icon = SafeZoneIcon.resolve(zone.icon, isShared: false)
                            Menu {
                                Button("Delete", role: .destructive) {
                                    appState.deletePersonalSafeZone(zone.id)
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: icon.symbolName)
                                        .font(.system(size: 16))
                                        .foregroundStyle(linkColor)
                                        .frame(width: 24)
                                    Text(zone.name)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Color(hex: palette.textPrimary))
                                    Spacer()
                                    Text("\(Int(zone.radius)) m")
                                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                                        .foregroundStyle(Color(hex: palette.textSecondary))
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
                                .padding(.leading, 52)
                        }

                        Button {
                            addTargetShared = false
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 18))
                                    .foregroundStyle(Color(hex: palette.accent))
                                    .frame(width: 24)
                                Text("Add")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Color(hex: palette.textPrimary))
                                Spacer()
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
            }
            .padding(.horizontal, theme.density.horizontalPadding)
            .padding(.top, 20)
            .padding(.bottom, 32)
        }
        .background(Color(hex: palette.background).ignoresSafeArea())
        .sheet(isPresented: Binding(
            get: { addTargetShared != nil },
            set: { if !$0 { addTargetShared = nil } }
        )) {
            if let initialShared = addTargetShared {
                AddSafeZoneSheet(initialShared: initialShared)
                    .presentationDragIndicator(.visible)
            }
        }
    }
}

private struct AddSafeZoneSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.selfspaceTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var isShared: Bool
    @State private var selectedIcon: SafeZoneIcon
    @State private var radius: Double = 150
    @State private var selectedCoordinate = CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278)
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var waitingForCurrentLocation = false

    init(initialShared: Bool) {
        _isShared = State(initialValue: initialShared)
        _selectedIcon = State(initialValue: initialShared ? .home : .work)
    }

    var body: some View {
        let palette = theme.palette(for: colorScheme)
        let linkColor = Color(hex: colorScheme == .dark ? palette.accent : palette.accentSecondary)

        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Button("Cancel") { dismiss() }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(linkColor)
                    Spacer()
                    Button {
                        saveZone()
                    } label: {
                        Text("Save")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(
                                Color(hex: palette.accent).opacity(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.55 : 1),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Text("New Safe Zone")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Color(hex: palette.textPrimary))

                // Icon selector (Home, School, Work, Bus Stop)
                HStack(spacing: 10) {
                    ForEach(SafeZoneIcon.allCases) { icon in
                        let selected = selectedIcon == icon
                        Button {
                            selectedIcon = icon
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: icon.symbolName)
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(selected ? .white : Color(hex: palette.textPrimary))
                                Text(icon.title)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(selected ? .white : Color(hex: palette.textSecondary))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(
                                selected ? Color(hex: palette.accent) : Color(hex: palette.surface),
                                in: RoundedRectangle(cornerRadius: theme.cornerRadius.card, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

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
                                .foregroundStyle(Color(hex: palette.textPrimary))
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
                        Marker(name.isEmpty ? selectedIcon.title : name, systemImage: selectedIcon.symbolName, coordinate: selectedCoordinate)
                            .tint(Color(hex: palette.accent))
                    }
                    .mapStyle(.standard(elevation: .flat, emphasis: .muted))
                    .mapControls { }
                    .frame(height: 280)
                    .clipShape(RoundedRectangle(cornerRadius: theme.cornerRadius.card, style: .continuous))
                    .onTapGesture { point in
                        if let coord = proxy.convert(point, from: .local) {
                            selectedCoordinate = coord
                        }
                    }
                }
            }
            .padding(.horizontal, theme.density.horizontalPadding)
            .padding(.top, 20)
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
                    radius: radius,
                    icon: selectedIcon.rawValue
                )
                dismiss()
            }
        } else {
            appState.addPersonalSafeZone(
                name: trimmed,
                lat: selectedCoordinate.latitude,
                lon: selectedCoordinate.longitude,
                radius: radius,
                icon: selectedIcon.rawValue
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
