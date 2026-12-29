import UIKit

/// Flat key fills like those of the iOS 27 keyboard. The system draws the glass behind the keyboard,
/// so the view stays clear and the keys are not glass themselves.
enum KeyStyle {
    static let symbol = UIImage.SymbolConfiguration(pointSize: 20, weight: .regular, scale: .medium)
    static let signShift: CGFloat = -1.2
    static let lowSignShift: CGFloat = 3.5

    static let key = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.16) : .white
    }
    static let pressed = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.34) : UIColor(white: 0, alpha: 0.22)
    }
}

/// A key drawn like those of the system keyboard.
final class KeyButton: UIButton {
    init() {
        super.init(frame: .zero)
        backgroundColor = KeyStyle.key
        layer.cornerCurve = .continuous
        tintColor = .label
        setTitleColor(.label, for: .normal)
        titleLabel?.adjustsFontSizeToFitWidth = true
        titleLabel?.minimumScaleFactor = 0.5
        isExclusiveTouch = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// How far a tap may miss the key: half of the gap on both sides, as on the system keyboard.
    var reach: CGFloat = 0
    /// More than that on the left; see `KeyPosition.sideways`.
    var reachLeft: CGFloat = 0

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        touchArea.contains(point)
    }

    var touchArea: CGRect {
        bounds.inset(by: UIEdgeInsets(top: 0, left: -max(reach, reachLeft), bottom: 0, right: -reach))
    }

    /// Where the title sits relative to the center; the system lifts most signs and drops "." and ",".
    private var titleShift: CGFloat = 0

    func setText(_ text: String, metrics: KeyMetrics) {
        let isSign = text.count == 1 && text.first?.isPunctuation == true
        let isLow = text == "." || text == ","
        titleShift = !isSign ? 0 : isLow ? KeyStyle.lowSignShift : KeyStyle.signShift
        titleLabel?.font = .systemFont(
            ofSize: isSign ? metrics.punctuationSize : metrics.letterSize, weight: isLow ? .medium : .regular)
        setTitle(text, for: .normal)
    }

    func setSymbol(_ name: String) {
        setImage(UIImage(systemName: name, withConfiguration: KeyStyle.symbol), for: .normal)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        titleLabel?.transform = CGAffineTransform(translationX: 0, y: titleShift)
    }

    override var isHighlighted: Bool {
        didSet { backgroundColor = isHighlighted ? KeyStyle.pressed : KeyStyle.key }
    }
}

/// The customizable row of function keys. Reports taps; a held backspace repeats.
final class KeyRowView: UIView {
    var onKey: ((FunctionKey) -> Void)?
    /// A held key turns the row into a trackpad for the cursor.
    var onCursorGesture: ((UILongPressGestureRecognizer) -> Void)?

