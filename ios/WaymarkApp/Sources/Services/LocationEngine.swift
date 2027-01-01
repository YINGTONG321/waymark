import CoreLocation
import CoreMotion
import Foundation
import UIKit
import WaymarkCore

/// Ultra-low-battery 3-tier location engine:
/// 1. Inside Safe Zone -> CLMonitor hardware geofence only (0% GPS).
/// 2. Outside Safe Zone (stationary/walking) -> Significant Location Changes + Visits.
/// 3. Outside Safe Zone (driving via CMMotionActivityManager) -> sparse 250m road updates with auto-pause.
@MainActor
final class LocationEngine: NSObject, ObservableObject {
    @Published private(set) var currentMode: TrackingMode = .passive
    @Published private(set) var activeSafeZone: MonitoredSafeZone?
    @Published private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined
    @Published private(set) var lastCoordinate: CLLocationCoordinate2D?

    var onLocationReady: ((LocationPayload) -> Void)?

    private let manager = CLLocationManager()
    private let motionManager = CMMotionActivityManager()
    private var monitor: CLMonitor?
    private var monitorInitTask: Task<CLMonitor, Never>?
    private var monitorTask: Task<Void, Never>?
    private var monitoredZones: [MonitoredSafeZone] = []
    private var isDriving = false
    private var lastUploadedAt: Date = .distantPast
    private var batteryObserver: NSObjectProtocol?

    override init() {
        super.init()
        UIDevice.current.isBatteryMonitoringEnabled = true
        manager.delegate = self
        manager.allowsBackgroundLocationUpdates = true
        manager.pausesLocationUpdatesAutomatically = true
        manager.activityType = .other
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 250
        authorizationStatus = manager.authorizationStatus

        batteryObserver = NotificationCenter.default.addObserver(
            forName: UIDevice.batteryStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.publishStatusRefresh(force: true)
            }
        }
    }

    deinit {
        if let batteryObserver {
            NotificationCenter.default.removeObserver(batteryObserver)
        }
    }

    func requestPermissions() {
        manager.requestAlwaysAuthorization()
    }

    func start(zones: [MonitoredSafeZone]) {
        self.monitoredZones = zones
        startMotionDetection()
        Task {
            await configureGeofences(zones)
        }
        applyPowerTier()
    }

    func updateSafeZones(_ zones: [MonitoredSafeZone]) {
        self.monitoredZones = zones
        Task {
            await configureGeofences(zones)
        }
    }

    func stop() {
        monitorTask?.cancel()
        monitorTask = nil
        motionManager.stopActivityUpdates()
        manager.stopUpdatingLocation()
        manager.stopMonitoringSignificantLocationChanges()
        manager.stopMonitoringVisits()
    }

    func requestSingleFreshFix() {
        guard activeSafeZone == nil else { return }
        manager.requestLocation()
    }

    func requestCurrentCoordinate() {
        if let coord = manager.location?.coordinate {
            lastCoordinate = coord
        }
        manager.requestLocation()
    }

    /// Publishes fresh battery % and charging state without waking GPS when inside a Safe Zone.
    func publishStatusRefresh(force: Bool = false) {
        if let zone = activeSafeZone {
            let payload = makePayload(
                lat: zone.lat,
                lon: zone.lon,
                acc: zone.radius,
                spd: 0,
                crs: -1,
                mode: .paused,
                safeZone: SafeZoneSnapshot(name: zone.name, radius: zone.radius)
            )
            emit(payload, force: force)
            return
        }

        if let coord = lastCoordinate ?? manager.location?.coordinate {
            if let zone = SafeZoneRules.containingZone(lat: coord.latitude, lon: coord.longitude, in: monitoredZones) {
                enterSafeZone(zone)
                return
            }
            let payload = makePayload(
                lat: coord.latitude,
                lon: coord.longitude,
                acc: manager.location?.horizontalAccuracy ?? 100,
                spd: max(0, manager.location?.speed ?? 0),
                crs: manager.location?.course ?? -1,
                mode: currentMode,
                safeZone: nil
            )
            emit(payload, force: force)
        }

        if authorizationStatus == .authorizedAlways || authorizationStatus == .authorizedWhenInUse {
            manager.requestLocation()
        }
    }

    private func configureGeofences(_ zones: [MonitoredSafeZone]) async {
        // Skip initializing CLMonitor until there is at least one Safe Zone to monitor (or an existing one to clear).
        if zones.isEmpty && monitorInitTask == nil && monitor == nil {
            return
        }

        let mon: CLMonitor
        if let existing = monitor {
            mon = existing
        } else if let inFlight = monitorInitTask {
            mon = await inFlight.value
        } else {
            // Serialize CLMonitor creation: CoreLocation asserts if two instances share the same name concurrently.
            let task = Task { @MainActor in
                await CLMonitor("WaymarkSafeZones")
            }
            monitorInitTask = task
            mon = await task.value
            monitor = mon
            startListening(to: mon)
        }

        let existingIDs = Set(await mon.identifiers)
        let desiredIDs = Set(zones.map(\.id))

        for stale in existingIDs.subtracting(desiredIDs) {
            await mon.remove(stale)
        }

        for zone in zones {
            let condition = CLMonitor.CircularGeographicCondition(
                center: CLLocationCoordinate2D(latitude: zone.lat, longitude: zone.lon),
                radius: max(SafeZoneRules.minimumRadiusMeters, zone.radius)
            )
            await mon.add(condition, identifier: zone.id)

            // Reconcile immediately: CLMonitor won't emit a new event if already inside the zone.
            if let record = await mon.record(for: zone.id), record.lastEvent.state == .satisfied {
                if activeSafeZone?.id != zone.id {
                    enterSafeZone(zone)
                }
            }
        }

        // Also reconcile against the latest cached coordinate in case CLMonitor hasn't evaluated yet.
        if activeSafeZone == nil, let coord = lastCoordinate ?? manager.location?.coordinate {
            if let zone = SafeZoneRules.containingZone(lat: coord.latitude, lon: coord.longitude, in: zones) {
                enterSafeZone(zone)
            }
        }
    }

    private func startListening(to mon: CLMonitor) {
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            do {
                for try await event in await mon.events {
                    guard let self else { return }
                    self.handleGeofenceEvent(event)
                }
            } catch {
                // CLMonitor stream terminated
            }
        }
    }

    private func handleGeofenceEvent(_ event: CLMonitor.Event) {
        guard let zone = monitoredZones.first(where: { $0.id == event.identifier }) else { return }
        switch event.state {
        case .satisfied:
            enterSafeZone(zone)
        case .unsatisfied:
            if activeSafeZone?.id == zone.id {
                exitSafeZone()
            }
        default:
            break
        }
    }

    private func enterSafeZone(_ zone: MonitoredSafeZone) {
        activeSafeZone = zone
        currentMode = .paused
        applyPowerTier()

        // Send one final encrypted pin anchored to the Safe Zone center, then stop tracking.
        let payload = makePayload(
            lat: zone.lat,
            lon: zone.lon,
            acc: zone.radius,
            spd: 0,
            crs: -1,
            mode: .paused,
            safeZone: SafeZoneSnapshot(name: zone.name, radius: zone.radius)
        )
        emit(payload, force: true)
    }

    private func exitSafeZone() {
        activeSafeZone = nil
        applyPowerTier()
        manager.requestLocation()
    }

    private func startMotionDetection() {
        guard CMMotionActivityManager.isActivityAvailable() else { return }
        motionManager.startActivityUpdates(to: .main) { [weak self] activity in
            guard let self, let activity else { return }
            let drivingNow = activity.automotive && activity.confidence != .low
            if drivingNow != self.isDriving {
                self.isDriving = drivingNow
                self.applyPowerTier()
            }
        }
    }

    private func applyPowerTier() {
        if activeSafeZone != nil {
            currentMode = .paused
            manager.stopUpdatingLocation()
            manager.stopMonitoringSignificantLocationChanges()
            manager.stopMonitoringVisits()
            return
        }

        if isDriving {
            currentMode = .driving
            manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            manager.distanceFilter = 250
            manager.activityType = .automotiveNavigation
            manager.startUpdatingLocation()
            manager.startMonitoringSignificantLocationChanges()
        } else {
            currentMode = .passive
            manager.stopUpdatingLocation()
            manager.startMonitoringSignificantLocationChanges()
            manager.startMonitoringVisits()
        }
    }

    private func makePayload(
        lat: Double,
        lon: Double,
        acc: Double,
        spd: Double,
        crs: Double,
        mode: TrackingMode,
        safeZone: SafeZoneSnapshot?
    ) -> LocationPayload {
        let level = UIDevice.current.batteryLevel
        let bat: Double? = level >= 0 ? Double(level) : nil
        let state = UIDevice.current.batteryState
        let chg: Bool? = state == .unknown ? nil : (state == .charging || state == .full)

        return LocationPayload(
            lat: lat,
            lon: lon,
            acc: acc,
            spd: max(0, spd),
            crs: crs,
            mode: mode,
            safeZone: safeZone,
            bat: bat,
            chg: chg
        )
    }

    private func emit(_ payload: LocationPayload, force: Bool = false) {
        let minInterval: TimeInterval = (currentMode == .driving) ? 20 : 60
        if !force && Date().timeIntervalSince(lastUploadedAt) < minInterval {
            return
        }
        lastUploadedAt = Date()
        onLocationReady?(payload)
    }
}

