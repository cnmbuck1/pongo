import UIKit
import HockeyCore

/// Settings: CPU level, mallet offset, sound, haptics and motion effects.
final class SettingsViewController: UIViewController {

    private var settings: AppSettings
    private let onChange: (AppSettings) -> Void
    private let stack = UIStackView()

    init(settings: AppSettings, onChange: @escaping (AppSettings) -> Void) {
        self.settings = settings
        self.onChange = onChange
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Settings"
        view.backgroundColor = Palette.midnight
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(done))
        navigationController?.navigationBar.tintColor = Palette.cyan
        navigationController?.navigationBar.titleTextAttributes = [.foregroundColor: Palette.white]

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        stack.axis = .vertical
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -30),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20)
        ])
        build()
    }

    private func section(_ title: String) {
        let l = makeLabel(title.uppercased(), size: 12, weight: .bold, color: Palette.cyan, kern: 3, align: .left)
        stack.addArrangedSubview(l)
        stack.setCustomSpacing(8, after: l)
    }

    private func note(_ text: String) {
        let l = makeLabel(text, size: 12, weight: .regular, color: Palette.textDim, align: .left)
        l.numberOfLines = 0
        stack.addArrangedSubview(l)
    }

    private func segmented(_ title: String, _ items: [String], selected: Int, _ action: @escaping (Int) -> Void) {
        section(title)
        let s = UISegmentedControl(items: items)
        s.selectedSegmentIndex = selected
        s.apportionsSegmentWidthsByContent = true
        s.selectedSegmentTintColor = Palette.cyan
        s.setTitleTextAttributes([.foregroundColor: Palette.midnight], for: .selected)
        s.setTitleTextAttributes([.foregroundColor: Palette.white], for: .normal)
        s.addAction(UIAction { [weak self] _ in
            action(s.selectedSegmentIndex); self?.changed()
        }, for: .valueChanged)
        stack.addArrangedSubview(s)
    }

    private func toggle(_ title: String, _ value: Bool, _ action: @escaping (Bool) -> Void) {
        let row = UIStackView()
        row.axis = .horizontal
        let l = makeLabel(title, size: 16, weight: .medium, align: .left)
        let sw = UISwitch()
        sw.isOn = value
        sw.onTintColor = Palette.cyan
        sw.addAction(UIAction { [weak self] _ in action(sw.isOn); self?.changed() }, for: .valueChanged)
        row.addArrangedSubview(l)
        row.addArrangedSubview(sw)
        stack.addArrangedSubview(row)
    }

    private func slider(_ title: String, _ value: Float, _ range: ClosedRange<Float>, _ action: @escaping (Float) -> Void) {
        section(title)
        let s = UISlider()
        s.minimumValue = range.lowerBound
        s.maximumValue = range.upperBound
        s.value = value
        s.minimumTrackTintColor = Palette.cyan
        s.addAction(UIAction { [weak self] _ in action(s.value); self?.changed() }, for: .valueChanged)
        stack.addArrangedSubview(s)
    }

    private func build() {
        segmented("CPU level", AIDifficulty.allCases.map { $0.displayName },
                  selected: AIDifficulty.allCases.firstIndex(of: settings.difficulty) ?? 0) { [weak self] i in
            self?.settings.difficulty = AIDifficulty.allCases[i]
        }
        note("Easy reacts late and leaves gaps for straight shots and banks. Normal reads straight shots. Hard reads most banks, but a well-placed shot still beats it. Matches are first to \(goalsToWin).")
        slider("Mallet offset", Float(settings.malletOffset), 0...0.12) { [weak self] v in
            self?.settings.malletOffset = Double(v)
        }
        note("How far ahead of your fingertip the mallet sits, so your finger never hides it.")
        section("Feedback")
        toggle("Sound", settings.soundEnabled) { [weak self] v in self?.settings.soundEnabled = v }
        toggle("Haptics", settings.hapticsEnabled) { [weak self] v in self?.settings.hapticsEnabled = v }
        toggle("Motion effects", settings.motionEffects) { [weak self] v in self?.settings.motionEffects = v }
        note("Motion effects are a small camera shake on goals and slapshots.")
    }

    private func changed() {
        SoundManager.shared.enabled = settings.soundEnabled
        HapticManager.shared.enabled = settings.hapticsEnabled
        onChange(settings)
    }

    @objc private func done() { dismiss(animated: true) }
}
