import AVFoundation
import Network
import UIKit

/// Dictation-only keyboard: one large dictation button and an optional row of function keys.
/// Audio is captured inside the keyboard (see WebAudioCapture), so there is no jump to the app.
final class KeyboardViewController: UIInputViewController {
    private enum Phase {
        case idle, starting, recording, transcribing
    }

    private enum Metrics {
        /// The microphone's page loads this long after the keyboard appears.
        static let prepareDelay: TimeInterval = 0.5
        static let maxRecordingSeconds: TimeInterval = 300
        /// A press longer than this records until release; a shorter one is a tap that starts recording.
        static let holdThreshold: TimeInterval = 0.4
        /// A longer press on the globe opens the list of keyboards instead of switching.
        static let globeTapTime: TimeInterval = 0.3
        /// How long after a tap on the globe this keyboard may still be on the screen.
        static let leavingTime: TimeInterval = 0.5
        /// A tap on the globe this soon after the keyboard opened means the user only passes through.
        static let passingTime: TimeInterval = 0.5
    }

    private let capture = WebAudioCapture()
    private let dictateButton = DictateButton()
    private let globeButton = KeyButton()
    /// Takes the touches of the globe. iOS opens the list of keyboards when the finger is outside the view it is given,
    /// so that view has to include the gaps around the key.
    private let globeTouch = UIControl()
    private var globePressedAt: TimeInterval = 0
    private var globeTappedAt: TimeInterval = -.infinity
    /// Until the keyboard has opened, any tap on the globe counts as one right after opening.
    private var appearedAt: TimeInterval = .infinity
    private var isGlobeTapInstant = false
    private let rowView = KeyRowView()
    /// Digits and signs between the dictation button and the row; see `needsPad`.
    private var padRows: [(view: KeyRowView, height: NSLayoutConstraint)] = []
    private let bar = UIStackView()
    private let content = UIStackView()
    private var compactRowWidth: NSLayoutConstraint?
    private var rowHeight: NSLayoutConstraint?
    private var globeWidth: NSLayoutConstraint?
    private var fillWidth: NSLayoutConstraint?
    private var barHeight: NSLayoutConstraint?
    private var bottom: NSLayoutConstraint?
    private var top: NSLayoutConstraint?
    private var maxWidth: NSLayoutConstraint?
    private var keyLayout = KeyLayout.standard
    private var metrics = KeyPosition.folded.standard
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    private var settings = DictationSettings()
    private var phase: Phase = .idle
    private var pcm = Data()
    private var recordingStartedAt: Date?
    private var ticker: Timer?
    private var job: Task<Void, Never>?
    private var live: LiveSession?
    private var writer: LiveTextWriter?
    /// The current dictation's file; the audio stays on disk until it is recognized.
    private var recording: HistoryStore.Recording?
    private var recovery: Task<Void, Never>?
    private let network = NWPathMonitor()
    private var cursor: CursorPad?
    private var cursorOrigin = CGPoint.zero
    /// When the current press began recording; nil when the press does something else.
    private var pressStartedAt: Date?
    private var isHolding = false
    private var holdTimer: Timer?
    private var prepareTimer: Timer?
    private var messageTimer: Timer?
    /// Set when the keyboard goes away mid-recording: the audio is left for later instead of transcribed now.
    private var discardRecording = false
    /// Length of the text the last dictation inserted, for the "undo dictation" key.
    private var lastInsertedCount = 0
    /// Text that the last dictation replaced, put back by the same key.
    private var lastReplacedText = ""
    /// The field as it was when the current dictation started.
    private var fieldContext = FieldContext()
    private var heightConstraint: NSLayoutConstraint?

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        // The first height is what the keyboard opens with, so it must match the chosen layout.
        settings = SettingsStore.load()
        (view as? UIInputView)?.allowsSelfSizing = true
        buildLayout()

