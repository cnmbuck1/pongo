import UIKit
import SceneKit
import HockeyCore

/// Home screen, top to bottom: the NEON SLAPSHOT title, a three-quarter view of
/// the table (the puck banking off the near rail into the far goal, on a loop),
/// the Difficulty picker, Play vs CPU, Practice and How to Play, and a footer with
/// the sound toggle, the studio name with the Cnmbuck Orb, and Settings.
/// On short screens the table artwork shrinks first, so the controls stay full size.
final class MenuViewController: UIViewController {

    private let scnView = SCNView()
    private var host: SimulationHost?
    private var settings = AppSettings.load()
    private lazy var difficulty = makeDifficultyControl(selected: settings.difficulty)
    private let titleTop = makeLabel("NEON", size: 64, weight: .heavy, color: Palette.white, kern: 6)
    private let titleBottom = makeLabel("SLAPSHOT", size: 28, weight: .heavy, color: Palette.cyan, kern: 9)
    private let soundButton = UIButton(type: .system)

    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Palette.midnight
        setupShowcase()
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

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Title size follows the screen: smaller on short phones.
        let s = min(view.bounds.width * 0.17, view.bounds.height * 0.095, 76)
        titleTop.font = .systemFont(ofSize: s, weight: .heavy)
        titleBottom.font = .systemFont(ofSize: s * 0.44, weight: .heavy)
        host?.renderer.fitCamera(viewSize: scnView.bounds.size)
    }

    private func applySettings() {
        SoundManager.shared.enabled = settings.soundEnabled
        HapticManager.shared.enabled = settings.hapticsEnabled
        drawSound()
    }

    private func setupShowcase() {
        var setup = GameSetup()
        setup.seed = UInt64(Date().timeIntervalSince1970)
        let sim = GameSimulation(setup: setup,
                                 near: AIMalletController(side: .near, profile: .normal, seed: setup.seed &+ 1),
                                 far: AIMalletController(side: .far, profile: .normal, seed: setup.seed &+ 2))
        let renderer = GameRenderer(physics: sim.setup.physics)
        renderer.cameraMode = .showcase
        let host = SimulationHost(sim: sim, renderer: renderer)
        host.advancesSimulation = false
        self.host = host
        scnView.translatesAutoresizingMaskIntoConstraints = false
        scnView.backgroundColor = Palette.midnight
        scnView.scene = renderer.scene
        scnView.pointOfView = renderer.cameraNode
        scnView.delegate = host
        scnView.preferredFramesPerSecond = 60
        scnView.antialiasingMode = .multisampling2X
        scnView.isPlaying = true
        scnView.isUserInteractionEnabled = false
        scnView.isAccessibilityElement = true
        scnView.accessibilityLabel = "Air hockey table"
    }

    private func setupUI() {
        titleTop.accessibilityLabel = GameConfig.fullTitle
        titleBottom.isAccessibilityElement = false
        for l in [titleTop, titleBottom] {
            l.layer.shadowColor = (l === titleTop ? UIColor(red: 0.04, green: 0.55, blue: 1, alpha: 1) : Palette.cyan).cgColor
            l.layer.shadowRadius = 7
            l.layer.shadowOpacity = 0.45
            l.layer.shadowOffset = .zero
        }
        let titleStack = UIStackView(arrangedSubviews: [titleTop, titleBottom])
        titleStack.axis = .vertical
        titleStack.alignment = .center
        titleStack.spacing = 0

        let levelLabel = makeLabel("DIFFICULTY", size: 12, weight: .heavy, color: Palette.textDim, kern: 1.5, align: .left)
        difficulty.addTarget(self, action: #selector(difficultyChanged), for: .valueChanged)
        let play = NeonButton(title: "Play vs CPU", primary: true)
        play.addTarget(self, action: #selector(playTapped), for: .touchUpInside)
        let practice = NeonButton(title: "Practice", compact: true)
        practice.addTarget(self, action: #selector(practiceTapped), for: .touchUpInside)
        let how = NeonButton(title: "How to Play", compact: true)
        how.addTarget(self, action: #selector(howTapped), for: .touchUpInside)
        let row = UIStackView(arrangedSubviews: [practice, how])
        row.axis = .horizontal
        row.spacing = 10
        row.distribution = .fillEqually
        let panel = UIStackView(arrangedSubviews: [levelLabel, difficulty, play, row])
        panel.axis = .vertical
        panel.spacing = 10
        panel.setCustomSpacing(6, after: levelLabel)
        panel.setCustomSpacing(14, after: difficulty)

        // Footer: sound toggle, studio name with the Orb, settings.
        soundButton.translatesAutoresizingMaskIntoConstraints = false
        soundButton.tintColor = Palette.white
        soundButton.backgroundColor = UIColor(white: 1, alpha: 0.06)
        soundButton.layer.cornerRadius = 22
        soundButton.layer.borderWidth = 1
        soundButton.layer.borderColor = UIColor(white: 1, alpha: 0.14).cgColor
        soundButton.addTarget(self, action: #selector(soundTapped), for: .touchUpInside)
        let gear = UIButton(type: .system)
        gear.translatesAutoresizingMaskIntoConstraints = false
        gear.setImage(UIImage(systemName: "gearshape.fill"), for: .normal)
        gear.tintColor = Palette.textDim
        gear.accessibilityLabel = "Settings"
        gear.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)
        let orb = UIImageView(image: UIImage(named: GameConfig.orbAssetName))
        orb.translatesAutoresizingMaskIntoConstraints = false
        orb.contentMode = .scaleAspectFit
        let studio = makeLabel(GameConfig.studio, size: 11, weight: .semibold, color: Palette.textDim, kern: 2.5)
        let brand = UIStackView(arrangedSubviews: [orb, studio])
        brand.spacing = 6
        brand.alignment = .center
        let footer = UIStackView(arrangedSubviews: [soundButton, brand, gear])
        footer.axis = .horizontal
        footer.alignment = .center
        footer.distribution = .equalCentering
        drawSound()

        let column = UIStackView(arrangedSubviews: [titleStack, scnView, panel, footer])
        column.axis = .vertical
        column.spacing = 14
        column.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(column)
        // The artwork gives way first on short screens.
        scnView.setContentHuggingPriority(.defaultLow, for: .vertical)
        scnView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: g.topAnchor, constant: 14),
            column.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -8),
            column.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 20),
            column.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -20),
            scnView.heightAnchor.constraint(greaterThanOrEqualToConstant: 90),
            difficulty.heightAnchor.constraint(equalToConstant: 44),
            soundButton.widthAnchor.constraint(equalToConstant: 44),
            soundButton.heightAnchor.constraint(equalToConstant: 44),
            gear.widthAnchor.constraint(equalToConstant: 44),
            gear.heightAnchor.constraint(equalToConstant: 44),
            orb.widthAnchor.constraint(equalToConstant: 16),
            orb.heightAnchor.constraint(equalToConstant: 16)
        ])
    }

    private func drawSound() {
        let on = settings.soundEnabled
        soundButton.setImage(UIImage(systemName: on ? "speaker.wave.2.fill" : "speaker.slash.fill"), for: .normal)
        soundButton.tintColor = on ? Palette.white : Palette.textDim
        soundButton.accessibilityLabel = on ? "Sound on" : "Sound off"
    }

    @objc private func soundTapped() {
        settings.soundEnabled.toggle()
        settings.save()
        applySettings()
        SoundManager.shared.play(.menu)
    }

    @objc private func difficultyChanged() {
        SoundManager.shared.play(.menu)
        settings.difficulty = AIDifficulty.allCases[difficulty.selectedSegmentIndex]
        settings.save()
    }

    @objc private func playTapped() { start(.match) }
    /// Practice offers Free Practice and the Bank Shot Challenge.
    @objc private func practiceTapped() {
        let sheet = UIAlertController(title: "Practice", message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Free Practice", style: .default) { [weak self] _ in self?.start(.practice) })
        sheet.addAction(UIAlertAction(title: "Bank Shot Challenge", style: .default) { [weak self] _ in self?.start(.bankChallenge) })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = view
        present(sheet, animated: true)
    }

    private func start(_ mode: GameMode) {
        navigationController?.pushViewController(GameViewController(mode: mode, settings: settings), animated: true)
    }

    @objc private func howTapped() {
        let text = """
        • Drag anywhere. Your cyan mallet follows your finger, slightly ahead of it so you can always see it.

        • Hit the puck (the flat orange disc) into the purple goal. A quick flick through the puck is a slapshot; a slow push is a soft shot you can place.

        • The puck goes where you hit it: dead centre goes straight, off-centre angles it. Bank it off a side rail to get round the CPU.

        • You can't cross the centre line. Defend by staying between the puck and your goal.

        • Ouch! If the puck smacks into your mallet while you're not hitting it, your mallet is slowed for half a second. Same for the CPU.

        • Score off a side rail after your last hit for a BANK GOAL! It still counts one point.

        • First to \(goalsToWin) wins. Start on Easy, then move up. Practice has Free Practice (a goalie who only blocks) and the Bank Shot Challenge: score off either side rail in 3 shots.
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
