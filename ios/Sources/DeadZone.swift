import SwiftUI
import UIKit

/// Rozbitý roh displeje: místo vlevo nahoře (u telefonu drženého na výšku), kde nesmí nic být.
/// Velikost si uživatel vyznačí v Nastavení. Na šířku se roh přepočítá podle otočení telefonu.
@MainActor
enum DeadZone {
    nonisolated static let defaultWidth = 0.5
    /// Výchozí výška: stavový řádek a řádek, kde dřív byly karty.
    nonisolated static let defaultHeight: CGFloat = 116
    static let minimumSize = CGSize(width: 60, height: 60)

    static var isEnabled: Bool { Preferences.shared.deadZoneEnabled }

    /// Velikost rohu na výšku pro displej dané šířky (na výšku).
    static func portraitSize(portraitWidth: CGFloat) -> CGSize {
        let prefs = Preferences.shared
        let height = prefs.deadZoneHeight > 0 ? CGFloat(prefs.deadZoneHeight) : defaultHeight
        return CGSize(width: (portraitWidth * CGFloat(prefs.deadZoneWidth)).rounded(), height: height)
    }

    /// Roh v souřadnicích okna pro dané otočení. Bez rozbitého rohu `.zero`.
    static func rect(in size: CGSize, orientation: UIInterfaceOrientation) -> CGRect {
        guard isEnabled, size.width > 0, size.height > 0 else { return .zero }
        let zone = portraitSize(portraitWidth: min(size.width, size.height))
        switch orientation {
        case .landscapeLeft:
            // Horní hrana telefonu je vpravo: roh je vpravo nahoře.
            return CGRect(x: size.width - zone.height, y: 0, width: zone.height, height: zone.width)
        case .landscapeRight:
            // Horní hrana telefonu je vlevo: roh je vlevo dole.
            return CGRect(x: 0, y: size.height - zone.width, width: zone.height, height: zone.width)
        case .portraitUpsideDown:
            return CGRect(x: size.width - zone.width, y: size.height - zone.height, width: zone.width, height: zone.height)
        default:
            return CGRect(origin: .zero, size: zone)
        }
    }

    /// Nejvyšší výška listu (sheet), aby jeho horní okraj nezasahoval do rohu.
    static func maximumSheetHeight(in view: UIView) -> CGFloat? {
        guard isEnabled, let scene = view.window?.windowScene else { return nil }
        let bounds = view.window?.bounds ?? view.bounds
        let zone = rect(in: bounds.size, orientation: scene.interfaceOrientation)
        guard zone.minY <= 0, zone.height > 0 else { return nil }
        let bottomInset = view.window?.safeAreaInsets.bottom ?? 0
        return bounds.height - bottomInset - zone.maxY - 10
    }

    /// Odsadí obsah okna (listu) pod rozbitý roh, když okno do rohu zasahuje. iOS totiž list
    /// s klávesnicí sám zvětší na celou výšku, i když jeho detent je nižší.
    static func avoid(in controller: UIViewController) {
        let view = controller.view!
        guard let window = view.window, let scene = window.windowScene else { return }
        let zone = rect(in: window.bounds.size, orientation: scene.interfaceOrientation)
        let frame = view.convert(view.bounds, to: window)
        var extra: CGFloat = 0
        if zone.height > 0, zone.minY <= 0, zone.maxY > frame.minY,
           zone.maxX > frame.minX, zone.minX < frame.maxX {
            let base = view.safeAreaInsets.top - controller.additionalSafeAreaInsets.top
            extra = max(0, (zone.maxY - frame.minY + 6 - base).rounded())
        }
        if controller.additionalSafeAreaInsets.top != extra {
            controller.additionalSafeAreaInsets.top = extra
        }
    }

