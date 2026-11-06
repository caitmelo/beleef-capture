import CoreLocation
import Foundation

/// One location fix fills the street address and keeps the compass heading for north.
final class PlaceStore: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var geocoded = false
    private(set) var headingDegrees: Double?
    var onPlace: ((String, String, CLLocationCoordinate2D) -> Void)?

    func start() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
        manager.startUpdatingHeading()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last, !geocoded else { return }
        geocoded = true
        CLGeocoder().reverseGeocodeLocation(location) { [weak self] marks, _ in
            let mark = marks?.first
            let line1 = [mark?.subThoroughfare, mark?.thoroughfare].compactMap { $0 }.joined(separator: " ")
            let line2 = [mark?.locality, mark?.administrativeArea, mark?.postalCode].compactMap { $0 }.joined(separator: " ")
            let coordinate = location.coordinate
            DispatchQueue.main.async {
                self?.onPlace?(line1, line2, coordinate)
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let value = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        if value >= 0 { headingDegrees = value }
    }
}
