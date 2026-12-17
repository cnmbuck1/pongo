import UIKit
import HockeyCore

/// Branding and presentation configuration.
enum GameConfig {
    static let title = "NEON SLAPSHOT"
    static let subtitle = "3D AIR HOCKEY"
    static let fullTitle = "Neon Slapshot"
    static let studio = "CNMBUCK STUDIOS"

    /// The Cnmbuck Orb, flat (from the brand kit, unchanged).
    static let orbAssetName = "CnmbuckOrb"
    /// NEON SLAPSHOT title lettering (brand board in the arena).
    static let wordmarkAssetName = "Wordmark"
}

/// Cnmbuck Studios palette (midnight / charcoal / electric cyan / violet / silver).
enum Palette {
    static let midnight = UIColor(red: 0.020, green: 0.035, blue: 0.090, alpha: 1)
    static let deepBlue = UIColor(red: 0.035, green: 0.070, blue: 0.160, alpha: 1)
    static let charcoal = UIColor(red: 0.075, green: 0.080, blue: 0.095, alpha: 1)
    static let graphite = UIColor(red: 0.050, green: 0.075, blue: 0.135, alpha: 1)
    static let cyan = UIColor(red: 0.000, green: 0.880, blue: 1.000, alpha: 1)
    static let violet = UIColor(red: 0.560, green: 0.400, blue: 1.000, alpha: 1)
    static let orange = UIColor(red: 1.000, green: 0.604, blue: 0.102, alpha: 1)
    static let silver = UIColor(red: 0.780, green: 0.800, blue: 0.840, alpha: 1)
    static let white = UIColor(white: 0.97, alpha: 1)
    static let textDim = UIColor(white: 0.70, alpha: 1)
}

/// Matches are always first to this many goals.
let goalsToWin = 7

/// Persistent user settings. Decoding tolerates missing keys, so adding a
/// setting never resets the others.
struct AppSettings: Codable, Equatable {
    /// CPU level. Starts on Easy; the last choice is remembered.
    var difficulty: AIDifficulty = .easy
    /// How far ahead of the fingertip the mallet sits (m on the rink), so
    /// the finger doesn't hide it.
    var malletOffset: Double = 0.06
    var soundEnabled = true
    var hapticsEnabled = true
    /// Camera shake on goals and hard hits.
    var motionEffects = true
    var tutorialDone = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        difficulty = (try? c.decodeIfPresent(AIDifficulty.self, forKey: .difficulty)) ?? d.difficulty
        malletOffset = (try? c.decodeIfPresent(Double.self, forKey: .malletOffset)) ?? d.malletOffset
        soundEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .soundEnabled)) ?? d.soundEnabled
        hapticsEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .hapticsEnabled)) ?? d.hapticsEnabled
        motionEffects = (try? c.decodeIfPresent(Bool.self, forKey: .motionEffects)) ?? d.motionEffects
        tutorialDone = (try? c.decodeIfPresent(Bool.self, forKey: .tutorialDone)) ?? d.tutorialDone
    }

    private static let key = "neonslapshot.settings.v1"

    static func load() -> AppSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let s = try? JSONDecoder().decode(AppSettings.self, from: data) else { return AppSettings() }
        return s
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}