        capture.onStarted = { [weak self] in self?.captureStarted() }
        capture.onAudio = { [weak self] data, level in self?.captureDelivered(data, level: level) }
        capture.onEnded = { [weak self] reason in self?.captureEnded(reason) }
        capture.attach(to: view)
        network.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in self?.recoverRecordings() }
        }
        network.start(queue: .global(qos: .utility))
        // The first frame has to look final, or the keyboard flickers when the user switches to it.
        reloadSettings()
        updateAppearance(isOpen: false)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadSettings()
        updateAppearance(isOpen: false)
        // Lets the app's setup screen show that the keyboard runs and has Full Access.
        AppGroup.defaults.set(Date().timeIntervalSince1970, forKey: "kb.lastSeen")
        AppGroup.defaults.set(hasFullAccess, forKey: "kb.fullAccess")
        recoverRecordings()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        appearedAt = CACurrentMediaTime()
        updateAppearance(isOpen: true)
        // Someone who only passes through on the way to the next keyboard does not need the microphone.
        prepareTimer = Timer.scheduledTimer(withTimeInterval: Metrics.prepareDelay, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.capture.prepare() }
        }
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        globeButton.isHidden = !needsInputModeSwitchKey
        updateKeys()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        prepareTimer?.invalidate()
        rowView.stopRepeating()
        job?.cancel()
        endHold()
        endCursor()
        dropLiveSession()
        recovery?.cancel()
        recovery = nil
        if capture.isCapturing {
            discardRecording = true
            capture.stop()
        }
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        // Keyboard extensions have a tight memory budget: drop the local model unless it is in use.
        if phase == .idle { Task { await LocalEngine.shared.unload() } }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        globeTouch.isHidden = globeButton.isHidden || globeButton.superview == nil
        globeTouch.frame = globeButton.convert(globeButton.touchArea, to: view)
        view.bringSubviewToFront(globeTouch)
    }

    @objc private func globeTouched(_ control: UIControl, with event: UIEvent) {
        globeButton.isHighlighted = control.isTracking
        guard let touch = event.touches(for: control)?.first else { return }
        switch touch.phase {
        // iOS may report the same finger-down more than once.
        case .began where touch.timestamp != globePressedAt:
            globePressedAt = touch.timestamp
            // Two kinds of quick taps count at once, without waiting for the finger to lift. One comes when this
            // keyboard is already leaving, and would be cancelled together with it. The other comes right after
            // this keyboard has opened: the user is going through the keyboards, and the next tap is lost if
            // the next keyboard is not there yet.
            isGlobeTapInstant = touch.timestamp - globeTappedAt < Metrics.leavingTime
                || touch.timestamp - appearedAt < Metrics.passingTime
            if isGlobeTapInstant {
                globeTappedAt = touch.timestamp
                advanceToNextInputMode()
            }
        case .ended where !isGlobeTapInstant && touch.timestamp - globePressedAt < Metrics.globeTapTime:
            globeTappedAt = touch.timestamp
        default: break
        }
        // A tap switches to the next keyboard, a long press opens the list.
        if !isGlobeTapInstant { handleInputModeList(from: control, with: event) }
    }

    // MARK: - Layout

    private func buildLayout() {
        globeButton.setSymbol("globe")
        globeButton.accessibilityLabel = String(localized: "Следующая клавиатура")
        globeButton.isUserInteractionEnabled = false
        globeTouch.isExclusiveTouch = true
        globeTouch.addTarget(self, action: #selector(globeTouched(_:with:)), for: .allTouchEvents)
        dictateButton.addTarget(self, action: #selector(dictatePressed), for: .touchDown)
        dictateButton.addTarget(
            self, action: #selector(dictateReleased), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        rowView.onCursorGesture = { [weak self] gesture in self?.moveCursor(gesture) }
        rowView.onKey = { [weak self] key in self?.perform(key) }

        bar.addArrangedSubview(globeButton)
        bar.addArrangedSubview(dictateButton)
        bar.axis = .horizontal

        content.addArrangedSubview(bar)
        content.addArrangedSubview(rowView)
        content.axis = .vertical
        // iOS passes no touches to the fully clear parts of a keyboard, so the gaps between keys need some color.
        content.backgroundColor = UIColor(white: 0.5, alpha: 0.01)
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        view.addSubview(globeTouch)

        // Fill the width on a phone, but stop growing at some point and stay centered.
        let fillWidth = content.widthAnchor.constraint(equalTo: view.widthAnchor)
        fillWidth.priority = .defaultHigh
        self.fillWidth = fillWidth
        let bottom = content.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -metrics.bottom)
        bottom.priority = UILayoutPriority(999)
        self.bottom = bottom
        let height = view.heightAnchor.constraint(equalToConstant: keyboardHeight)
        height.priority = UILayoutPriority(999)
        heightConstraint = height
        // Below required, so hiding the row inside the stack view does not conflict with it.
        let rowHeight = rowView.heightAnchor.constraint(equalToConstant: metrics.height)
        rowHeight.priority = UILayoutPriority(999)
        self.rowHeight = rowHeight
        compactRowWidth = rowView.widthAnchor.constraint(equalToConstant: 0)
        compactRowWidth?.priority = UILayoutPriority(999)

        let globeWidth = globeButton.widthAnchor.constraint(equalToConstant: metrics.keyWidth)
        self.globeWidth = globeWidth
        let barHeight = bar.heightAnchor.constraint(equalToConstant: metrics.height)
        self.barHeight = barHeight
        let top = content.topAnchor.constraint(greaterThanOrEqualTo: view.topAnchor, constant: metrics.top)
        self.top = top
        let maxWidth = content.widthAnchor.constraint(lessThanOrEqualToConstant: metrics.maxWidth)
        self.maxWidth = maxWidth

        NSLayoutConstraint.activate([
            top,
            bottom,
            content.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            maxWidth,
            fillWidth,
            barHeight,
            rowHeight,
            globeWidth,
            height,
        ])
    }

    private var keyboardHeight: CGFloat {
        metrics.total(rows: rowCount)
    }

    private var rowCount: Int {
        if needsPad { return 2 + PadKeys.rows.count }
        return isCompact || !hasKeys ? 1 : 2
    }

    private func reloadSettings() {
        settings = SettingsStore.load()
        // A broken configuration must not take the keyboard away; the app shows what is wrong with it.
        keyLayout = (try? KeyLayout(json: settings.layoutJSON)) ?? .standard
        dictateButton.isCompact = isCompact
        rowHeight?.isActive = !isCompact
        compactRowWidth?.isActive = isCompact
        heightConstraint?.constant = keyboardHeight
        updateKeys()
        render()
    }

    /// Without Full Access there is no microphone, so the keyboard offers typing instead: digits and signs.
    private var needsPad: Bool { !hasFullAccess }
    private var keyRow: [FunctionKey] { needsPad ? PadKeys.bottomRow : settings.keyRow }
    private var isCompact: Bool { settings.layout == .compact && !needsPad }
    private var hasKeys: Bool { needsPad || settings.showKeyRow && !settings.keyRow.isEmpty }

    /// Takes over the system keyboard's sizes for the current width.
    private func applyMetrics() {
        // Before the first layout the view has no width yet; the screen tells what it is going to be.
        var size = view.bounds.size
        if size.width == 0 { size.width = UIScreen.main.bounds.width }
        if view.window == nil { size.height = 0 }
        metrics = keyLayout[position(for: size)]
        top?.constant = metrics.top
        maxWidth?.constant = metrics.maxWidth
        fillWidth?.constant = -2 * metrics.side
        bar.spacing = metrics.spacing
        content.spacing = metrics.lineSpacing
        barHeight?.constant = metrics.height
        rowHeight?.constant = metrics.height
        bottom?.constant = -metrics.bottom
        dictateButton.cornerRadius = metrics.cornerRadius
        globeButton.layer.cornerRadius = metrics.cornerRadius
        globeButton.reach = metrics.spacing / 2
        globeButton.reachLeft = metrics.globeReach
        globeWidth?.constant = metrics.keyWidth
        heightConstraint?.constant = keyboardHeight
    }

    private func position(for size: CGSize) -> KeyPosition {
        if traitCollection.verticalSizeClass == .compact { return .foldedSideways }
        if size.width < 600 { return .folded }
        if size.width >= 800 { return .sideways }
        // Only the system can make the view much taller than it asks to be.
        let ownHeight = keyLayout[.upright].total(rows: rowCount)
        return size.height > max(240, ownHeight + 40) ? .laptop : .upright
    }

    private func updatePad() {
        if needsPad, padRows.isEmpty {
            for (index, keys) in PadKeys.rows.enumerated() {
                let row = KeyRowView()
                row.onCursorGesture = { [weak self] gesture in self?.moveCursor(gesture) }
                row.onKey = { [weak self] key in self?.perform(key) }
                let height = row.heightAnchor.constraint(equalToConstant: metrics.height)
                height.priority = UILayoutPriority(999)
                height.isActive = true
                content.insertArrangedSubview(row, at: 1 + index)
                row.setKeys(keys, uniform: true, globe: nil, metrics: metrics)
                padRows.append((row, height))
            }
        }
        for (index, row) in padRows.enumerated() {
            row.view.isHidden = !needsPad
            row.height.constant = metrics.height
            row.view.setKeys(PadKeys.rows[index], uniform: true, globe: nil, metrics: metrics)
        }
    }

    private func updateKeys() {
        applyMetrics()
        updatePad()
        var globeInRow = (needsPad || settings.globePosition == .second) && !globeButton.isHidden && hasKeys
        guard isCompact else {
            arrange(globeInRow: globeInRow)
            rowView.isHidden = !hasKeys
            return rowView.setKeys(
                keyRow, uniform: false, globe: globeInRow ? globeButton : nil, metrics: metrics)
        }
        // Everything in the line but the dictation button is one key wide.
        let unit = metrics.keyWidth + metrics.spacing
        let total = min(view.bounds.width - 2 * metrics.side, metrics.maxWidth)
        let others = globeButton.isHidden ? 0 : unit
        let keys = FunctionKey.fitting(
            settings.keyRow, width: total - metrics.dictateWidth - metrics.spacing - others,
            keyWidth: metrics.keyWidth, spacing: metrics.spacing)
        if keys.isEmpty { globeInRow = false }
        arrange(globeInRow: globeInRow)
        rowView.setKeys(keys, uniform: true, globe: globeInRow ? globeButton : nil, metrics: metrics)
        compactRowWidth?.constant = CGFloat(keys.count + (globeInRow ? 1 : 0)) * unit - metrics.spacing
        rowView.isHidden = !hasKeys || keys.isEmpty
    }

    /// Puts the buttons in order: the row under the dictation button, or everything in one line with the
    /// dictation button rightmost, under the thumb.
    private func arrange(globeInRow: Bool) {
        let leading: [UIView] = globeInRow ? [] : [globeButton]
        let line = leading + (isCompact ? [rowView, dictateButton] : [dictateButton])
        if bar.arrangedSubviews != line {
            bar.arrangedSubviews.filter { !line.contains($0) }.forEach { $0.removeFromSuperview() }
            for (index, item) in line.enumerated() { bar.insertArrangedSubview(item, at: index) }
        }
        if !isCompact, rowView.superview !== content { content.addArrangedSubview(rowView) }
    }

    /// Follows the host field's keyboard appearance so the key colors match dark keyboards.
    /// While the keyboard is opening, iOS may still report the system's theme and not the app's, so the
    /// first frame goes by the text field. Once open, the keys follow the panel behind them.
    private func updateAppearance(isOpen: Bool) {
        switch textDocumentProxy.keyboardAppearance {
        case .dark where !isOpen: view.overrideUserInterfaceStyle = .dark
        case .light where !isOpen: view.overrideUserInterfaceStyle = .light
        default: view.overrideUserInterfaceStyle = .unspecified
        }
    }

    private func render() {
        switch phase {
        case .idle: dictateButton.apply(.idle)
        case .starting: dictateButton.apply(.starting)
        case .recording:
            dictateButton.apply(
                .recording(elapsed: Date().timeIntervalSince(recordingStartedAt ?? Date()), holding: isHolding))
        case .transcribing: dictateButton.apply(writer?.hasDraft == true ? .refining : .working)
        }
    }

    /// Shows a few words on the dictation button for a moment. The keyboard keeps its height and its keys,
    /// so neither the app nor the user's fingers have to move.
    private func flash(_ message: String) {
        // While dictating, the button's own state matters more.
        guard phase == .idle else { return }
        messageTimer?.invalidate()
        dictateButton.apply(.message(message))
        UIAccessibility.post(notification: .announcement, argument: message)
        messageTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            self?.clearMessage()
        }
    }

    private func clearMessage() {
        messageTimer?.invalidate()
        messageTimer = nil
        render()
    }

    // MARK: - Dictation

    /// Recording starts on touch down, so no words are lost whether the user taps or holds.
    @objc private func dictatePressed() {
        if settings.haptics { haptic.impactOccurred() }
        clearMessage()
        endHold()
        switch phase {
        case .idle:
            startDictation()
            guard phase == .starting else { return }
            pressStartedAt = Date()
            holdTimer = Timer.scheduledTimer(withTimeInterval: Metrics.holdThreshold, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.isHolding = true
                self.render()
            }
        case .starting, .recording: capture.stop()
        case .transcribing:
            live?.cancel()
            job?.cancel()
        }
    }

    @objc private func dictateReleased() {
        let wasHolding = pressStartedAt.map { Date().timeIntervalSince($0) >= Metrics.holdThreshold } ?? false
        endHold()
        guard wasHolding, phase == .starting || phase == .recording else { return }
        if settings.haptics { haptic.impactOccurred() }
        capture.stop()
    }

    private func endHold() {
        holdTimer?.invalidate()
        holdTimer = nil
        pressStartedAt = nil
        isHolding = false
    }

    private func startDictation() {
        reloadSettings()
        guard hasFullAccess else {
            return flash(String(localized: "Нужен полный доступ"))
        }
        guard AVAudioApplication.shared.recordPermission == .granted else {
            return flash(String(localized: "Нет доступа к микрофону"))
        }
        if let problem = DictationPipeline.preflight(settings) { return flash(problem) }

        pcm.removeAll(keepingCapacity: true)
        discardRecording = false
        phase = .starting
        render()
        recording = HistoryStore.startRecording()
        // Read before the first draft appears, because it replaces the selection.
        fieldContext = FieldContext(
            before: textDocumentProxy.documentContextBeforeInput ?? "",
            after: textDocumentProxy.documentContextAfterInput ?? "",
            selected: textDocumentProxy.selectedText ?? "")
        capture.start()
        live = DictationPipeline.makeLiveSession(settings)
        if let live {
            let writer = makeWriter()
            self.writer = writer
            live.onText = { [weak writer] text in writer?.show(text) }
        } else {
            DictationPipeline.warmUp(settings)
        }
    }

    private func captureStarted() {
        guard phase == .starting else { return }
        phase = .recording
        recordingStartedAt = Date()
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, self.phase == .recording, let started = self.recordingStartedAt else { return }
            if Date().timeIntervalSince(started) >= Metrics.maxRecordingSeconds {
                self.capture.stop()
            } else {
                self.render()
            }
        }
        render()
    }

    private func captureDelivered(_ data: Data, level: Float) {
        guard phase == .recording || phase == .starting else { return }
        pcm.append(data)
        live?.append(data)
        recording?.append(data)
        dictateButton.setLevel(level * 8)
    }

    private func captureEnded(_ reason: String) {
        ticker?.invalidate()
        ticker = nil
        guard phase == .starting || phase == .recording else { return }

        recording?.close()
        let isTooShort = PCM.duration(ofInt16: pcm) < 0.3
        if isTooShort, let recording { HistoryStore.delete(recording.id) }

        if discardRecording {
            // The recording stays in the history and is recognized next time.
            pcm.removeAll()
            recording = nil
            dropLiveSession()
            phase = .idle
            return render()
        }
        // An interruption still leaves usable audio; only give up when there is next to none.
        guard !isTooShort else {
            recording = nil
            dropLiveSession()
            phase = .idle
            return flash(reason == "stopped" ? String(localized: "Слишком коротко") : String(localized: "Микрофон недоступен"))
        }
        transcribe()
    }

    /// Finishes the dictation: draft → final transcript → cleaned-up text, each replacing the previous one.
    private func transcribe() {
        phase = .transcribing
        render()
        let audio = pcm
        let current = settings
        let session = live
        let writer = writer ?? makeWriter()
        let field = fieldContext
        let recordingID = recording?.id
        recording = nil
        if let recordingID { HistoryStore.update(recordingID) { $0.claimedAt = Date() } }
        pcm.removeAll(keepingCapacity: false)

        job = Task { [weak self] in
            var message: String?
            do {
                var result = try await DictationPipeline.transcript(pcm16: audio, live: session, settings: current)
                try Task.checkCancellation()
                if result.text.isEmpty {
                    writer.detach()
                    if let recordingID { HistoryStore.setText("", for: recordingID) }
                    if !writer.hasDraft { message = String(localized: "Ничего не распознано") }
                } else {
                    let raw = result.text
                    if result.warning != nil { message = String(localized: "Живой текст не сработал") }
                    if current.cleanupEnabled {
                        if writer.isDetached {
                            // Finish the plain text now; the cleaned one can only go to the history.
                            _ = await writer.commit(raw, raw: raw)
                        } else if current.liveText {
                            writer.show(raw)
                        }
                        let warning = result.warning
                        result = try await DictationPipeline.cleanUp(raw, settings: current, field: field)
                        if result.warning != nil { message = String(localized: "Клинап не сработал") }
                        result.warning = result.warning ?? warning
                        try Task.checkCancellation()
                    }
                    let inserted = await writer.commit(result.text, raw: raw)
                    let isPlaced = !writer.isDetached
                    self?.lastInsertedCount = inserted
                    self?.lastReplacedText = isPlaced ? field.selected : ""
                    if !isPlaced, result.text != raw {
                        result.warning = String(localized: "Текст в поле изменился. Чистый вариант в истории Говоруна")
                        message = String(localized: "Чистый текст в истории")
                    }
                    if let recordingID {
                        HistoryStore.setText(
                            result.text, raw: raw, note: result.warning ?? DictationPipeline.cleanupNote(current),
                            for: recordingID)
                    }
                }
            } catch {
                // Whatever has been shown stays: losing words is worse than keeping a rough draft.
                writer.detach()
                if Task.isCancelled {
                    if let recordingID {
                        HistoryStore.setFailure(String(localized: "Распознавание отменено"), retry: false, for: recordingID)
                    }
                } else {
                    let isTransient = RemoteError.isTransient(error)
                    message = String(localized: "Ошибка, подробности в истории")
                    if let recordingID {
                        HistoryStore.setFailure(error.localizedDescription, retry: isTransient, for: recordingID)
                        if isTransient { message = String(localized: "Нет связи, запись сохранена") }
                    }
                }
            }
            guard let self else { return }
            self.live = nil
            self.writer = nil
            self.phase = .idle
            if let message { self.flash(message) } else { self.render() }
        }
    }

    private func makeWriter() -> LiveTextWriter {
        let proxy = textDocumentProxy
        let lead = settings.smartSpacing ? LiveTextWriter.lead(for: "", after: proxy.documentContextBeforeInput) : ""
        return LiveTextWriter(proxy: proxy, lead: lead)
    }

    /// Stops live recognition and leaves the draft in the field as it is.
    private func dropLiveSession() {
        live?.cancel()
        live = nil
        writer?.detach()
        writer = nil
    }

    /// Recognizes recordings left by a lost connection. Local models are left to the app: if one of them
    /// got the keyboard killed for memory, trying again here would do the same.
    private func recoverRecordings() {
        guard recovery == nil, hasFullAccess, isViewLoaded, view.window != nil, phase == .idle
        else { return }
        let settings = SettingsStore.load()
        guard settings.engine == .cloud else { return }
        recovery = Task { [weak self] in
            // Says nothing when done: a message would cover the dictation button just when it is needed.
            _ = await HistoryStore.recover(settings: settings)
            guard let self, !Task.isCancelled else { return }
            self.recovery = nil
        }
    }

    // MARK: - Cursor

    /// Moves the cursor while a key is held, like holding Space on the system keyboard.
    private func moveCursor(_ gesture: UILongPressGestureRecognizer) {
        let point = gesture.location(in: view)
        switch gesture.state {
        case .began:
            writer?.detach()
            lastInsertedCount = 0
            cursorOrigin = point
            cursor = makeCursorPad()
            if settings.haptics { haptic.impactOccurred() }
            UIView.animate(withDuration: 0.15) { self.content.alpha = 0.4 }
        case .changed:
            let characters = Int((point.x - cursorOrigin.x) / CursorPad.pointsPerCharacter)
            let lines = Int((point.y - cursorOrigin.y) / CursorPad.pointsPerLine)
            guard characters != 0 || lines != 0 else { return }
            cursorOrigin.x += CGFloat(characters) * CursorPad.pointsPerCharacter
            cursorOrigin.y += CGFloat(lines) * CursorPad.pointsPerLine
            var offset = cursor?.move(characters: characters, lines: lines) ?? 0
            if offset == 0 {
                // The host reports only nearby text; at its edge, read the next part.
                cursor = makeCursorPad()
                offset = cursor?.move(characters: characters, lines: lines) ?? 0
            }
            if offset != 0 { textDocumentProxy.adjustTextPosition(byCharacterOffset: offset) }
        default:
            endCursor()
        }
    }

    private func endCursor() {
        guard cursor != nil else { return }
        cursor = nil
        UIView.animate(withDuration: 0.15) { self.content.alpha = 1 }
    }

    private func makeCursorPad() -> CursorPad {
        // Body text is about 8.3 pt per character, in a field a little narrower than the screen.
        CursorPad(
            before: textDocumentProxy.documentContextBeforeInput ?? "",
            after: textDocumentProxy.documentContextAfterInput ?? "",
            charactersPerLine: Int((view.bounds.width - 70) / 8.3))
    }

    // MARK: - Function keys

    private func perform(_ key: FunctionKey) {
        if settings.haptics { haptic.impactOccurred() }
        let proxy = textDocumentProxy
        // Typing would replace the draft, so settle it first.
        if key.kind != .globe, key.kind != .dismiss { writer?.detach() }
        let undoCount = lastInsertedCount
        // Any manual edit moves the text, so the remembered dictation length stops being valid.
        lastInsertedCount = 0

        switch key.kind {
        case .text: proxy.insertText(key.text)
        case .space: proxy.insertText(" ")
        case .backspace: proxy.deleteBackward()
        case .deleteWord: deleteWord()
        case .returnKey: proxy.insertText("\n")
        case .cursorLeft: proxy.adjustTextPosition(byCharacterOffset: -1)
        case .cursorRight: proxy.adjustTextPosition(byCharacterOffset: 1)
        case .paste:
            if let text = UIPasteboard.general.string, !text.isEmpty {
                proxy.insertText(text)
            } else {
                flash(String(localized: "Буфер обмена пуст"))
            }
        case .undoDictation:
            if undoCount > 0 {
                for _ in 0..<undoCount { proxy.deleteBackward() }
                if !lastReplacedText.isEmpty { proxy.insertText(lastReplacedText) }
            } else {
                flash(String(localized: "Нечего отменить"))
            }
        case .globe: advanceToNextInputMode()
        case .dismiss: dismissKeyboard()
        }
    }

    /// Deletes back through trailing spaces and then one word.
    private func deleteWord() {
        let proxy = textDocumentProxy
        guard let before = proxy.documentContextBeforeInput, !before.isEmpty else {
            return proxy.deleteBackward()
        }
        var count = 0
        var seenWord = false
        for character in before.reversed() {
            if character.isWhitespace {
                if seenWord { break }
            } else {
                seenWord = true
            }
            count += 1
        }
        for _ in 0..<max(count, 1) { proxy.deleteBackward() }
    }
}
