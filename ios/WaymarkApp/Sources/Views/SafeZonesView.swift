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

        NavigationStack {
            List {
                Section("Shared") {
                    if appState.sharedPlaces.isEmpty {
                        Text("None")
                            .foregroundStyle(Color(hex: palette.textSecondary))
                    } else {
                        ForEach(appState.sharedPlaces) { place in
                            HStack {
                                Text(place.payload.name)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(Color(hex: palette.textPrimary))
                                Spacer()
                                Text("\(Int(place.payload.radius)) m")
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(Color(hex: palette.textSecondary))
                            }
                            .padding(.vertical, 2)
                        }
                        .onDelete { offsets in
                            guard appState.myRole.isAdmin else { return }
                            for index in offsets {
                                let id = appState.sharedPlaces[index].id
                                Task { try? await appState.deleteSharedPlace(id) }
                            }
                        }
                    }
                }

                Section("Personal") {
                    if appState.personalZones.isEmpty {
                        Text("None")
                            .foregroundStyle(Color(hex: palette.textSecondary))
                    } else {
                        ForEach(appState.personalZones) { zone in
                            HStack {
                                Text(zone.name)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(Color(hex: palette.textPrimary))
                                Spacer()
                                Text("\(Int(zone.radius)) m")
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(Color(hex: palette.textSecondary))
                            }
                            .padding(.vertical, 2)
                        }
                        .onDelete { offsets in
                            for index in offsets {
                                appState.deletePersonalSafeZone(appState.personalZones[index].id)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(hex: palette.background))
            .navigationTitle("Safe Zones")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showAddZone = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showAddZone) {
                AddSafeZoneSheet()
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
    @State private var isShared = false
    @State private var radius: Double = 150
    @State private var selectedCoordinate = CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278)
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var waitingForCurrentLocation = false

    var body: some View {
        let palette = theme.palette(for: colorScheme)

        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    if appState.myRole.isAdmin {
                        Toggle("Shared with Family", isOn: $isShared)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Radius")
                            Spacer()
                            Text("\(Int(radius)) m")
                                .monospacedDigit()
                                .foregroundStyle(Color(hex: palette.textSecondary))
                        }
                        Slider(
                            value: $radius,
                            in: SafeZoneRules.minimumRadiusMeters...1000,
                            step: 10
                        )
                    }
                    Button {
                        waitingForCurrentLocation = true
                        appState.locationEngine.requestCurrentCoordinate()
                        if let coord = appState.locationEngine.lastCoordinate {
                            center(on: coord)
                        }
                    } label: {
                        HStack {
                            Label("Use Current Location", systemImage: "location.fill")
                            if waitingForCurrentLocation {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                }

                Section {
                    MapReader { proxy in
                        Map(position: $camera) {
                            MapCircle(center: selectedCoordinate, radius: radius)
                                .foregroundStyle(Color(hex: palette.accent).opacity(0.18))
                                .stroke(Color(hex: palette.accent), lineWidth: 2)
                            Marker(name.isEmpty ? "Zone" : name, coordinate: selectedCoordinate)
                                .tint(Color(hex: palette.accentSecondary))
                        }
                        .mapStyle(.standard(elevation: .flat, emphasis: .muted))
                        .frame(height: 280)
                        .clipShape(RoundedRectangle(cornerRadius: theme.cornerRadius.card, style: .continuous))
                        .onTapGesture { point in
                            if let coord = proxy.convert(point, from: .local) {
                                selectedCoordinate = coord
                            }
                        }
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            .scrollContentBackground(.hidden)
            .background(Color(hex: palette.background))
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
            .navigationTitle("New Safe Zone")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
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
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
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