    /// Detenty listu tak, aby list zůstal pod rozbitým rohem.
    static func applyDetents(to sheet: UISheetPresentationController, in view: UIView, medium: Bool) {
        let limit = maximumSheetHeight(in: view)
        var detents: [UISheetPresentationController.Detent] = []
        if medium { detents.append(.medium()) }
        if let limit {
            detents.append(.custom(identifier: .init("belowDeadZone")) { context in
                min(context.maximumDetentValue, limit)
            })
        } else {
            detents.append(.large())
        }
        sheet.detents = detents
    }
}

/// Vyznačení rozbitého rohu: obdélník od levého horního rohu, za kolečko se táhne,
/// dokud nepřekryje rozbité místo.
final class DeadZoneEditorViewController: UIViewController {
    var onDone: (() -> Void)?

    private let atmosphere = AtmosphereView()
    private let zone = UIView()
    private let stripes = CAShapeLayer()
    private let handle = Glass.panel(cornerRadius: 26, interactive: true)
    private let handleIcon = UIImageView()
    private let titleLabel = UILabel()
    private let bodyLabel = UILabel()
    private let resetButton = UIButton(type: .system)
    private let doneButton = UIButton(type: .system)
    private var size = CGSize.zero
    private var dragStart = CGSize.zero

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }
    override var prefersStatusBarHidden: Bool { false }
    override var preferredStatusBarStyle: UIStatusBarStyle { Theme.current.statusBarStyle }

    override func viewDidLoad() {
        super.viewDidLoad()
        let theme = Theme.current
        overrideUserInterfaceStyle = theme.userInterfaceStyle
        atmosphere.frame = view.bounds
        atmosphere.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(atmosphere)

        zone.backgroundColor = Theme.offline.withAlphaComponent(0.16)
        zone.layer.borderColor = Theme.offline.withAlphaComponent(0.9).cgColor
        zone.layer.borderWidth = 2
        zone.layer.cornerRadius = 18
        zone.layer.maskedCorners = [.layerMaxXMaxYCorner]
        zone.layer.cornerCurve = .continuous
        zone.clipsToBounds = true
        stripes.strokeColor = Theme.offline.withAlphaComponent(0.28).cgColor
        stripes.lineWidth = 6
        zone.layer.addSublayer(stripes)
        view.addSubview(zone)

        handleIcon.translatesAutoresizingMaskIntoConstraints = false
        handleIcon.image = UIImage(systemName: "arrow.up.left.and.arrow.down.right",
                                   withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .bold))
        handleIcon.tintColor = theme.foreground
        handle.contentView.addSubview(handleIcon)
        handle.translatesAutoresizingMaskIntoConstraints = true
        handle.frame.size = CGSize(width: 52, height: 52)
        handle.isAccessibilityElement = true
        handle.accessibilityLabel = "Velikost rozbitého rohu"
        handle.accessibilityHint = "Táhni, dokud obdélník nepřekryje rozbité místo"
        handle.accessibilityTraits = .adjustable
        view.addSubview(handle)
        NSLayoutConstraint.activate([
            handleIcon.centerXAnchor.constraint(equalTo: handle.contentView.centerXAnchor),
            handleIcon.centerYAnchor.constraint(equalTo: handle.contentView.centerYAnchor),
        ])
        handle.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged(_:))))

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = "Rozbitý roh"
        titleLabel.font = Theme.titleFont(size: 30)
        titleLabel.textColor = theme.foreground
        bodyLabel.translatesAutoresizingMaskIntoConstraints = false
        bodyLabel.text = "Táhni kolečkem, dokud červená plocha nepřekryje rozbité místo. Nebudou tam žádná tlačítka a horní okraj oken zůstane pod ním."
        bodyLabel.font = UIFont.systemFont(ofSize: 16)
        bodyLabel.textColor = theme.secondaryText
        bodyLabel.numberOfLines = 0

        var reset = UIButton.Configuration.gray()
        reset.title = "Výchozí"
        reset.cornerStyle = .capsule
        reset.baseForegroundColor = theme.foreground
        reset.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 22, bottom: 14, trailing: 22)
        resetButton.configuration = reset
        resetButton.addAction(UIAction { [weak self] _ in self?.reset() }, for: .touchUpInside)
        var done = UIButton.Configuration.filled()
        done.title = "Hotovo"
        done.cornerStyle = .capsule
        done.baseBackgroundColor = theme.accentFill
        done.baseForegroundColor = .white
        done.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 28, bottom: 14, trailing: 28)
        doneButton.configuration = done
        doneButton.addAction(UIAction { [weak self] _ in self?.finish() }, for: .touchUpInside)

        let buttons = UIStackView(arrangedSubviews: [resetButton, doneButton])
        buttons.translatesAutoresizingMaskIntoConstraints = false
        buttons.axis = .horizontal
        buttons.spacing = 12
        buttons.distribution = .fillEqually
        for subview in [titleLabel, bodyLabel, buttons] as [UIView] { view.addSubview(subview) }
        let margins = view.layoutMarginsGuide
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: margins.leadingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(equalTo: margins.trailingAnchor, constant: -8),
            bodyLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            bodyLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            bodyLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            bodyLabel.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -28),
            buttons.leadingAnchor.constraint(equalTo: margins.leadingAnchor, constant: 8),
            buttons.trailingAnchor.constraint(equalTo: margins.trailingAnchor, constant: -8),
            buttons.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        atmosphere.set(tone: Theme.activeTone, dark: Theme.isDark, animated: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if atmosphere.bounds.width > 0 { atmosphere.set(tone: Theme.activeTone, dark: Theme.isDark, animated: false) }
        layoutZone()
    }

    private func layoutZone() {
        let bounds = view.bounds
        guard bounds.width > 0 else { return }
        if size == .zero { size = DeadZone.portraitSize(portraitWidth: min(bounds.width, bounds.height)) }
        size.width = min(max(size.width, DeadZone.minimumSize.width), bounds.width - 40)
        size.height = min(max(size.height, DeadZone.minimumSize.height), bounds.height * 0.6)
        zone.frame = CGRect(origin: .zero, size: size)
        handle.center = CGPoint(x: size.width, y: size.height)
        let path = UIBezierPath()
        var x: CGFloat = -size.height
        while x < size.width {
            path.move(to: CGPoint(x: x, y: size.height))
            path.addLine(to: CGPoint(x: x + size.height, y: 0))
            x += 18
        }
        stripes.path = path.cgPath
        stripes.frame = zone.bounds
        handle.accessibilityValue = "\(Int(size.width)) na \(Int(size.height)) bodů"
    }

    @objc private func dragged(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            dragStart = size
            Haptics.tap()
        case .changed:
            let move = gesture.translation(in: view)
            size = CGSize(width: dragStart.width + move.x, height: dragStart.height + move.y)
            layoutZone()
        case .ended, .cancelled:
            Haptics.select()
        default:
            break
        }
    }

    override func accessibilityIncrement() { size.width += 10; size.height += 10; layoutZone() }
    override func accessibilityDecrement() { size.width -= 10; size.height -= 10; layoutZone() }

    private func reset() {
        Haptics.tap()
        size = CGSize(width: (view.bounds.width * DeadZone.defaultWidth).rounded(), height: DeadZone.defaultHeight)
        Motion.spring(0.4, damping: 0.85, { self.layoutZone() })
    }

    private func finish() {
        let prefs = Preferences.shared
        prefs.deadZoneWidth = Double(size.width / max(view.bounds.width, 1))
        prefs.deadZoneHeight = Double(size.height)
        prefs.deadZoneEnabled = true
        Haptics.success()
        dismiss(animated: true) { [onDone] in onDone?() }
    }
}

/// Okno se SwiftUI obsahem, které nikdy nezobrazí obsah v rozbitém rohu.
final class ProtectedHostingController<Content: View>: UIHostingController<Content> {
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        DeadZone.avoid(in: self)
    }
}