extension LocationEngine: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorizationStatus = status
            if status == .authorizedAlways || status == .authorizedWhenInUse {
                self.applyPowerTier()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor in
            self.lastCoordinate = loc.coordinate
            // Double-check containment against Safe Zones in case geofence callback was delayed.
            if let zone = SafeZoneRules.containingZone(
                lat: loc.coordinate.latitude,
                lon: loc.coordinate.longitude,
                in: self.monitoredZones
            ) {
                if self.activeSafeZone?.id != zone.id {
                    self.enterSafeZone(zone)
                }
                return
            }

            if self.activeSafeZone != nil {
                self.activeSafeZone = nil
                self.applyPowerTier()
            }

            let payload = self.makePayload(
                lat: loc.coordinate.latitude,
                lon: loc.coordinate.longitude,
                acc: loc.horizontalAccuracy,
                spd: loc.speed,
                crs: loc.course,
                mode: self.currentMode,
                safeZone: nil
            )
            self.emit(payload)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        Task { @MainActor in
            guard self.activeSafeZone == nil else { return }
            let payload = self.makePayload(
                lat: visit.coordinate.latitude,
                lon: visit.coordinate.longitude,
                acc: visit.horizontalAccuracy,
                spd: 0,
                crs: -1,
                mode: .passive,
                safeZone: nil
            )
            self.emit(payload, force: true)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Ignore transient CoreLocation errors; next OS event will retry automatically.
    }
}
