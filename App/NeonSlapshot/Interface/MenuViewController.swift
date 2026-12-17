import UIKit
import SceneKit
import HockeyCore

/// Main menu: the NE(O)N SLAPSHOT wordmark over a live attract-mode game
/// (two CPUs playing) under a slowly orbiting camera.
final class MenuViewController: UIViewController {

    private let scnView = SCNView()
    private var host: SimulationHost?
    private var settings = AppSettings.load()
    private lazy var difficulty = makeDifficultyControl(selected: settings.difficulty)

    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Palette.midnight
        setupAttractScene()
        setupUI()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        settings = AppSettings.load()
        applySettings()
        difficulty.selectedSegmentIndex = AIDifficulty.allCases.firstIndex(of: settings.difficulty) ?? 0
        host?.isPaused = false
        scnView.isPlaying = true
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        host?.isPaused = true
        scnView.isPlaying = false
    }

    private func applySettings() {
        SoundManager.shared.enabled = settings.soundEnabled
        HapticManager.shared.enabled = settings.hapticsEnabled
    }

    private static func attractSim() -> GameSimulation {
        var setup = GameSetup()
        setup.seed = UInt64(Date().timeIntervalSince1970)
        setup.goalsToWin = 99
        return GameSimulation(setup: setup,
                              near: AIMalletController(side: .near, profile: .normal, seed: setup.seed &+ 1),
                              far: AIMalletController(side: .far, profile: .normal, seed: setup.seed &+ 2))
    }

    private func setupAttractScene() {
        let sim = Self.attractSim()
        let renderer = GameRenderer(physics: sim.setup.physics)
        renderer.cameraMode = .orbit
        let host = SimulationHost(sim: sim, renderer: renderer)
        self.host = host
        scnView.translatesAutoresizingMaskIntoConstraints = false
        scnView.scene = renderer.scene
        scnView.pointOfView = renderer.cameraNode
        scnView.delegate = host
        scnView.preferredFramesPerSecond = 60
        scnView.antialiasingMode = .multisampling2X
        scnView.isPlaying = true
        scnView.isUserInteractionEnabled = false
        view.addSubview(scnView)
        pin(scnView)
        let shade = UIView()
        shade.translatesAutoresizingMaskIntoConstraints = false
        shade.backgroundColor = UIColor(red: 0.01, green: 0.02, blue: 0.06, alpha: 0.4)
        shade.isUserInteractionEnabled = false
        view.addSubview(shade)
        pin(shade)
        DispatchQueue.main.async { renderer.fitCamera(viewSize: self.view.bounds.size, topInset: 0) }
    }

    private func pin(_ v: UIView) {
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: view.topAnchor),
            v.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            v.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    private func setupUI() {
        let wordmark = UIImageView(image: UIImage(named: GameConfig.wordmarkAssetName))
        wordmark.translatesAutoresizingMaskIntoConstraints = false
        wordmark.contentMode = .scaleAspectFit
        wordmark.accessibilityLabel = GameConfig.fullTitle

        let play = NeonButton(title: "Play", primary: true)
        play.addTarget(self, action: #selector(playTapped), for: .touchUpInside)
        let practice = NeonButton(title: "Practice")
        practice.addTarget(self, action: #selector(practiceTapped), for: .touchUpInside)
        let how = NeonButton(title: "How to play")
        how.addTarget(self, action: #selector(howTapped), for: .touchUpInside)
        let settingsButton = NeonButton(title: "Settings")
        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)
        let studio = makeLabel(GameConfig.studio, size: 12, weight: .semibold, color: Palette.textDim, kern: 5)

        difficulty.addTarget(self, action: #selector(difficultyChanged), for: .valueChanged)
        let levelLabel = makeLabel("CPU LEVEL · FIRST TO \(goalsToWin)", size: 11, weight: .bold, color: Palette.textDim, kern: 2)

        let row1 = UIStackView(arrangedSubviews: [practice, how])
        row1.axis = .horizontal
        row1.spacing = 10
        row1.distribution = .fillEqually
        let buttons = UIStackView(arrangedSubviews: [levelLabel, difficulty, play, row1, settingsButton])
        buttons.axis = .vertical
        buttons.spacing = 12
        buttons.setCustomSpacing(8, after: levelLabel)
        buttons.setCustomSpacing(18, after: difficulty)
        buttons.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(wordmark)
        view.addSubview(buttons)
        view.addSubview(studio)
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            wordmark.topAnchor.constraint(equalTo: g.topAnchor, constant: 30),
            wordmark.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            wordmark.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.9),
            wordmark.heightAnchor.constraint(equalTo: wordmark.widthAnchor, multiplier: 700.0 / 1600.0),
            buttons.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 28),
            buttons.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -28),
            buttons.bottomAnchor.constraint(equalTo: studio.topAnchor, constant: -24),
            difficulty.heightAnchor.constraint(equalToConstant: 38),
            studio.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -12),
            studio.centerXAnchor.constraint(equalTo: view.centerXAnchor)
        ])
    }

    @objc private func difficultyChanged() {
        SoundManager.shared.play(.menu)
        settings.difficulty = AIDifficulty.allCases[difficulty.selectedSegmentIndex]
        settings.save()
    }

    @objc private func playTapped() { start(.match) }
    @objc private func practiceTapped() { start(.practice) }

    private func start(_ mode: GameMode) {
        navigationController?.pushViewController(GameViewController(mode: mode, settings: settings), animated: true)
    }

    @objc private func howTapped() {
        let text = """
        • Drag anywhere. Your cyan mallet follows your finger, slightly ahead of it so you can always see it.

        • Hit the puck (the bright white and orange disc) into the purple goal. A quick flick through the puck is a slapshot; a slow push is a soft shot you can place.

        • The puck goes where you hit it: dead centre goes straight, off-centre angles it. Bank it off a side rail to get round the CPU.

        • You can't cross the centre line. Defend by staying between the puck and your goal.

        • First to \(goalsToWin) wins. Start on Easy, then move up. Practice gives you a goalie who only blocks.
        """
        let alert = UIAlertController(title: "How to play", message: text, preferredStyle: .alert)
        let style = NSMutableParagraphStyle()
        style.alignment = .left
        alert.setValue(NSAttributedString(string: text, attributes: [.paragraphStyle: style, .font: UIFont.systemFont(ofSize: 14)]), forKey: "attributedMessage")
        alert.addAction(UIAlertAction(title: "Got it", style: .default))
        present(alert, animated: true)
    }

    @objc private func settingsTapped() {
        let vc = SettingsViewController(settings: settings) { [weak self] new in
            self?.settings = new
            new.save()
            self?.applySettings()
            if let s = self, let i = AIDifficulty.allCases.firstIndex(of: new.difficulty) { s.difficulty.selectedSegmentIndex = i }
        }
        present(UINavigationController(rootViewController: vc), animated: true)
    }
}
