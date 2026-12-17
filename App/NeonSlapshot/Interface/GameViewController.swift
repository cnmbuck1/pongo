import UIKit
import SceneKit
import HockeyCore

/// Gameplay screen: 3D rink, finger-drag mallet, scoreboard, pause and results.
final class GameViewController: UIViewController {

    private let mode: GameMode
    private var settings: AppSettings
    private let scnView = SCNView()
    private let host: SimulationHost
    private let demo: Bool

    // HUD: one score row (YOU 3 · FIRST TO 7 · 2 CPU), Pause beside it, and one
    // short cue line under it (faceoff level, slapshots, match point, the tutorial hint).
    private let playerScore = makeLabel("0", size: 26, weight: .black, color: Palette.cyan)
    private let opponentScore = makeLabel("0", size: 26, weight: .black, color: Palette.violet)
    private let playerName = makeLabel("YOU", size: 12, weight: .heavy, color: Palette.cyan, kern: 1)
    private let opponentName = makeLabel("CPU", size: 12, weight: .heavy, color: Palette.violet, kern: 1)
    private let middle = makeLabel("", size: 11, weight: .heavy, color: Palette.textDim, kern: 0.8)
    private let barBG = UIView()
    private let cue = makeLabel("", size: 13, weight: .black, color: Palette.cyan, kern: 1)
    private let callout = makeLabel("", size: 34, weight: .black, kern: 3)
    private let pauseButton = UIButton(type: .system)
    private var overlay: UIView?
    private var tutorialActive: Bool
    private var cueUntil: CFTimeInterval = 0
    private var hintText = ""
    private var bankPending = false
    private var rightSide: UIView?
    private var challenge: Bool { mode == .bankChallenge }
    private var hudTimer: CADisplayLink?

    private weak var activeTouch: UITouch?

