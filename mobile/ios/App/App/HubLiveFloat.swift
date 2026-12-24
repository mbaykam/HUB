import Combine
import SwiftUI
import UIKit
import HubNative

/// Goes behind Home once: tells the live connection which HUB to use and
/// brings up the small window over every page.
struct HubLiveScreenAnchor: UIViewRepresentable {
    let api: HubConversationAPI?
    let calling: Bool

    func makeUIView(context: Context) -> HubLiveAnchorView { HubLiveAnchorView() }
    func updateUIView(_ view: HubLiveAnchorView, context: Context) {
        // Not during a SwiftUI update.
        DispatchQueue.main.async {
            HubLiveScreenLink.shared.use(api)
            view.calling = calling
        }
    }
}

final class HubLiveAnchorView: UIView {
    var calling = false { didSet { float?.calling = calling } }
    private var float: HubLiveFloatWindow?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        isUserInteractionEnabled = false
        guard let scene = window?.windowScene else { float?.isHidden = true; float = nil; return }
        if float == nil { float = HubLiveFloatWindow(scene: scene, under: self); float?.calling = calling }
        #if DEBUG && targetEnvironment(simulator)
        HubLiveScreenSample.startIfAsked()
        #endif
    }
}

/// A window of its own, so it lies over pages and sheets alike. Touches
/// outside the small panel go to the app as if it were not there.
@MainActor
final class HubLiveFloatWindow: UIWindow {
    var calling = false { didSet { if calling != oldValue { place(animated: true) } } }
    private let link = HubLiveScreenLink.shared
    private let shape = HubLiveFloatShape()
    private let panel: UIView
    private weak var anchor: UIView?
    private var corner: HubFloatingPlace.Corner
    private var keyboard = CGRect.zero
    private var moving = false
    private var shown = false
    private var subscriptions: Set<AnyCancellable> = []
    private static let cornerKey = "hub.live.corner"

