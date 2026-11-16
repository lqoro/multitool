import Foundation
import Testing
@testable import DevTools

struct CoordinateTests {
    private let sf = GeoPoint(latitude: 37.7749, longitude: -122.4194)

    private func parsed(_ text: String) -> GeoPoint? { CoordinateLogic.parse(text) }
    private func expectPoint(_ text: String, _ lat: Double, _ lon: Double, tolerance: Double = 0.0001, sourceLocation: SourceLocation = #_sourceLocation) {
        guard let point = parsed(text) else { Issue.record("could not parse \(text)", sourceLocation: sourceLocation); return }
        #expect(abs(point.latitude - lat) < tolerance && abs(point.longitude - lon) < tolerance, "\(text) -> \(point)", sourceLocation: sourceLocation)
    }

    @Test func validity() {
        #expect(GeoPoint(latitude: 90, longitude: 180).isValid)
        #expect(!GeoPoint(latitude: 90.1, longitude: 0).isValid)
        #expect(!GeoPoint(latitude: 0, longitude: -180.5).isValid)
    }

    // MARK: format

    @Test func formatsDecimalAndLinks() {
        #expect(CoordinateLogic.format(sf, as: .decimal) == "37.774900, -122.419400")
        #expect(CoordinateLogic.format(sf, as: .decimal, places: 2) == "37.77, -122.42")
        #expect(CoordinateLogic.format(sf, as: .geoURI, places: 4) == "geo:37.7749,-122.4194")
        #expect(CoordinateLogic.format(sf, as: .googleMaps, places: 4) == "https://www.google.com/maps?q=37.7749,-122.4194")
        #expect(CoordinateLogic.format(sf, as: .appleMaps, places: 4) == "https://maps.apple.com/?ll=37.7749,-122.4194&q=37.7749,-122.4194")
    }
    @Test func formatsGeoJSONAndWKTWithLongitudeFirst() {
        #expect(CoordinateLogic.format(sf, as: .geoJSON, places: 4) == #"{"type":"Point","coordinates":[-122.4194,37.7749]}"#)
        #expect(CoordinateLogic.format(sf, as: .wkt, places: 4) == "POINT(-122.4194 37.7749)")
    }
    @Test func formatsDMS() {
        #expect(CoordinateLogic.format(GeoPoint(latitude: 37.5, longitude: -122.25), as: .dms, places: 5) == "37°30′0.00″N 122°15′0.00″W")
    }
    @Test func dmsCarriesRoundedSecondsIntoMinutes() {
        let text = CoordinateLogic.format(GeoPoint(latitude: 10.999999999, longitude: 0), as: .dms, places: 5)
        #expect(text.hasPrefix("11°0′0.00″N"))
    }
    @Test func formatsDecimalMinutes() {
        #expect(CoordinateLogic.format(GeoPoint(latitude: 37.5, longitude: -122.25), as: .decimalMinutes, places: 4) == "37°30.00′N 122°15.00′W")
    }
    @Test func negativeZeroIsNotPrinted() {
        #expect(CoordinateLogic.format(GeoPoint(latitude: -0.0000001, longitude: 0), as: .decimal, places: 3) == "0.000, 0.000")
    }
    @Test func zeroPlacesHasNoDecimalPoint() {
        #expect(CoordinateLogic.format(sf, as: .decimal, places: 0) == "38, -122")
    }

    // MARK: parse