    /// `demo` (screenshot automation only) lets a CPU play your side too.
    init(mode: GameMode, settings: AppSettings, demo: Bool = false) {
        self.mode = mode
        self.settings = settings
        self.demo = demo
        var setup = GameSetup()
        setup.mode = mode
        setup.difficulty = settings.difficulty
        setup.goalsToWin = goalsToWin
        setup.seed = UInt64(Date().timeIntervalSince1970)
        let sim = demo
            ? GameSimulation(setup: setup, near: AIMalletController(side: .near, profile: .normal, seed: setup.seed &+ 9))
            : GameSimulation(setup: setup)
        let renderer = GameRenderer(physics: setup.physics)
        renderer.motionEffects = settings.motionEffects
        host = SimulationHost(sim: sim, renderer: renderer)
        tutorialActive = !settings.tutorialDone && !demo && mode != .bankChallenge
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Palette.midnight
        view.isMultipleTouchEnabled = false
        scnView.backgroundColor = Palette.midnight
        scnView.scene = host.renderer.scene
        scnView.pointOfView = host.renderer.cameraNode
        scnView.delegate = host
        scnView.preferredFramesPerSecond = 60
        scnView.antialiasingMode = .multisampling2X
        scnView.isPlaying = true
        scnView.isUserInteractionEnabled = false   // touches handled by this controller
        view.addSubview(scnView)
        buildHUD()
        host.onEvents = { [weak self] events in self?.handle(events) }
        NotificationCenter.default.addObserver(self, selector: #selector(appWillResign), name: .slapshotShouldPause, object: nil)
        refreshHUD()
        showCue(startCue, duration: 1.8, color: Palette.white)
        setHint(tutorialActive ? "Drag anywhere to move your mallet" : "")
        if challenge && !demo { showObjective() }
    }

    private var startCue: String {
        switch mode {
        case .practice: return "PRACTICE · GOALIE ONLY"
        case .bankChallenge: return "SHOT 1 OF \(BankChallenge.shots)"
        case .match: return "\(settings.difficulty.displayName.uppercased()) CPU · FACE OFF"
        }
    }

    /// Bank Shot Challenge: the objective, shown before the first shot.
    private func showObjective() {
        host.isPaused = true
        let start = NeonButton(title: "Start", primary: true)
        start.addTarget(self, action: #selector(objectiveStart), for: .touchUpInside)
        presentOverlay(title: "BANK SHOT", titleColor: Palette.orange,
                       lines: ["Score off either side rail in 3 shots.",
                               "A defender blocks the straight path. Hit a side rail after your last strike, then into the goal. Posts and end walls don't count."],
                       buttons: [start], small: true)
    }

    @objc private func objectiveStart() {
        dismissOverlay()
        host.isPaused = false
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        view.layoutIfNeeded()
        // The game view covers exactly the table: full width (or full height on short
        // screens) between the cue line and the bottom edge, with spare height above it.
        let W = view.bounds.width, H = view.bounds.height
        let top = cue.frame.maxY + 4
        let avail = CGRect(x: 4, y: top, width: W - 8, height: H - top - max(6, view.safeAreaInsets.bottom))
        guard avail.width > 0, avail.height > 0 else { return }
        let aspect = host.renderer.contentAspect()
        var frame = avail
        if avail.width / avail.height < aspect {
            let h = avail.width / aspect
            let slack = avail.height - h
            frame = CGRect(x: avail.minX, y: avail.maxY - h - min(slack * 0.3, H * 0.03), width: avail.width, height: h)
        }
        scnView.frame = frame
        host.renderer.fitCamera(viewSize: frame.size)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        navigationController?.interactivePopGestureRecognizer?.isEnabled = false
        let link = CADisplayLink(target: self, selector: #selector(hudTick))
        link.preferredFramesPerSecond = 20
        link.add(to: .main, forMode: .common)
        hudTimer = link
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        hudTimer?.invalidate()
        hudTimer = nil
        navigationController?.interactivePopGestureRecognizer?.isEnabled = true
    }

    private func pin(_ v: UIView) {
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: view.topAnchor),
            v.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            v.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    // MARK: HUD

    private func buildHUD() {
        for v in [playerScore, opponentScore, playerName, opponentName, middle] {
            v.setContentCompressionResistancePriority(.required, for: .horizontal)
            v.setContentHuggingPriority(.required, for: .horizontal)
        }
        middle.adjustsFontSizeToFitWidth = true
        middle.minimumScaleFactor = 0.7
        let left = UIStackView(arrangedSubviews: [playerName, playerScore])
        let right = UIStackView(arrangedSubviews: [opponentScore, opponentName])
        for st in [left, right] {
            st.axis = .horizontal; st.spacing = 8; st.alignment = .center
            st.translatesAutoresizingMaskIntoConstraints = false
        }

        barBG.translatesAutoresizingMaskIntoConstraints = false
        barBG.backgroundColor = UIColor(red: 0.02, green: 0.04, blue: 0.09, alpha: 0.85)
        barBG.layer.cornerRadius = 16
        barBG.layer.borderWidth = 1
        barBG.layer.borderColor = Palette.cyan.withAlphaComponent(0.25).cgColor
        barBG.isUserInteractionEnabled = false
        view.addSubview(barBG)
        [left, middle, right].forEach { barBG.addSubview($0) }
        rightSide = right

        pauseButton.translatesAutoresizingMaskIntoConstraints = false
        pauseButton.setImage(UIImage(systemName: "pause.fill"), for: .normal)
        pauseButton.tintColor = Palette.white
        pauseButton.backgroundColor = UIColor(white: 1, alpha: 0.1)
        pauseButton.layer.cornerRadius = 22
        pauseButton.layer.borderWidth = 1
        pauseButton.layer.borderColor = UIColor(white: 1, alpha: 0.14).cgColor
        pauseButton.addTarget(self, action: #selector(pauseTapped), for: .touchUpInside)
        pauseButton.accessibilityLabel = "Pause"
        view.addSubview(pauseButton)

        cue.alpha = 0
        cue.adjustsFontSizeToFitWidth = true
        cue.minimumScaleFactor = 0.7
        callout.alpha = 0
        callout.numberOfLines = 2
        callout.adjustsFontSizeToFitWidth = true
        callout.minimumScaleFactor = 0.5
        for l in [cue, callout] {
            l.layer.shadowColor = Palette.cyan.cgColor
            l.layer.shadowRadius = l === cue ? 8 : 12
            l.layer.shadowOpacity = 0.8
            l.layer.shadowOffset = .zero
            l.isUserInteractionEnabled = false
            view.addSubview(l)
        }

        if mode == .practice {
            middle.text = "PRACTICE"
            opponentName.text = "SHOTS"
        } else if challenge {
            middle.text = "BANK SHOT"
            playerName.text = "SHOT"
            right.isHidden = true
        } else {
            middle.text = "FIRST TO \(goalsToWin)"
        }
        if demo { pauseButton.isHidden = true }

        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            pauseButton.topAnchor.constraint(equalTo: g.topAnchor, constant: 10),
            pauseButton.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -10),
            pauseButton.widthAnchor.constraint(equalToConstant: 44),
            pauseButton.heightAnchor.constraint(equalToConstant: 44),
            barBG.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 10),
            barBG.trailingAnchor.constraint(equalTo: pauseButton.leadingAnchor, constant: -10),
            barBG.centerYAnchor.constraint(equalTo: pauseButton.centerYAnchor),
            barBG.heightAnchor.constraint(equalToConstant: 44),
            left.leadingAnchor.constraint(equalTo: barBG.leadingAnchor, constant: 12),
            left.centerYAnchor.constraint(equalTo: barBG.centerYAnchor),
            right.trailingAnchor.constraint(equalTo: barBG.trailingAnchor, constant: -12),
            right.centerYAnchor.constraint(equalTo: barBG.centerYAnchor),
            middle.centerXAnchor.constraint(equalTo: barBG.centerXAnchor),
            middle.centerYAnchor.constraint(equalTo: barBG.centerYAnchor),
            middle.leadingAnchor.constraint(greaterThanOrEqualTo: left.trailingAnchor, constant: 6),
            middle.trailingAnchor.constraint(lessThanOrEqualTo: right.leadingAnchor, constant: -6),
            cue.topAnchor.constraint(equalTo: barBG.bottomAnchor, constant: 6),
            cue.heightAnchor.constraint(equalToConstant: 20),
            cue.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 16),
            cue.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -16),
            callout.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            callout.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            callout.leadingAnchor.constraint(greaterThanOrEqualTo: g.leadingAnchor, constant: 16),
            callout.trailingAnchor.constraint(lessThanOrEqualTo: g.trailingAnchor, constant: -16)
        ])
    }

    private func refreshHUD() {
        let (near, far, shots, shot) = host.withSim { ($0.score(.near), $0.score(.far), $0.stats.shots, $0.challengeShot) }
        playerScore.text = challenge ? "\(shot)/\(BankChallenge.shots)" : "\(near)"
        opponentScore.text = mode == .practice ? "\(shots)" : "\(far)"
    }

    @objc private func hudTick() {
        if cueUntil > 0, CACurrentMediaTime() > cueUntil {
            cueUntil = 0
            UIView.animate(withDuration: 0.2, animations: { self.cue.alpha = 0 }, completion: { _ in
                if self.cueUntil == 0 { self.setHint(self.hintText) }
            })
        }
    }

    /// A brief cue on the line under the scoreboard, clear of the rink.
    private func showCue(_ text: String, duration: CFTimeInterval = 0.9, color: UIColor = Palette.cyan) {
        cue.layer.removeAllAnimations()
        cue.text = text
        cue.textColor = color
        cue.layer.shadowColor = color.cgColor
        cue.alpha = 1
        cueUntil = CACurrentMediaTime() + duration
    }

    /// The tutorial hint shares the cue line; timed cues take priority.
    private func setHint(_ text: String) {
        hintText = text
        guard cueUntil == 0 else { return }
        cue.layer.removeAllAnimations()
        cue.text = text
        cue.textColor = Palette.cyan
        cue.layer.shadowColor = Palette.cyan.cgColor
        guard !text.isEmpty else { cue.alpha = 0; return }
        cue.alpha = 1
        UIView.animate(withDuration: 0.55, delay: 0, options: [.autoreverse, .repeat, .allowUserInteraction, .curveEaseInOut]) {
            self.cue.alpha = 0.45
        }
    }

    private func flash(_ text: String, color: UIColor = Palette.white) {
        callout.text = text
        callout.textColor = color
        callout.layer.shadowColor = color.cgColor
        callout.layer.removeAllAnimations()
        callout.alpha = 0
        callout.transform = CGAffineTransform(scaleX: 0.85, y: 0.85)
        UIView.animate(withDuration: 0.18, animations: {
            self.callout.alpha = 1
            self.callout.transform = .identity
        }, completion: { _ in
            UIView.animate(withDuration: 0.4, delay: 0.7, options: [], animations: { self.callout.alpha = 0 })
        })
    }

    // MARK: Events → audio / haptics / HUD

    private func handle(_ events: [GameEvent]) {
        let maxSpeed = host.withSim { $0.setup.physics.maxPuckSpeed }
        for e in events {
            switch e {
            case let .malletHit(side, speed, _):
                let k = min(1, speed / maxSpeed)
                let slapshot = k > 0.85
                SoundManager.shared.play(slapshot ? .slapshot : .mallet, strength: k)
                if side == .near && !demo {
                    HapticManager.shared.malletContact(power: k)
                    if slapshot { showCue(String(format: "SLAPSHOT · %.0f KM/H", speed * 3.6)) }
                    if tutorialActive {
                        tutorialActive = false
                        setHint("")
                        var saved = AppSettings.load()
                        saved.tutorialDone = true
                        saved.save()
                        settings.tutorialDone = true
                    }
                }
            case let .wallHit(impact, _):
                SoundManager.shared.play(.wall, strength: min(1, impact / 4))
            case let .ouch(side, _):
                guard !demo else { break }
                SoundManager.shared.play(.ouch)
                showCue(side == .near ? "OUCH! · SLOWED" : "CPU OUCH!", duration: 0.8, color: Self.ouchPink)
                if side == .near { HapticManager.shared.ouch() }
            case .ouchEnded:
                break
            case .bankGoal:
                bankPending = true
                if !demo { SoundManager.shared.play(.bank) }
            case let .challengeShot(n):
                showCue("SHOT \(n) OF \(BankChallenge.shots)", duration: 1.3, color: Palette.white)
            case let .challengeMiss(direct):
                showCue(direct ? "HIT A SIDE RAIL FIRST" : "NO GOAL", duration: 1.4, color: direct ? Palette.orange : Palette.textDim)
            case let .challengeEnded(cleared, shot):
                DispatchQueue.main.asyncAfter(deadline: .now() + (cleared ? 0.4 : 0)) { self.showChallengeResult(cleared: cleared, shot: shot) }
            case let .goal(scorer):
                let mine = scorer == .near
                SoundManager.shared.play(mine ? .goal : .conceded)
                if !demo { HapticManager.shared.goal(scored: mine) }
                let bank = bankPending
                bankPending = false
                switch mode {
                case .bankChallenge:
                    let shot = host.withSim { $0.challengeShot }
                    if mine && bank { flash("BANK GOAL!\nSHOT \(shot) OF \(BankChallenge.shots)", color: Palette.orange) }
                case .practice:
                    flash(mine ? (bank ? "BANK GOAL!" : "GOAL!") : "CLEARED", color: mine ? (bank ? Palette.orange : Palette.cyan) : Palette.violet)
                case .match:
                    flash(bank ? (mine ? "BANK GOAL!" : "CPU BANK GOAL") : (mine ? "GOAL!" : "CPU SCORES"),
                          color: bank ? Palette.orange : (mine ? Palette.cyan : Palette.violet))
                }
            case let .faceoff(receiver):
                guard mode == .match else { break }
                let (n, c) = host.withSim { ($0.score(.near), $0.score(.far)) }
                if n == goalsToWin - 1 && c == goalsToWin - 1 {
                    showCue("NEXT GOAL WINS", duration: 1.5, color: Palette.orange)
                } else if n == goalsToWin - 1 || c == goalsToWin - 1 {
                    showCue("MATCH POINT", duration: 1.5, color: n == goalsToWin - 1 ? Palette.cyan : Palette.violet)
                } else if receiver == .near {
                    showCue("YOUR PUCK", duration: 1.2, color: Palette.white)
                }
            case let .matchWon(by):
                SoundManager.shared.play(by == .near ? .victory : .defeat)
                if demo {
                    host.withSim { $0.restartMatch() }
                } else {
                    showResults()
                }
            case .phaseChanged:
                break
            }
        }
        refreshHUD()
    }

    static let ouchPink = UIColor(red: 1, green: 0.35, blue: 0.48, alpha: 1)

    private func showChallengeResult(cleared: Bool, shot: Int) {
        guard overlay == nil else { return }
        SoundManager.shared.play(cleared ? .victory : .defeat)
        let retry = NeonButton(title: "Retry", primary: true)
        retry.addTarget(self, action: #selector(restartTapped), for: .touchUpInside)
        let menu = NeonButton(title: "Main Menu")
        menu.addTarget(self, action: #selector(menuTapped), for: .touchUpInside)
        let tip = cleared
            ? (shot > 1 ? "Retry for a first-shot clear, or try the other rail." : "First-shot clear! Try it off the other rail.")
            : "Aim at the side rail so the puck comes off it toward the goal, past the defender."
        presentOverlay(title: cleared ? "CLEARED!" : "NO BANK", titleColor: cleared ? Palette.orange : Palette.violet,
                       lines: [cleared ? "Bank goal on shot \(shot) of \(BankChallenge.shots)" : "No bank in \(BankChallenge.shots) shots", tip],
                       buttons: [retry, menu], small: true)
    }

    // MARK: Touch input: drag anywhere, the mallet follows the finger

    private func input(for touch: UITouch) {
        let p = touch.location(in: scnView)
        guard let point = host.renderer.rinkPoint(screen: p, viewSize: scnView.bounds.size) else { return }
        // Sit the mallet a little ahead of the fingertip so the finger never hides it.
        let target = Vec2(point.x, point.y - settings.malletOffset)
        host.withSim { $0.player?.fingerTarget = target }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard overlay == nil, !demo, activeTouch == nil, let t = touches.first else { return }
        activeTouch = t
        input(for: t)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = activeTouch, touches.contains(t), overlay == nil else { return }
        // Coalesced touches track fast flicks at the display's full touch rate.
        if let coalesced = event?.coalescedTouches(for: t), let last = coalesced.last {
            input(for: last)
        } else {
            input(for: t)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = activeTouch, touches.contains(t) else { return }
        activeTouch = nil
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = activeTouch, touches.contains(t) else { return }
        activeTouch = nil
    }

    // MARK: Pause / results

    @objc private func appWillResign() {
        if overlay == nil, !demo, host.withSim({ $0.phase }) != .matchEnded { pauseTapped() }
    }

    @objc private func pauseTapped() {
        guard overlay == nil else { return }
        SoundManager.shared.play(.menu)
        host.isPaused = true
        let resume = NeonButton(title: "Resume", primary: true)
        resume.addTarget(self, action: #selector(resumeTapped), for: .touchUpInside)
        let restart = NeonButton(title: mode == .match ? "Restart Match" : "Restart")
        restart.addTarget(self, action: #selector(restartTapped), for: .touchUpInside)
        let menu = NeonButton(title: "Main Menu")
        menu.addTarget(self, action: #selector(menuTapped), for: .touchUpInside)
        let level: String
        switch mode {
        case .practice: level = "Free practice"
        case .bankChallenge: level = "Bank Shot Challenge · \(BankChallenge.shots) shots"
        case .match: level = "\(settings.difficulty.displayName) CPU · First to \(goalsToWin)"
        }
        presentOverlay(title: "PAUSED", lines: ["", level], buttons: [resume, restart, menu])
    }

    @objc private func resumeTapped() {
        dismissOverlay()
        host.isPaused = false
    }

    @objc private func restartTapped() {
        dismissOverlay()
        host.withSim { $0.restartMatch() }
        host.isPaused = false
        bankPending = false
        refreshHUD()
        showCue(startCue, duration: 1.8, color: Palette.white)
    }

    @objc private func menuTapped() {
        host.isPaused = true
        scnView.isPlaying = false
        navigationController?.popViewController(animated: true)
    }

    private func showResults() {
        let (near, far, stats, winner) = host.withSim { ($0.score(.near), $0.score(.far), $0.stats, $0.winner) }
        let won = winner == .near
        let lines = [
            "\(near) – \(far)",
            "",
            "Shots on goal: \(stats.shotsOnGoal) of \(stats.shots)",
            String(format: "Fastest shot: %.0f km/h", stats.fastestShot * 3.6),
            "Saves: \(stats.saves)",
            "Longest rally: \(stats.longestRally) hits"
        ]
        let again = NeonButton(title: "Play Again", primary: true)
        again.addTarget(self, action: #selector(restartTapped), for: .touchUpInside)
        let menu = NeonButton(title: "Main Menu")
        menu.addTarget(self, action: #selector(menuTapped), for: .touchUpInside)
        presentOverlay(title: won ? "VICTORY" : "DEFEAT", titleColor: won ? Palette.cyan : Palette.violet,
                       lines: lines, buttons: [again, menu])
    }

    /// `small`: every line is body text (no big score line first).
    private func presentOverlay(title: String, titleColor: UIColor = Palette.white, lines: [String], buttons: [UIButton], small: Bool = false) {
        let o = UIView()
        o.translatesAutoresizingMaskIntoConstraints = false
        o.backgroundColor = UIColor(red: 0.01, green: 0.02, blue: 0.05, alpha: 0.88)
        view.addSubview(o)
        pin(o)
        let t = makeLabel(title, size: 44, weight: .black, color: titleColor, kern: 8)
        t.layer.shadowColor = titleColor.cgColor
        t.layer.shadowRadius = 16
        t.layer.shadowOpacity = 0.7
        t.layer.shadowOffset = .zero
        var views: [UIView] = [t]
        for (i, line) in lines.enumerated() {
            let big = i == 0 && !small
            let l = makeLabel(line, size: big ? 28 : (small && i == 0 ? 19 : 15), weight: big || (small && i == 0) ? .heavy : .medium,
                              color: small && i > 0 ? Palette.textDim : Palette.white)
            l.numberOfLines = 0
            views.append(l)
        }
        let spacer = UIView()
        spacer.heightAnchor.constraint(equalToConstant: 18).isActive = true
        views.append(spacer)
        views.append(contentsOf: buttons)
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = .vertical
        stack.spacing = 10
        stack.setCustomSpacing(18, after: t)
        stack.translatesAutoresizingMaskIntoConstraints = false
        o.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: o.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: o.safeAreaLayoutGuide.leadingAnchor, constant: 40),
            stack.trailingAnchor.constraint(equalTo: o.safeAreaLayoutGuide.trailingAnchor, constant: -40)
        ])
        o.alpha = 0
        UIView.animate(withDuration: 0.2) { o.alpha = 1 }
        overlay = o
        activeTouch = nil
    }

    private func dismissOverlay() {
        guard let o = overlay else { return }
        overlay = nil
        UIView.animate(withDuration: 0.15, animations: { o.alpha = 0 }, completion: { _ in o.removeFromSuperview() })
    }
}
