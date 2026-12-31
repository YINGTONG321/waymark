import MapKit
import SwiftUI
import WaymarkCore

struct SafeZonesView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var showAddZone = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Inside a Safe Zone, tracking pauses completely using Apple's hardware geofencing to minimize battery usage.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Shared Family Places (\(appState.sharedPlaces.count)/\(SafeZoneRules.maxSharedPlaces))") {
                    if appState.sharedPlaces.isEmpty {
                        Text("No shared places yet (e.g., Home).")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(appState.sharedPlaces) { place in
                            VStack(alignment: .leading) {
                                Text(place.payload.name).font(.headline)
                                Text("Radius: \(Int(place.payload.radius)) m")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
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

                Section("Personal Safe Zones (\(appState.personalZones.count)/\(SafeZoneRules.maxPersonalZones))") {
                    if appState.personalZones.isEmpty {
                        Text("No personal zones yet (e.g., Work).")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(appState.personalZones) { zone in
                            VStack(alignment: .leading) {
                                Text(zone.name).font(.headline)
                                Text("Radius: \(Int(zone.radius)) m · Stored only on this iPhone")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .onDelete { offsets in
                            for index in offsets {
                                appState.deletePersonalSafeZone(appState.personalZones[index].id)
                            }
                        }
                    }
                }
            }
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
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var isShared = false
    @State private var radius: Double = 150
    @State private var selectedCoordinate = CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278)
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var waitingForCurrentLocation = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Zone Details") {
                    TextField("Name (e.g., Home or Work)", text: $name)
                    if appState.myRole.isAdmin {
                        Toggle("Shared Family Place", isOn: $isShared)
                    }
                    VStack(alignment: .leading) {
                        Text("Radius: \(Int(radius)) meters")
                            .font(.subheadline)
                        Slider(
                            value: $radius,
                            in: SafeZoneRules.minimumRadiusMeters...1000,
                            step: 10
                        )
                        Text("Smaller zones (50–100 m) use finer matching; 150 m+ saves the most battery.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        waitingForCurrentLocation = true
                        appState.locationEngine.requestCurrentCoordinate()
                        if let coord = appState.locationEngine.lastCoordinate {
                            center(on: coord)
                        }
                    } label: {
                        HStack {
                            Label("Use Current Location as Center", systemImage: "location.fill")
                            if waitingForCurrentLocation {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                }

                Section("Tap Map to Place Center") {
                    MapReader { proxy in
                        Map(position: $camera) {
                            MapCircle(center: selectedCoordinate, radius: radius)
                                .foregroundStyle(.blue.opacity(0.18))
                                .stroke(.blue, lineWidth: 2)
                            Marker(name.isEmpty ? "Zone" : name, coordinate: selectedCoordinate)
                        }
                        .frame(height: 260)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .onTapGesture { point in
                            if let coord = proxy.convert(point, from: .local) {
                                selectedCoordinate = coord
                            }
                        }
                    }
                }
            }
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
