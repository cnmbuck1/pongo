import UIKit
import HockeyCore

/// Minimal Cnmbuck-styled button: dark glass with a cyan outline.
final class NeonButton: UIButton {
    init(title: String, primary: Bool = false) {
        super.init(frame: .zero)
        var config = UIButton.Configuration.plain()
        var attr = AttributedString(title.uppercased())
        attr.font = .systemFont(ofSize: primary ? 20 : 16, weight: .bold)
        attr.kern = 3
        config.attributedTitle = attr
        config.baseForegroundColor = primary ? Palette.midnight : Palette.white
        config.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 28, bottom: 14, trailing: 28)
        configuration = config
        backgroundColor = primary ? Palette.cyan : UIColor(white: 1, alpha: 0.06)
        layer.cornerRadius = 14
        layer.borderWidth = primary ? 0 : 1.2
        layer.borderColor = Palette.cyan.withAlphaComponent(0.7).cgColor
        if primary {
            layer.shadowColor = Palette.cyan.cgColor
            layer.shadowRadius = 14
            layer.shadowOpacity = 0.55
            layer.shadowOffset = .zero
        }
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
        addTarget(self, action: #selector(tap), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func tap() { SoundManager.shared.play(.menu) }

    override var isHighlighted: Bool {
        didSet { UIView.animate(withDuration: 0.1) { self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.97, y: 0.97) : .identity } }
    }
}

func makeLabel(_ text: String = "", size: CGFloat, weight: UIFont.Weight = .semibold,
               color: UIColor = Palette.white, kern: CGFloat = 0, align: NSTextAlignment = .center) -> UILabel {
    let l = UILabel()
    l.translatesAutoresizingMaskIntoConstraints = false
    l.textAlignment = align
    l.textColor = color
    l.font = .monospacedDigitSystemFont(ofSize: size, weight: weight)
    if kern != 0 {
        l.attributedText = NSAttributedString(string: text, attributes: [.kern: kern, .font: l.font!, .foregroundColor: color])
    } else {
        l.text = text
    }
    return l
}

/// Easy / Normal / Hard picker in the Cnmbuck style.
func makeDifficultyControl(selected: AIDifficulty) -> UISegmentedControl {
    let c = UISegmentedControl(items: AIDifficulty.allCases.map { $0.displayName })
    c.translatesAutoresizingMaskIntoConstraints = false
    c.selectedSegmentIndex = AIDifficulty.allCases.firstIndex(of: selected) ?? 0
    c.selectedSegmentTintColor = Palette.cyan
    c.setTitleTextAttributes([.foregroundColor: Palette.midnight, .font: UIFont.systemFont(ofSize: 14, weight: .bold)], for: .selected)
    c.setTitleTextAttributes([.foregroundColor: Palette.white, .font: UIFont.systemFont(ofSize: 14, weight: .semibold)], for: .normal)
    return c
}
