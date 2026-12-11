import UIKit

@MainActor
final class AgentReaderView: UITextView, UITextViewDelegate {
    var onScroll: ((Bool) -> Void)?
    private var screen: String?
    private var agentName = ""
    private var tone: Tone = .ruby
    /// Místo nahoře pod výřezem rozbitého rohu, ať začátek konverzace není schovaný.
    var topClearance: CGFloat = 0 {
        didSet {
            guard topClearance != oldValue else { return }
            textContainerInset.top = 10 + topClearance
            if followEnd { setNeedsLayout() }
        }
    }
    private var expanded = Set<Int>()
    private var pending: String?
    private var rendering = false
    private var followEnd = true
    private var styleKey = ""
    private var lastSize: CGSize = .zero

    init() {
        super.init(frame: .zero, textContainer: nil)
        translatesAutoresizingMaskIntoConstraints = false
        isEditable = false
        alwaysBounceVertical = true
        textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 24, right: 8)
        backgroundColor = .clear
        accessibilityLabel = "Čtení konverzace"
        delegate = self
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) se nepoužívá") }

    func reset() {
        screen = nil
        pending = nil
        expanded.removeAll()
        followEnd = true
        attributedText = nil
    }

    func show(_ value: String, agent: String, tone: Tone) {
        self.tone = tone
        let theme = Theme.palette(for: tone)
        let key = "\(theme.id)-\(Preferences.shared.fontSize)-\(traitCollection.preferredContentSizeCategory.rawValue)"
        if styleKey == key, agentName == agent, screen == value { pending = nil; return }
        let styleChanged = styleKey != key || agentName != agent
        styleKey = key
        agentName = agent
        if !followEnd && !styleChanged { pending = value; return }
        if screen != value { expanded.removeAll() }
        screen = value
        pending = nil
        render()
    }

    func goToEnd() {
        followEnd = true
        if let pending { screen = pending; self.pending = nil; expanded.removeAll(); render() }
        else { alignEnd() }
        onScroll?(false)
    }

    private func alignEnd() {
        layoutIfNeeded()
        let bottom = max(-adjustedContentInset.top, contentSize.height - bounds.height + adjustedContentInset.bottom)
        setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != lastSize else { return }
        lastSize = bounds.size
        if followEnd && screen != nil { alignEnd() }
    }

    private func render() {
        rendering = true
        defer { rendering = false }
        let theme = Theme.palette(for: tone)
        backgroundColor = .clear
        indicatorStyle = theme.isDark ? .white : .black
        tintColor = theme.accent
        linkTextAttributes = [.foregroundColor: theme.accent, .underlineStyle: 0]
        let size = CGFloat(Preferences.shared.fontSize) + 3
        let metrics = UIFontMetrics(forTextStyle: .body)
        let body = metrics.scaledFont(for: .systemFont(ofSize: size))
        let strong = metrics.scaledFont(for: .systemFont(ofSize: size, weight: .semibold))
        let code = metrics.scaledFont(for: .monospacedSystemFont(ofSize: max(12, size - 2), weight: .regular))
        let caption = UIFont.preferredFont(forTextStyle: .caption1)
        let output = NSMutableAttributedString(string: "")
        func add(_ text: String, font: UIFont, color: UIColor, space: CGFloat, link: URL? = nil) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 3
            paragraph.paragraphSpacing = space
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
            if let link { attributes[.link] = link }
            output.append(NSAttributedString(string: text + "\n", attributes: attributes))
        }

        for (index, block) in AgentScreen.blocks(screen ?? "").enumerated() {
            switch block.style {
            case .question, .answer:
                let question = block.style == .question
                add(question ? "Ty" : agentName, font: caption, color: question ? theme.accent : theme.secondaryText, space: 3)
                add(block.text, font: question ? strong : body, color: theme.foreground, space: 12)
            case .text:
                add(block.text, font: body, color: theme.foreground, space: 9)
            case .code:
                add(block.text.trimmingCharacters(in: .newlines), font: code, color: theme.foreground, space: 9)
            case .status:
                add(block.text, font: caption, color: theme.secondaryText, space: 8)
            case .tool:
                let open = expanded.contains(index)
                let count = block.text.components(separatedBy: "\n").count
                let label = open ? "▾ Skrýt výpis" : "▸ Výpis nástroje (\(count))"
                add(label, font: UIFont.preferredFont(forTextStyle: .subheadline), color: theme.accent, space: 6,
                    link: URL(string: "mmcli-reader://detail/\(index)"))
                if open { add(block.text, font: code, color: theme.foreground, space: 10) }
            }
        }
        let oldOffset = contentOffset
        attributedText = output
        if followEnd { alignEnd() }
        else { layoutIfNeeded(); setContentOffset(oldOffset, animated: false) }
    }

    func textView(_ textView: UITextView, shouldInteractWith URL: URL, in characterRange: NSRange,
                  interaction: UITextItemInteraction) -> Bool {
        guard URL.scheme == "mmcli-reader", let index = Int(URL.lastPathComponent) else { return false }
        if expanded.contains(index) { expanded.remove(index) } else { expanded.insert(index) }
        followEnd = false
        render()
        onScroll?(true)
        return false
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !rendering, isDragging || isDecelerating else { return }
        followEnd = contentOffset.y + bounds.height >= contentSize.height + adjustedContentInset.bottom - 20
        onScroll?(!followEnd)
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        if followEnd && pending != nil { goToEnd() }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate && followEnd && pending != nil { goToEnd() }
    }
}