    @Test func parsesPlainPairs() {
        expectPoint("37.7749, -122.4194", 37.7749, -122.4194)
        expectPoint("37.7749 -122.4194", 37.7749, -122.4194)
        expectPoint("37.7749;-122.4194", 37.7749, -122.4194)
        expectPoint("  +37.7749,+122.4194\n", 37.7749, 122.4194)
        expectPoint("-33.8688,151.2093", -33.8688, 151.2093)
    }
    @Test func rejectsOutOfRangeAndGarbage() {
        #expect(parsed("91, 0") == nil)
        #expect(parsed("0, 181") == nil)
        #expect(parsed("") == nil)
        #expect(parsed("hello") == nil)
        #expect(parsed("1, 2, 3") == nil)
    }
    @Test func parsesHemisphereForms() {
        expectPoint("37.7749 N, 122.4194 W", 37.7749, -122.4194)
        expectPoint("N 37.7749 W 122.4194", 37.7749, -122.4194)
        expectPoint("33.8688 S 151.2093 E", -33.8688, 151.2093)
        expectPoint("37.7749°N 122.4194°W", 37.7749, -122.4194)
    }
    @Test func parsesDMSAndDecimalMinutes() {
        expectPoint("37°46′29.6″N 122°25′9.8″W", 37.7749, -122.4194, tolerance: 0.001)
        expectPoint("37°46'29.6\"N 122°25'9.8\"W", 37.7749, -122.4194, tolerance: 0.001)
        expectPoint("37 46.494 N, 122 25.164 W", 37.7749, -122.4194, tolerance: 0.001)
    }
    @Test func parsesHemisphereOrderEitherWay() {
        expectPoint("122.4194 W 37.7749 N", 37.7749, -122.4194)
    }
    @Test func rejectsMinutesOver59() {
        #expect(parsed("37°75′N 122°25′W") == nil)
    }
    @Test func parsesMapLinks() {
        expectPoint("https://maps.apple.com/?ll=37.7749,-122.4194&q=Home", 37.7749, -122.4194)
        expectPoint("https://www.google.com/maps?q=37.7749,-122.4194", 37.7749, -122.4194)
        expectPoint("https://www.google.com/maps/@37.7749,-122.4194,15z", 37.7749, -122.4194)
        expectPoint("https://www.google.com/maps/place/X/data=!3d37.7749!4d-122.4194", 37.7749, -122.4194)
        expectPoint("https://www.google.com/maps?q=37.7749%2C-122.4194", 37.7749, -122.4194)
    }
    @Test func parsesGeoURIWithParameters() {
        expectPoint("geo:37.7749,-122.4194", 37.7749, -122.4194)
        expectPoint("geo:37.7749,-122.4194;u=35", 37.7749, -122.4194)
        expectPoint("GEO:37.7749,-122.4194,12", 37.7749, -122.4194)
    }
    @Test func parsesGeoJSON() {
        expectPoint(#"{"type":"Point","coordinates":[-122.4194,37.7749]}"#, 37.7749, -122.4194)
        expectPoint(#"{"type":"Feature","geometry":{"type":"Point","coordinates":[-122.4194,37.7749]},"properties":{}}"#, 37.7749, -122.4194)
        #expect(parsed(#"{"type":"LineString","coordinates":[[1,2],[3,4]]}"#) == nil)
    }
    @Test func parsesWKT() {
        expectPoint("POINT(-122.4194 37.7749)", 37.7749, -122.4194)
        expectPoint("point ( -122.4194   37.7749 )", 37.7749, -122.4194)
    }
    @Test func formatThenParseRoundTrips() {
        for format in CoordinateFormat.allCases {
            let text = CoordinateLogic.format(sf, as: format, places: 6)
            expectPoint(text, sf.latitude, sf.longitude, tolerance: 0.0001)
        }
    }
    @Test func roundTripsSouthernAndEasternPoints() {
        let sydney = GeoPoint(latitude: -33.8688, longitude: 151.2093)
        for format in [CoordinateFormat.decimal, .dms, .decimalMinutes, .geoURI, .geoJSON, .wkt, .googleMaps, .appleMaps] {
            expectPoint(CoordinateLogic.format(sydney, as: format, places: 6), sydney.latitude, sydney.longitude, tolerance: 0.0001)
        }
    }

    // MARK: distance

    @Test func distanceKnownValues() {
        let nyc = GeoPoint(latitude: 40.7128, longitude: -74.0060), london = GeoPoint(latitude: 51.5074, longitude: -0.1278)
        #expect(abs(CoordinateLogic.distance(nyc, london) - 5_570_000) < 15_000)
        #expect(CoordinateLogic.distance(nyc, nyc) == 0)
        #expect(abs(CoordinateLogic.distance(GeoPoint(latitude: 0, longitude: 0), GeoPoint(latitude: 0, longitude: 1)) - 111_195) < 50)
    }
    @Test func distanceIsSymmetricAndHandlesAntipodes() {
        let a = GeoPoint(latitude: 10, longitude: 20), b = GeoPoint(latitude: -10, longitude: -160)
        #expect(abs(CoordinateLogic.distance(a, b) - CoordinateLogic.distance(b, a)) < 1e-6)
        #expect(abs(CoordinateLogic.distance(a, b) - .pi * CoordinateLogic.earthRadiusMeters) < 1)
    }
    @Test func formatDistanceUnits() {
        #expect(CoordinateLogic.formatDistance(250, metric: true) == "250 m")
        #expect(CoordinateLogic.formatDistance(1_500, metric: true) == "1.50 km")
        #expect(CoordinateLogic.formatDistance(100, metric: false) == "328 ft")
        #expect(CoordinateLogic.formatDistance(1_609.344, metric: false) == "1.00 mi")
    }

    // MARK: CSV

    @Test func csvFieldQuoting() {
        #expect(CoordinateLogic.csvField("plain") == "plain")
        #expect(CoordinateLogic.csvField("a,b") == "\"a,b\"")
        #expect(CoordinateLogic.csvField("say \"hi\"") == "\"say \"\"hi\"\"\"")
        #expect(CoordinateLogic.csvField("two\nlines") == "\"two\nlines\"")
    }
    @Test func csvRows() {
        #expect(CoordinateLogic.csvHeader == "input,latitude,longitude,address")
        #expect(CoordinateLogic.csvRow(input: "x", point: sf, address: "1 Main St, SF", places: 3) == "x,37.775,-122.419,\"1 Main St, SF\"")
        #expect(CoordinateLogic.csvRow(input: "nowhere", point: nil, address: "Not found") == "nowhere,,,Not found")
        #expect(CoordinateLogic.csvRow(input: "a", point: nil, address: nil) == "a,,,")
    }
}
