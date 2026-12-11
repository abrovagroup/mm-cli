import PhotosUI
import UIKit

/// Okno pro delší zprávu (hlavně pro Clauda): běžná klávesnice s opravami a diktováním,
/// fotky z telefonu se nahrají na Mac a do zprávy se vloží jejich cesta.
/// Neodeslaný text zůstane jako koncept.
final class ComposerViewController: UIViewController, UITextViewDelegate, PHPickerViewControllerDelegate {
    /// Text a jestli ho i odeslat (Enter).
    var onSend: ((String, Bool) -> Void)?
    /// Nahraje soubor na Mac, výsledek je cesta.
    var uploader: ((Data, String, @escaping (Result<String, Error>) -> Void) -> Void)?

    private let targetTitle: String
    private let theme: TerminalTheme
    private let textView = UITextView()
    private let placeholder = UILabel()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private let sendButton = UIButton(type: .system)
    private let photoButton = UIButton(type: .system)
    private let historyButton = UIButton(type: .system)
    private let returnButton = UIButton(type: .system)
    private var uploadsInFlight = 0 { didSet { refreshPhotoButton() } }
    private var sent = false

    private static let draftKey = "composerDraft"

    init(targetTitle: String, tone: Tone) {
        self.targetTitle = targetTitle
        theme = Theme.palette(for: tone)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .pageSheet
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(title: "Odeslat", action: #selector(send), input: "\r", modifierFlags: .command)]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if #available(iOS 26.0, *) {
            view.backgroundColor = .clear
        } else {
            view.backgroundColor = theme.background
        }
        overrideUserInterfaceStyle = theme.userInterfaceStyle
        view.tintColor = theme.accent

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)), for: .normal)
        closeButton.tintColor = theme.secondaryText
        closeButton.backgroundColor = theme.fill
        closeButton.layer.cornerRadius = 18
        closeButton.accessibilityLabel = "Zavřít, text zůstane jako koncept"
        closeButton.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)

        sendButton.translatesAutoresizingMaskIntoConstraints = false
        sendButton.setImage(UIImage(systemName: "arrow.up", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .bold)), for: .normal)
        sendButton.tintColor = .white
        sendButton.backgroundColor = theme.accentFill
        sendButton.layer.cornerRadius = 18
        sendButton.accessibilityLabel = "Odeslat"
        sendButton.addTarget(self, action: #selector(send), for: .touchUpInside)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = "Zpráva"
        titleLabel.font = UIFont.systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = theme.foreground
        titleLabel.textAlignment = .center
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.text = "do relace \(targetTitle)"
        subtitleLabel.font = UIFont.systemFont(ofSize: 13, weight: .regular)
        subtitleLabel.textColor = theme.secondaryText
        subtitleLabel.textAlignment = .center
        subtitleLabel.lineBreakMode = .byTruncatingMiddle

        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.backgroundColor = .clear
        textView.textColor = theme.foreground
        textView.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: UIFont.systemFont(ofSize: 17))
        textView.adjustsFontForContentSizeCategory = true
        textView.keyboardAppearance = theme.keyboardAppearance
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.smartInsertDeleteType = .no
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        textView.alwaysBounceVertical = true
        textView.keyboardDismissMode = .interactive
        textView.delegate = self
        textView.text = UserDefaults.standard.string(forKey: ComposerViewController.draftKey) ?? ""

        placeholder.translatesAutoresizingMaskIntoConstraints = false
        placeholder.text = "Napiš, co má Claude udělat, nebo příkaz pro terminál…"
        placeholder.font = textView.font
        placeholder.textColor = theme.tertiaryText
        placeholder.numberOfLines = 0
        placeholder.isUserInteractionEnabled = false

        configureToolButton(photoButton, symbol: "photo.on.rectangle", title: "Fotka")
        photoButton.accessibilityHint = "Nahraje fotku na Mac a vloží do zprávy cestu k ní"
        photoButton.addAction(UIAction { [weak self] _ in self?.pickPhoto() }, for: .touchUpInside)
        configureToolButton(historyButton, symbol: "clock.arrow.circlepath", title: "Nedávné")
        historyButton.showsMenuAsPrimaryAction = true
        historyButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            MainActor.assumeIsolated { completion(self?.historyMenu() ?? []) }
        }])
        configureToolButton(returnButton, symbol: "return", title: "Odeslat Enterem")
        returnButton.changesSelectionAsPrimaryAction = true
        returnButton.isSelected = Preferences.shared.composerSendsReturn
        returnButton.accessibilityHint = "Zapnuté: zpráva se i odešle. Vypnuté: jen se vloží do terminálu."
        returnButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Preferences.shared.composerSendsReturn = self.returnButton.isSelected
            self.refreshReturnButton()
            Haptics.select()
        }, for: .primaryActionTriggered)
        refreshReturnButton()

        let tools = UIStackView(arrangedSubviews: [photoButton, historyButton, UIView(), returnButton])
        tools.translatesAutoresizingMaskIntoConstraints = false
        tools.axis = .horizontal
        tools.spacing = 8
        tools.alignment = .center

        for subview in [closeButton, titleLabel, subtitleLabel, sendButton, textView, placeholder, tools] {
            view.addSubview(subview)
        }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            closeButton.topAnchor.constraint(equalTo: safe.topAnchor, constant: 18),
            closeButton.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            closeButton.widthAnchor.constraint(equalToConstant: 36),
            closeButton.heightAnchor.constraint(equalToConstant: 36),
            sendButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            sendButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            sendButton.widthAnchor.constraint(equalToConstant: 36),
            sendButton.heightAnchor.constraint(equalToConstant: 36),
            titleLabel.topAnchor.constraint(equalTo: closeButton.topAnchor, constant: -1),
            titleLabel.leadingAnchor.constraint(equalTo: closeButton.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -12),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),

            textView.topAnchor.constraint(equalTo: closeButton.bottomAnchor, constant: 16),
            textView.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 18),
            textView.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -18),
            textView.bottomAnchor.constraint(equalTo: tools.topAnchor, constant: -8),
            placeholder.topAnchor.constraint(equalTo: textView.topAnchor, constant: 8),
            placeholder.leadingAnchor.constraint(equalTo: textView.leadingAnchor, constant: 5),
            placeholder.trailingAnchor.constraint(equalTo: textView.trailingAnchor, constant: -5),

            tools.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            tools.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            tools.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -10),
            tools.heightAnchor.constraint(equalToConstant: 38),
        ])
        refresh()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        DeadZone.avoid(in: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        textView.becomeFirstResponder()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let text = sent ? "" : textView.text ?? ""
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            UserDefaults.standard.removeObject(forKey: ComposerViewController.draftKey)
        } else {
            UserDefaults.standard.set(text, forKey: ComposerViewController.draftKey)
        }
    }

    private func configureToolButton(_ button: UIButton, symbol: String, title: String) {
        var configuration = UIButton.Configuration.gray()
        configuration.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        configuration.title = title
        configuration.imagePadding = 6
        configuration.cornerStyle = .capsule
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 14)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var updated = attributes
            updated.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
            return updated
        }
        button.configuration = configuration
        button.tintColor = theme.foreground
    }

    private func refreshReturnButton() {
        guard var configuration = returnButton.configuration else { return }
        let on = returnButton.isSelected
        configuration.image = UIImage(systemName: on ? "checkmark.circle.fill" : "circle",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        configuration.baseForegroundColor = on ? theme.accent : theme.secondaryText
        returnButton.configuration = configuration
    }

    private func refreshPhotoButton() {
        guard var configuration = photoButton.configuration else { return }
        configuration.showsActivityIndicator = uploadsInFlight > 0
        configuration.title = uploadsInFlight > 0 ? "Nahrávám…" : "Fotka"
        photoButton.configuration = configuration
        photoButton.isEnabled = uploadsInFlight == 0
    }

    private func refresh() {
        let empty = textView.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        placeholder.isHidden = !textView.text.isEmpty
        sendButton.isEnabled = !empty
        sendButton.alpha = empty ? 0.35 : 1
    }

    func textViewDidChange(_ textView: UITextView) {
        refresh()
    }

    @objc private func send() {
        let text = textView.text ?? ""
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        Preferences.shared.remember(message: text)
        sent = true
        Haptics.success()
        onSend?(text, Preferences.shared.composerSendsReturn)
        dismiss(animated: true)
    }

    // MARK: Historie

    private func historyMenu() -> [UIMenuElement] {
        let history = Preferences.shared.composerHistory
        guard !history.isEmpty else {
            return [UIAction(title: "Zatím nic", attributes: .disabled) { _ in }]
        }
        let items: [UIMenuElement] = history.prefix(12).map { message in
            let line = message.replacingOccurrences(of: "\n", with: " ")
            let title = line.count > 60 ? String(line.prefix(60)) + "…" : line
            return UIAction(title: title) { [weak self] _ in
                guard let self else { return }
                self.textView.text = message
                self.refresh()
            }
        }
        let clear = UIAction(title: "Smazat historii", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
            Preferences.shared.clearHistory()
        }
        return [UIMenu(options: .displayInline, children: items), UIMenu(options: .displayInline, children: [clear])]
    }

    // MARK: Fotky

    private func pickPhoto() {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 4
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        if let sheet = picker.sheetPresentationController { DeadZone.applyDetents(to: sheet, in: view, medium: true) }
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        for result in results where result.itemProvider.canLoadObject(ofClass: UIImage.self) {
            uploadsInFlight += 1
            result.itemProvider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
                let image = object as? UIImage
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.upload(image.flatMap(ComposerViewController.jpegData)) }
                }
            }
        }
    }

    private func upload(_ data: Data?) {
        guard let data, let uploader else {
            uploadsInFlight -= 1
            showError("Fotku se nepodařilo načíst.")
            return
        }
        uploader(data, "foto.jpg") { [weak self] result in
            guard let self else { return }
            self.uploadsInFlight -= 1
            switch result {
            case .success(let path):
                self.insert(path + " ")
                Haptics.success()
            case .failure(let error):
                self.showError(error.localizedDescription)
            }
        }
    }

    private func insert(_ text: String) {
        if let range = textView.selectedTextRange {
            textView.replace(range, withText: text)
        } else {
            textView.text.append(text)
        }
        refresh()
    }

    private func showError(_ message: String) {
        Haptics.warning()
        let alert = UIAlertController(title: "Fotka se nenahrála", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    /// Fotka zmenšená na nejvýš 2048 bodů na delší straně, JPEG.
    static func jpegData(_ image: UIImage) -> Data? {
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return nil }
        let scale = min(1, 2048 / longest)
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return rendered.jpegData(compressionQuality: 0.82)
    }
}