    init(scene: UIWindowScene, under anchor: UIView) {
        self.anchor = anchor
        corner = UserDefaults.standard.string(forKey: Self.cornerKey).flatMap { HubFloatingPlace.Corner(rawValue: $0) } ?? .topRight
        let host = UIHostingController(rootView: HubLiveFloatView(shape: shape))
        host.view.backgroundColor = .clear
        if #available(iOS 16.4, *) { host.safeAreaRegions = [] }
        panel = host.view
        super.init(windowScene: scene)
        windowLevel = .normal + 1
        backgroundColor = .clear
        overrideUserInterfaceStyle = .dark
        let root = UIViewController()
        root.view.backgroundColor = .clear
        rootViewController = root
        root.addChild(host)
        root.view.addSubview(panel)
        host.didMove(toParent: root)
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.35
        panel.layer.shadowRadius = 12
        panel.layer.shadowOffset = CGSize(width: 0, height: 4)
        let drag = UIPanGestureRecognizer(target: self, action: #selector(dragged))
        drag.maximumNumberOfTouches = 1
        panel.addGestureRecognizer(drag)
        isHidden = true

        // After the change, when the new value can be read.
        link.$floating.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refresh() }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification).sink { [weak self] note in
            guard let self, let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            self.keyboard = frame.minY >= UIScreen.main.bounds.maxY ? .zero : frame
            self.place(animated: true)
        }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification).sink { [weak self] _ in
            self?.keyboard = .zero
            self?.place(animated: true)
        }.store(in: &subscriptions)
        // Pages, message fields and rotations come and go without a word.
        Timer.publish(every: 0.7, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            guard let self, self.shown || self.link.floating.shown != nil else { return }
            self.refresh()
        }.store(in: &subscriptions)
    }
    required init?(coder: NSCoder) { fatalError("Use init(scene:under:)") }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { shown && panel.frame.contains(point) }
    /// The app keeps its keyboard and its status bar.
    override var canBecomeKey: Bool { false }

    private func refresh() {
        let work = HubLiveScreen.open == nil ? link.floating.shown : nil
        link.want(work.flatMap(HubLiveFloatView.source).map { HubLiveScreenLink.Want(source: $0, full: false) }, for: .float)
        guard (work != nil) != shown else { if shown, !moving { place(animated: true) }; return }
        shown = work != nil
        if shown {
            isHidden = false
            place(animated: false)
            panel.alpha = 0
            panel.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        }
        UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            self.panel.alpha = self.shown ? 1 : 0
            self.panel.transform = .identity
        } completion: { _ in if !self.shown { self.isHidden = true } }
    }

    /// Below the page's own buttons and above everything at the bottom.
    private var free: CGRect {
        var insets = safeAreaInsets
        insets.top += 48
        return bounds.inset(by: insets)
    }
    private var avoid: [CGRect] {
        var taken = [CGRect(x: 0, y: free.maxY - 84, width: bounds.width, height: 84)]
        if !keyboard.isEmpty { taken.append(convert(keyboard, from: nil)) }
        if let page = anchor?.window { Self.fields(in: page.rootViewController?.presentedViewController?.view ?? page, of: page, into: &taken) }
        guard calling else { return taken }
        // The call bar sits right above whatever is lowest on the page.
        return taken.map { CGRect(x: $0.minX, y: $0.minY - 76, width: $0.width, height: $0.height + 76) }
    }
    /// Fields to write a line or two in; a whole page of text is not one.
    private static func fields(in view: UIView, of page: UIWindow, into found: inout [CGRect]) {
        guard !view.isHidden, view.alpha > 0.01 else { return }
        if view is UITextView || view is UITextField {
            let frame = view.convert(view.bounds, to: page).insetBy(dx: -8, dy: -12)
            if frame.height < page.bounds.height * 0.45, frame.intersects(page.bounds) { found.append(frame) }
            return
        }
        for child in view.subviews { fields(in: child, of: page, into: &found) }
    }

    private func place(animated: Bool) {
        guard shown, !moving else { return }
        let area = free, taken = avoid, research = link.floating.shown?.kind == .research
        let full = CGSize(width: research ? 220 : 192, height: research ? 132 : 150)
        let line = HubFloatingPlace.needsPill(height: full.height, area: area, avoid: taken)
        let size = line ? CGSize(width: 220, height: 44) : full
        let frame = HubFloatingPlace.frame(corner, size: size, area: area, avoid: taken)
        if shape.line != line { shape.line = line }
        guard panel.frame != frame else { return }
        let move = { self.panel.bounds.size = frame.size; self.panel.center = CGPoint(x: frame.midX, y: frame.midY) }
        guard animated else { move(); return }
        UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: move)
    }

    @objc private func dragged(_ drag: UIPanGestureRecognizer) {
        switch drag.state {
        case .began, .changed:
            moving = true
            let step = drag.translation(in: self)
            drag.setTranslation(.zero, in: self)
            panel.center = CGPoint(x: panel.center.x + step.x, y: panel.center.y + step.y)
        default:
            moving = false
            let speed = drag.velocity(in: self)
            let drop = HubFloatingPlace.drop(center: panel.center, speed: CGSize(width: speed.x, height: speed.y), size: panel.bounds.size, area: bounds.inset(by: safeAreaInsets))
            guard case .corner(let next) = drop, drag.state == .ended else {
                if drag.state == .ended { sendAway(to: speed.x) } else { place(animated: true) }
                return
            }
            corner = next
            UserDefaults.standard.set(next.rawValue, forKey: Self.cornerKey)
            place(animated: true)
        }
    }
    private func sendAway(to side: CGFloat) {
        let right = side == 0 ? panel.center.x > bounds.midX : side > 0
        UIView.animate(withDuration: 0.2, animations: {
            self.panel.center.x = right ? self.bounds.maxX + self.panel.bounds.width : -self.panel.bounds.width
        }, completion: { _ in self.link.sendFloatingAway() })
    }
}

@MainActor
final class HubLiveFloatShape: ObservableObject {
    /// One line of text, where there is no room for a picture.
    @Published var line = false
}

/// What is happening, small: the live picture and the step, or the pages read.
struct HubLiveFloatView: View {
    @ObservedObject var shape: HubLiveFloatShape
    @ObservedObject private var link = HubLiveScreenLink.shared

