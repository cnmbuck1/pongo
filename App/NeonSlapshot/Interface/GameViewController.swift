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

    // HUD: YOU 3 | EASY / FIRST TO 7 | 2 CPU, with a small cue line under it.
    private let playerScore = makeLabel("0", size: 30, weight: .black, color: Palette.cyan)
    private let opponentScore = makeLabel("0", size: 30, weight: .black, color: Palette.violet)
    private let playerName = makeLabel("YOU", size: 11, weight: .heavy, color: Palette.cyan, kern: 1)
    private let opponentName = makeLabel("CPU", size: 11, weight: .heavy, color: Palette.violet, kern: 1)
    private let middle = makeLabel("", size: 10, weight: .heavy, color: Palette.textDim, kern: 0.6)
    private let bar = UIStackView()
    private let barBG = UIView()
    private let cue = makeLabel("", size: 13, weight: .black, color: Palette.cyan, kern: 1)
    private let hint = makeLabel("", size: 14, weight: .heavy, color: Palette.cyan)
    private let callout = makeLabel("", size: 34, weight: .black, kern: 3)
    private let pauseButton = UIButton(type: .system)
    private var overlay: UIView?
    private var tutorialActive: Bool
    private var cueUntil: CFTimeInterval = 0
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
        tutorialActive = !settings.tutorialDone && !demo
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
        scnView.translatesAutoresizingMaskIntoConstraints = false
        scnView.scene = host.renderer.scene
        scnView.pointOfView = host.renderer.cameraNode
        scnView.delegate = host
        scnView.preferredFramesPerSecond = 60
        scnView.antialiasingMode = .multisampling2X
        scnView.isPlaying = true
        scnView.isUserInteractionEnabled = false   // touches handled by this controller
        view.addSubview(scnView)
        pin(scnView)
        buildHUD()
        host.onEvents = { [weak self] events in self?.handle(events) }
        NotificationCenter.default.addObserver(self, selector: #selector(appWillResign), name: .slapshotShouldPause, object: nil)
        refreshHUD()
        flash(mode == .practice ? "PRACTICE" : "FACE OFF")
        setHint(tutorialActive ? "Drag anywhere to move your mallet" : "")
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        view.layoutIfNeeded()
        let top = barBG.frame.maxY + 34
        host.renderer.fitCamera(viewSize: view.bounds.size, topInset: top)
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
        middle.numberOfLines = 2
        middle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        middle.adjustsFontSizeToFitWidth = true
        middle.minimumScaleFactor = 0.6
        for v in [playerScore, opponentScore, playerName, opponentName] {
            v.setContentCompressionResistancePriority(.required, for: .horizontal)
            v.setContentHuggingPriority(.required, for: .horizontal)
        }
        [playerName, playerScore, middle, opponentScore, opponentName].forEach { bar.addArrangedSubview($0) }
        bar.axis = .horizontal
        bar.spacing = 10
        bar.alignment = .center
        bar.translatesAutoresizingMaskIntoConstraints = false

        barBG.translatesAutoresizingMaskIntoConstraints = false
        barBG.backgroundColor = UIColor(red: 0.02, green: 0.04, blue: 0.09, alpha: 0.85)
        barBG.layer.cornerRadius = 18
        barBG.layer.borderWidth = 1
        barBG.layer.borderColor = Palette.cyan.withAlphaComponent(0.25).cgColor
        barBG.isUserInteractionEnabled = false
        view.addSubview(barBG)
        view.addSubview(bar)

        pauseButton.translatesAutoresizingMaskIntoConstraints = false
        pauseButton.setImage(UIImage(systemName: "pause.fill"), for: .normal)
        pauseButton.tintColor = Palette.white
        pauseButton.backgroundColor = UIColor(white: 1, alpha: 0.1)
        pauseButton.layer.cornerRadius = 22
        pauseButton.addTarget(self, action: #selector(pauseTapped), for: .touchUpInside)
        pauseButton.accessibilityLabel = "Pause"
        view.addSubview(pauseButton)

        cue.alpha = 0
        hint.numberOfLines = 0
        callout.alpha = 0
        callout.adjustsFontSizeToFitWidth = true
        callout.minimumScaleFactor = 0.5
        callout.layer.shadowColor = Palette.cyan.cgColor
        callout.layer.shadowRadius = 12
        callout.layer.shadowOpacity = 0.8
        callout.layer.shadowOffset = .zero
        for l in [cue, hint] {
            l.layer.shadowColor = Palette.cyan.cgColor
            l.layer.shadowRadius = 8
            l.layer.shadowOpacity = 0.8
            l.layer.shadowOffset = .zero
        }
        [cue, hint, callout].forEach { $0.isUserInteractionEnabled = false; view.addSubview($0) }

        if mode == .practice {
            middle.text = "PRACTICE"
            opponentName.text = "SHOTS"
        } else {
            middle.text = "\(settings.difficulty.displayName.uppercased())\nFIRST TO \(goalsToWin)"
        }
        if demo { pauseButton.isHidden = true }

        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: g.topAnchor, constant: 12),
            bar.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            bar.leadingAnchor.constraint(greaterThanOrEqualTo: g.leadingAnchor, constant: 70),
            bar.trailingAnchor.constraint(lessThanOrEqualTo: g.trailingAnchor, constant: -70),
            barBG.topAnchor.constraint(equalTo: bar.topAnchor, constant: -6),
            barBG.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: 6),
            barBG.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: -16),
            barBG.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: 16),
            pauseButton.centerYAnchor.constraint(equalTo: barBG.centerYAnchor),
            pauseButton.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -12),
            pauseButton.widthAnchor.constraint(equalToConstant: 44),
            pauseButton.heightAnchor.constraint(equalToConstant: 44),
            cue.topAnchor.constraint(equalTo: barBG.bottomAnchor, constant: 6),
            cue.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            hint.topAnchor.constraint(equalTo: barBG.bottomAnchor, constant: 6),
            hint.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            hint.leadingAnchor.constraint(greaterThanOrEqualTo: g.leadingAnchor, constant: 16),
            callout.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            callout.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -view.bounds.height * 0.12),
            callout.leadingAnchor.constraint(greaterThanOrEqualTo: g.leadingAnchor, constant: 16),
            callout.trailingAnchor.constraint(lessThanOrEqualTo: g.trailingAnchor, constant: -16)
        ])
    }

    private func refreshHUD() {
        let (near, far, shots) = host.withSim { ($0.score(.near), $0.score(.far), $0.stats.shots) }
        playerScore.text = "\(near)"
        opponentScore.text = mode == .practice ? "\(shots)" : "\(far)"
    }

    @objc private func hudTick() {
        if cue.alpha > 0, CACurrentMediaTime() > cueUntil {
            UIView.animate(withDuration: 0.2) { self.cue.alpha = 0 }
        }
    }

    /// A brief cue under the scoreboard, out of the play area.
    private func showCue(_ text: String) {
        guard hint.alpha == 0 || hint.text?.isEmpty != false else { return }
        cue.text = text
        cue.alpha = 1
        cueUntil = CACurrentMediaTime() + 0.9
    }

    private func setHint(_ text: String) {
        hint.layer.removeAllAnimations()
        hint.text = text
        guard !text.isEmpty else { hint.alpha = 0; return }
        hint.alpha = 1
        UIView.animate(withDuration: 0.55, delay: 0, options: [.autoreverse, .repeat, .allowUserInteraction, .curveEaseInOut]) {
            self.hint.alpha = 0.45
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
            case let .goal(scorer):
                let mine = scorer == .near
                SoundManager.shared.play(mine ? .goal : .conceded)
                if !demo { HapticManager.shared.goal(scored: mine) }
                if mode == .practice {
                    flash(mine ? "GOAL!" : "CLEARED", color: mine ? Palette.cyan : Palette.violet)
                } else {
                    flash(mine ? "GOAL!" : "CPU SCORES", color: mine ? Palette.cyan : Palette.violet)
                }
            case let .faceoff(receiver):
                guard mode == .match else { break }
                let (n, c) = host.withSim { ($0.score(.near), $0.score(.far)) }
                if n == goalsToWin - 1 && c == goalsToWin - 1 {
                    flash("NEXT GOAL WINS", color: Palette.orange)
                } else if n == goalsToWin - 1 || c == goalsToWin - 1 {
                    flash("MATCH POINT", color: n == goalsToWin - 1 ? Palette.cyan : Palette.violet)
                } else if receiver == .near {
                    flash("YOUR PUCK")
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

    // MARK: Touch input: drag anywhere, the mallet follows the finger

    private func input(for touch: UITouch) {
        let p = touch.location(in: view)
        guard let point = host.renderer.rinkPoint(screen: p, viewSize: view.bounds.size) else { return }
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
        presentOverlay(title: "PAUSED", lines: [], buttons: [resume, restart, menu])
    }

    @objc private func resumeTapped() {
        dismissOverlay()
        host.isPaused = false
    }

    @objc private func restartTapped() {
        dismissOverlay()
        host.withSim { $0.restartMatch() }
        host.isPaused = false
        refreshHUD()
        flash("FACE OFF")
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

    private func presentOverlay(title: String, titleColor: UIColor = Palette.white, lines: [String], buttons: [UIButton]) {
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
            views.append(makeLabel(line, size: i == 0 ? 28 : 16, weight: i == 0 ? .black : .medium, color: Palette.white))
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
