import CoreLocation
import Foundation

/// What the spider dresses for.
enum WeatherMood: String, Equatable {
    case none, rain, storm, snow, hot, cold

    var tag: String? {
        switch self {
        case .none: return nil
        case .rain: return "it's raining out. umbrella's up"
        case .storm: return "storm outside. stay in"
        case .snow: return "snow day!"
        case .hot: return "so hot out. fanning myself"
        case .cold: return "brr, it's cold. scarf on"
        }
    }
}

struct WeatherNow: Equatable {
    var temperatureC: Double
    var feelsLikeC: Double
    var code: Int          // WMO weather code
    var isDay: Bool

    var mood: WeatherMood {
        switch code {
        case 95...99: return .storm
        case 71...77, 85, 86: return .snow
        case 51...67, 80...82: return .rain
        default:
            if feelsLikeC >= 30 { return .hot }
            if feelsLikeC <= 5 { return .cold }
            return .none
        }
    }

    /// "18°" in the user's preferred unit.
    var display: String {
        let useF = Locale.current.measurementSystem == .us
        let v = useF ? temperatureC * 9 / 5 + 32 : temperatureC
        return "\(Int(v.rounded()))°"
    }
}

/// Gets an approximate location (rounded to ~10 km) and current weather from Open-Meteo.
final class WeatherService: NSObject, CLLocationManagerDelegate {
    var onUpdate: ((WeatherNow) -> Void)?
    private let manager = CLLocationManager()
    private var timer: Timer?
    private var lastCoordinate: CLLocationCoordinate2D?

    func start() {
        // Debug: NOTCH_DEBUG_WEATHER=rain|storm|snow|hot|cold fakes the weather, no location or network.
        if let fake = ProcessInfo.processInfo.environment["NOTCH_DEBUG_WEATHER"] {
            let samples: [String: WeatherNow] = [
                "rain": .init(temperatureC: 12, feelsLikeC: 10, code: 63, isDay: true),
                "storm": .init(temperatureC: 18, feelsLikeC: 18, code: 95, isDay: true),
                "snow": .init(temperatureC: -2, feelsLikeC: -6, code: 73, isDay: true),
                "hot": .init(temperatureC: 34, feelsLikeC: 37, code: 0, isDay: true),
                "cold": .init(temperatureC: 1, feelsLikeC: -3, code: 2, isDay: true),
            ]
            if let w = samples[fake] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.onUpdate?(w) }
            }
            return
        }
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.requestWhenInUseAuthorization()   // macOS asks once
        refresh()
        let t = Timer(timeInterval: 20 * 60, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func refresh() {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorized: manager.requestLocation()
        case .notDetermined: break   // waits for the permission answer
        default:
            Log.write("weather: location access off")
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        refresh()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let c = locations.last?.coordinate else { return }
        lastCoordinate = c
        fetch(c)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Log.write("weather: location failed: \(error.localizedDescription)")
        if let c = lastCoordinate { fetch(c) }
    }

    private func fetch(_ c: CLLocationCoordinate2D) {
        // Round to one decimal (~10 km) so the exact location never leaves the Mac.
        let lat = (c.latitude * 10).rounded() / 10
        let lon = (c.longitude * 10).rounded() / 10
        var comps = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        comps.queryItems = [
            URLQueryItem(name: "latitude", value: String(lat)),
            URLQueryItem(name: "longitude", value: String(lon)),
            URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,weather_code,is_day"),
        ]
        guard let url = comps.url else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cur = json["current"] as? [String: Any],
                  let temp = cur["temperature_2m"] as? Double,
                  let feels = cur["apparent_temperature"] as? Double,
                  let code = cur["weather_code"] as? Int else { return }
            let w = WeatherNow(temperatureC: temp, feelsLikeC: feels, code: code, isDay: (cur["is_day"] as? Int) == 1)
            Log.write("weather: \(w.mood.rawValue) code=\(code)")
            DispatchQueue.main.async { self?.onUpdate?(w) }
        }.resume()
    }
}