    private let stack = UIStackView()
    private var keys: [FunctionKey] = []
    private var isUniform = false
    private var globe: UIView?
    private var metrics = KeyPosition.folded.standard
    private var repeatTimer: Timer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.axis = .horizontal
        stack.distribution = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// `uniform` gives every key the same width, for the one-line layout. `globe` becomes the second key,
    /// where the system keyboard has it.
    func setKeys(_ newKeys: [FunctionKey], uniform: Bool, globe newGlobe: UIView?, metrics newMetrics: KeyMetrics) {
        let newKeys = Array(newKeys.prefix(FunctionKey.maxRowLength))
        guard newKeys != keys || uniform != isUniform || newGlobe != globe || newMetrics != metrics else { return }
        stopRepeating()
        keys = newKeys
        isUniform = uniform
        globe = newGlobe
        metrics = newMetrics
        stack.spacing = metrics.spacing
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        var first: (button: KeyButton, weight: Double)?
        for (index, key) in keys.enumerated() {
            let button = KeyButton()
            button.layer.cornerRadius = metrics.cornerRadius
            button.reach = metrics.spacing / 2
            button.tag = index
            if let symbol = key.kind.symbol {
                button.setSymbol(symbol)
                button.accessibilityLabel = key.kind.title
            } else {
                button.setText(key.label, metrics: metrics)
            }
            if key.kind == .backspace {
                button.addTarget(self, action: #selector(backspaceDown(_:)), for: .touchDown)
                button.addTarget(
                    self, action: #selector(backspaceUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
            } else {
                button.addTarget(self, action: #selector(keyTapped(_:)), for: .touchUpInside)
                let hold = UILongPressGestureRecognizer(target: self, action: #selector(keyHeld(_:)))
                hold.minimumPressDuration = 0.3
                button.addGestureRecognizer(hold)
            }
            stack.addArrangedSubview(button)
            if index == 0, let globe {
                stack.addArrangedSubview(globe)
                // When it is the only key, it has to give way to the row's own width.
                let width = button.widthAnchor.constraint(equalToConstant: metrics.keyWidth)
                width.priority = UILayoutPriority(998)
                width.isActive = true
                continue
            }

            // Widths follow the keys' weights: every key is sized relative to the first one.
            if let first {
                button.widthAnchor.constraint(
                    equalTo: first.button.widthAnchor, multiplier: uniform ? 1 : CGFloat(key.weight / first.weight)
                ).isActive = true
            } else {
                first = (button, key.weight)
            }
        }
    }

    func stopRepeating() {
        repeatTimer?.invalidate()
        repeatTimer = nil
    }

    @objc private func keyTapped(_ sender: UIButton) {
        guard keys.indices.contains(sender.tag) else { return }
        onKey?(keys[sender.tag])
    }

    @objc private func keyHeld(_ gesture: UILongPressGestureRecognizer) { onCursorGesture?(gesture) }

    @objc private func backspaceDown(_ sender: UIButton) {
        guard keys.indices.contains(sender.tag) else { return }
        let key = keys[sender.tag]
        onKey?(key)
        stopRepeating()
        // After a short hold, delete continuously until the finger lifts.
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            self?.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                self?.onKey?(key)
            }
        }
    }

    @objc private func backspaceUp() {
        stopRepeating()
    }
}

/// The dictation button: a key like the others, in color. Shows the current phase;
/// its icon grows with the microphone level.
final class DictateButton: UIButton {
    enum Look: Equatable {
        case idle
        case starting
        case recording(elapsed: TimeInterval, holding: Bool)
        case working
        case refining
        /// A few words; the details are in the history.
        case message(String)
    }

    /// Shows icons and times instead of words, for the one-line layout.
    var isCompact = false {
        didSet { if isCompact != oldValue { update() } }
    }
    private var look = Look.idle

    var cornerRadius: CGFloat = 0 {
        didSet { if cornerRadius != oldValue { configuration?.background.cornerRadius = cornerRadius } }
    }

    init() {
        super.init(frame: .zero)
        var configuration = UIButton.Configuration.filled()
        configuration.cornerStyle = .fixed
        // Two lines of text have to fit into the height of a key.
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6)
        configuration.imagePadding = 8
        configuration.preferredSymbolConfigurationForImage = KeyStyle.symbol
        configuration.titleLineBreakMode = .byTruncatingTail
        self.configuration = configuration
        titleLabel?.numberOfLines = 2
        isExclusiveTouch = true
        update()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func apply(_ newLook: Look) {
        guard newLook != look else { return }
        look = newLook
        update()
    }

    private func update() {
        guard var configuration else { return }
        configuration.showsActivityIndicator = false
        let title: String
        var shortTitle = ""
        var symbol: String? = nil
        var color: UIColor = .systemBlue
        var size: CGFloat = 17

        switch look {
        case .idle:
            title = String(localized: "Диктовать")
            symbol = "mic"
        case .starting:
            title = String(localized: "Включаю микрофон…")
            color = .systemRed
        case .recording(let elapsed, let holding):
            let seconds = Int(elapsed)
            let time = String(format: "%d:%02d", seconds / 60, seconds % 60)
            title = holding ? String(localized: "Отпустите — готово · \(time)") : String(localized: "Стоп · \(time)")
            shortTitle = time
            symbol = holding ? "waveform" : "stop.fill"
            color = .systemRed
        case .working:
            title = String(localized: "Распознаю… нажмите для отмены")
            color = .systemIndigo
            size = 15
            configuration.showsActivityIndicator = true
        case .refining:
            title = String(localized: "Уточняю… нажмите, чтобы оставить так")
            color = .systemIndigo
            size = 15
            configuration.showsActivityIndicator = true
        case .message(let text):
            title = text
            shortTitle = text
            // Orange tells at a glance that something went wrong.
            color = .systemOrange
            size = isCompact ? 13 : 16
        }

        var attributes = AttributeContainer()
        attributes.font = UIFont.systemFont(ofSize: size, weight: .regular)
        configuration.attributedTitle = isCompact && shortTitle.isEmpty
            ? nil : AttributedString(isCompact ? shortTitle : title, attributes: attributes)
        accessibilityLabel = title
        configuration.image = symbol.flatMap { UIImage(systemName: $0) }
        configuration.baseBackgroundColor = color
        configuration.baseForegroundColor = .white
        self.configuration = configuration
        if case .recording = look {} else { imageView?.transform = .identity }
    }

    /// Microphone level 0...1 while recording.
    func setLevel(_ level: Float) {
        let scale = 1 + CGFloat(min(max(level, 0), 1)) * 0.35
        UIView.animate(withDuration: 0.1, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.imageView?.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
    }
}
