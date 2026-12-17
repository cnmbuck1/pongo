# Neon Slapshot

A neon arcade **air hockey** game for iPhone by Cnmbuck Studios, built physics first. You drag your mallet with one finger. A fast flick is a slapshot, a slow push is a soft, placeable return, and where the puck meets your mallet decides where it goes. Matches are first to 7 against a CPU on **Easy, Normal or Hard**.

- iOS app: Swift, UIKit and SceneKit (`App/NeonSlapshot`), bundle ID `com.cnmbuckstudios.neonslapshot`.
- Game engine: the `HockeyCore` Swift package (`Packages/HockeyCore`), deterministic and platform independent, with its own tests.
- Browser playtest build: `Web/` (TypeScript + three.js). `Web/src/engine.ts` is a line-for-line port of `HockeyCore`; keep the two in step.

---

## Playing it

### TestFlight (install on your iPhone without a Mac)
`.github/workflows/testflight.yml` builds a signed release and uploads it to TestFlight on every push to `main`. You can also start it by hand from the **Actions** tab. Until the secrets below exist, the job only prints a warning. One-time setup, with a paid Apple Developer account:

1. **Register the bundle ID** at [developer.apple.com › Identifiers](https://developer.apple.com/account/resources/identifiers/list): **+ › App IDs › App**, description "Neon Slapshot", explicit bundle ID `com.cnmbuckstudios.neonslapshot`.
2. **Create the app record.** In [App Store Connect](https://appstoreconnect.apple.com), go to **Apps › + › New App**. Choose platform iOS, name "Neon Slapshot", and the bundle ID above.
   - If you use a different bundle ID, set a repository variable `BUNDLE_ID` to it. If an old `BUNDLE_ID` variable from Pongo exists, delete or update it.
3. **API key and secrets.** These are the same as for Pongo, so nothing changes if they already exist: `APPLE_TEAM_ID`, `APP_STORE_CONNECT_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID` and `APP_STORE_CONNECT_KEY_P8` (an App Store Connect API key with the **Admin** role, created under **Users and Access › Integrations › App Store Connect API**).
4. **Run** the TestFlight workflow from the Actions tab, or push to `main`. Builds take about 10 minutes, then Apple processes them for 5 to 30 minutes.
5. **Install.** In App Store Connect, open the app's **TestFlight** tab and add yourself to an **Internal Testing** group. The build then shows up in the TestFlight app on your iPhone.

### Browser playtest
```sh
cd Web && npm install && npm run build   # writes Web/dist/index.html, a single self-contained page
```

### Xcode
Open `NeonSlapshot.xcodeproj`, pick the **NeonSlapshot** scheme and an iPhone simulator, and run. To install on your own phone, choose your **Team** under **Signing & Capabilities**.

Launch arguments for screenshots: `-SlapshotAutostart` (straight into a match), `-SlapshotDemo` (CPU vs CPU match), `-SlapshotPractice` (practice).

### Command line
```sh
# Engine tests (any platform with Swift 5.9 or later, including Linux; e.g. docker run swift:6.0-noble)
cd Packages/HockeyCore && swift test

# App build without signing (macOS with Xcode)
xcodebuild -project NeonSlapshot.xcodeproj -scheme NeonSlapshot \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

### Generated files
- `NeonSlapshot.xcodeproj` is generated. After adding or removing app source files, run `python3 Scripts/generate_xcodeproj.py .` from the repo root.
- The app icon, title lettering and launch image (Orb above the title) are drawn with the Cnmbuck brand kit: `cd Web && node tools/render-ios-assets.mjs` (needs Playwright's Chromium).

---

## Project layout

```
Packages/HockeyCore/        Deterministic engine (no UIKit or SceneKit)
  Sources/HockeyCore/
    Vec2, RandomSource      2D maths, seeded RNG (SplitMix64), fixed-step clock
    Physics                 Rink geometry, puck physics, swept mallet/wall/post collisions, goals
    Drivers                 Mallet steering (speed and acceleration limits), player controller
    AI                      Easy/Normal/Hard profiles and the CPU mallet
    GameSimulation          Match flow, faceoffs, scoring, events and stats
  Tests/HockeyCoreTests/    Physics, shot repeatability, rules and simulated difficulty playtests
App/NeonSlapshot/
  App/                      AppDelegate, GameConfig (branding, palette, settings)
  Rendering/                SceneKit rink and goal pockets, mallets, puck, camera, render-loop bridge
  Interface/                Menu, HUD, pause, results, settings
  Audio/                    Synthesized sound effects, haptics
  Resources/                Info.plist, asset catalog (icon, wordmark, Cnmbuck Orb)
Web/                        Browser playtest build
Scripts/generate_xcodeproj.py
```

## Gameplay

- **Physics**: fixed 1/240 s step; puck with air drag, rail restitution, rounded corners, goal posts and recessed goal slots. Mallet hits are swept circle-vs-moving-circle collisions, so fast shots never pass through a mallet, rail or post, and a goal is scored once.
- **Shots**: the mallet's velocity and the contact angle set the puck's direction and speed. A flick produces a slapshot, a slow push a soft return; straight shots and one-rail banks are repeatable.
- **CPU levels**: Easy (long reaction delay, slow sideways, simple positioning), Normal (shorter delay, quicker recovery, reads straight shots), Hard (fast recovery, better positioning, reads some banks). All levels share the same physics and goals as the player. Default Easy; the last choice is remembered.
- **Match**: first to 7, faceoff to the side that conceded, match point calls, results with shots, saves and fastest shot. **Practice** mode has a defence-only goalie.
- **Readability**: flat warm-orange puck with a bright edge and short trail, cyan player mallet, purple CPU mallet, centre faceoff dot, goal mouths recessed into the end walls with a lit outline, a beveled dark cabinet with a thin lit rail, and a high camera (about 10% taper) fitted so the whole table fills any iPhone.
- **HUD**: one score row (YOU · FIRST TO 7 · CPU) with a separate Pause button, and one cue line under it for the level at faceoff, slapshots and match point.
- **Home screen**: NEON SLAPSHOT title, a three-quarter view of the table with a looping bank shot, Difficulty picker, Play vs CPU, Practice and How to Play, and a footer with the sound toggle, studio name with the Orb, and Settings.
