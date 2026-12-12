import Foundation

/// Light from outside at a time of day: none at all at night, so that only the lamps light the place.
struct DayLight: Equatable {
    /// 0 at night … 1 in full day
    var share: Double
    /// Where the sun is (from the plan, a unit vector), while it is up
    var sun: Vec3?
    /// Straight sunlight, the sky through windows and on outside walls, and a soft light everywhere: lux
    var sunLux: Double
    var skyLux: Double
    var fillLux: Double
    var sunRGB: (r: Double, g: Double, b: Double)
    var skyRGB: (r: Double, g: Double, b: Double)
    /// What is behind the model
    var background: DrawingColor

    static func == (a: DayLight, b: DayLight) -> Bool {
        a.share == b.share && a.sun == b.sun && a.sunLux == b.sunLux && a.skyLux == b.skyLux && a.background == b.background
    }

    /// `amount` turns all of it down, 0…1. The sun takes the path of 30° north in spring, east to west by the plan's north.
    static func at(hour: Double, amount: Double = 1, north: Vec2? = nil) -> DayLight {
        let latitude = 30 * Double.pi / 180
        let turn = (hour - 12) * 15 * Double.pi / 180
        let up = cos(latitude) * cos(turn)
        let elevation = asin(min(max(up, -1), 1)) * 180 / .pi
        let t = min(max((elevation + 6) / 36, 0), 1)
        let share = pow(t, 0.6) * min(max(amount, 0), 1)
        var sun: Vec3?
        if elevation > 0.5 {
            let flat = max((1 - up * up).squareRoot(), 1e-6)
            // Compass bearing from the sun's height; before noon it stands in the east
            let northward = min(max(-up * tan(latitude) / flat, -1), 1)
            let eastward = (1 - northward * northward).squareRoot() * (turn <= 0 ? 1 : -1)
            let n = (north ?? Vec2(0, 1)).normalized
            let e = Vec2(n.y, -n.x)
            let x = (n.x * northward + e.x * eastward) * flat
            let y = (n.y * northward + e.y * eastward) * flat
            sun = Vec3(x, y, up)
        }
        let low = max(0, 1 - abs(elevation) / 14)
        let sunKelvin = 5400 - 3000 * low
        func tone(_ k: Double) -> (r: Double, g: Double, b: Double) {
            var s = LightSpec()
            s.kelvin = k
            return s.rgb
        }
        let warm = tone(sunKelvin)
        let sky = tone(5600 - 1300 * low)
        func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
        let glow = low * share
        let back = DrawingColor(mix(mix(0.012, 0.80, share), 0.93, glow * 0.5),
                                mix(mix(0.016, 0.88, share), 0.66, glow * 0.5),
                                mix(mix(0.032, 0.96, share), 0.48, glow * 0.5))
        let strength = min(max(elevation / 12, 0), 1)
        return DayLight(share: share, sun: sun, sunLux: 1500 * share * strength, skyLux: 900 * share, fillLux: 170 * share,
                        sunRGB: warm, skyRGB: sky, background: back)
    }

    /// Times people name, for the buttons
    struct Moment: Identifiable {
        var id: String
        var title: String
        var hour: Double
    }

    static var moments: [Moment] {
        [Moment(id: "dawn", title: tr("Dawn", "الفجر"), hour: 6),
         Moment(id: "morning", title: tr("Morning", "الصباح"), hour: 8.5),
         Moment(id: "noon", title: tr("Noon", "الظهر"), hour: 12),
         Moment(id: "afternoon", title: tr("Afternoon", "العصر"), hour: 15.5),
         Moment(id: "sunset", title: tr("Sunset", "الغروب"), hour: 17.8),
         Moment(id: "night", title: tr("Night", "الليل"), hour: 21)]
    }
}