    var body: some View {
        if let work = link.floating.shown {
            VStack(alignment: .leading, spacing: 0) {
                if !shape.line {
                    if work.kind == .research { research(work) } else { picture(work) }
                }
                HStack(spacing: 6) {
                    Image(systemName: work.ended ? "checkmark" : symbol(work.kind)).foregroundStyle(HubWorkspacePalette.accent)
                    Text(work.text).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    if link.floating.choices.count > 1 {
                        Button { link.pickNext() } label: {
                            Text(verbatim: "+\(link.floating.choices.count - 1)").font(.footnote.weight(.semibold))
                                .frame(minWidth: 44, minHeight: 40).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(HubWorkspacePalette.accent)
                        .accessibilityLabel("Show what else is running")
                    }
                }
                .font(.footnote)
                .padding(.leading, 12)
                .padding(.trailing, link.floating.choices.count > 1 ? 0 : 12)
                .frame(height: shape.line ? 44 : 40)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(HubWorkspacePalette.panel)
            .clipShape(RoundedRectangle(cornerRadius: shape.line ? 22 : 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: shape.line ? 22 : 18, style: .continuous).strokeBorder(HubWorkspacePalette.border.opacity(0.14)))
            .contentShape(Rectangle())
            .onTapGesture { HubLiveScreen.show(work) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("What the assistant is doing: \(work.text)")
            .accessibilityAction { HubLiveScreen.show(work) }
            .accessibilityAction(named: "Send away") { link.sendFloatingAway() }
            .accessibilityIdentifier("hub.live.float")
        }
    }

    /// Which picture belongs to this work; research has pages instead.
    static func source(_ work: HubLiveWork) -> HubLiveRequest.Source? {
        switch work.kind {
        case .pc: return .pc
        case .browser: return .browser(sessionID: work.sessionId)
        case .research: return nil
        }
    }

    private func symbol(_ kind: HubLiveWork.Kind) -> String {
        switch kind {
        case .pc: return "display"
        case .browser: return "globe"
        case .research: return "magnifyingglass"
        }
    }

    private func picture(_ work: HubLiveWork) -> some View {
        ZStack {
            Color.black
            // Somebody may be watching something else in a chat right now.
            if let source = Self.source(work), link.showing?.source == source { HubLivePreview() }
            if let trouble = link.trouble { Text(trouble).font(.caption).multilineTextAlignment(.center).padding(8) }
        }
        .frame(maxHeight: .infinity)
    }

    private func research(_ work: HubLiveWork) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            let pages = work.research?.pages.suffix(3) ?? []
            if pages.isEmpty {
                Text(work.research?.question ?? "").font(.footnote).foregroundStyle(.secondary).lineLimit(3)
            }
            ForEach(Array(pages.reversed().enumerated()), id: \.offset) { _, page in
                HStack(spacing: 6) {
                    HubLivePageMark(state: page.state)
                    Text(page.title.isEmpty ? page.site : page.title).lineLimit(1)
                }
                .font(.footnote)
                .foregroundStyle(page.state == "skipped" ? Color.secondary : Color.primary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct HubLivePageMark: View {
    let state: String
    var body: some View {
        Image(systemName: state == "used" ? "checkmark.circle.fill" : state == "reading" ? "book" : state == "skipped" ? "minus.circle" : "circle")
            .foregroundStyle(state == "used" || state == "reading" ? HubWorkspacePalette.accent : HubWorkspacePalette.muted)
            .frame(width: 18)
            .accessibilityHidden(true)
    }
}

/// The research window, enlarged: every page it opened and what came of it.
struct HubLiveResearchView: View {
    let work: HubLiveWork
    let close: () -> Void
    @ObservedObject private var link = HubLiveScreenLink.shared
    /// Kept when the research ends while this is open.
    @State private var last: HubLiveWork?

    private var now: HubLiveWork { last ?? work }

    var body: some View {
        NavigationView {
            HubList {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        if let question = now.research?.question, !question.isEmpty { Text(question).font(.headline) }
                        Text(now.text)
                        if let research = now.research {
                            Text(research.summary(now: Date())).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                if let pages = now.research?.pages, !pages.isEmpty {
                    Section("Latest pages") {
                        ForEach(Array(pages.reversed().enumerated()), id: \.offset) { _, page in row(page) }
                    }
                }
            }
            .navigationTitle("Research")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: close) } }
        }
        .navigationViewStyle(.stack)
        .preferredColorScheme(.dark)
        .tint(HubWorkspacePalette.accent)
        .onReceive(link.$floating) { floating in
            if let fresh = floating.work.first(where: { $0.id == work.id }) { last = fresh }
        }
    }

    @ViewBuilder private func row(_ page: HubResearchProgress.Page) -> some View {
        let label = HStack(alignment: .firstTextBaseline, spacing: 10) {
            HubLivePageMark(state: page.state)
            VStack(alignment: .leading, spacing: 2) {
                Text(page.title.isEmpty ? page.site : page.title).lineLimit(2).foregroundStyle(Color.primary)
                Text("\(page.site) · \(page.note)").font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        if let url = page.link { Link(destination: url) { label } } else { label }
    }
}
