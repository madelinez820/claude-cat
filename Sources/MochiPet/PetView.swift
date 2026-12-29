import AppKit
import MochiCore

/// Everything needed to draw Mochi at one moment.
struct PetState: Equatable {
    var mood: Mood = .sleeping
    var rows: [Row] = []
    var hovering = false
    var docked = true
    /// SSH hosts, or Antigravity, whose sessions can't be shown right now.
    var unreachable: [String] = []

    /// Shown for a moment in place of a session that was clicked but can't be opened from here.
    var note: Note?

    struct Note: Equatable { let session: String, text: String }
    struct Row: Equatable { let session: Session; let kind: Kind }
    enum Kind { case waiting, done, working }

    /// Title and detail beside Mochi, when there is news.
    var message: (title: String, detail: String)? {
        switch mood {
        case .needsYou(let s, _) where s.id == note?.session, .done(let s) where s.id == note?.session: return (s.name, note?.text ?? "")
        case .needsYou(let s, let more): return (s.name, "Needs you" + Self.place(s) + (more > 0 ? ", and \(more) more" : ""))
        case .done(let s): return (s.name, "Done" + Self.place(s))
        case .confused: return ("Can't read Claude sessions", "Check the Claude app")
        case .working, .sleeping, .stillWaiting: return nil
        }
    }
    private static func place(_ s: Session) -> String { s.app == .antigravity ? " in " + AntigravityLogo.mark : s.host.map { " on " + SSHHosts.shortName($0) } ?? "" }
    var subject: Session? {
        switch mood {
        case .needsYou(let s, _), .done(let s): return s
        default: return rows.first { $0.kind == .waiting }?.session
        }
    }
    var showsPanel: Bool { hovering || message != nil }

    static func == (a: PetState, b: PetState) -> Bool {
        a.mood == b.mood && a.rows == b.rows && a.hovering == b.hovering && a.docked == b.docked && a.unreachable == b.unreachable && a.note == b.note
    }
}

/// Antigravity's logo, taken from the app on this Mac, and a character that stands for it in a line of text.
enum AntigravityLogo {
    static let mark = "\u{FFFC}"
    static let image = NSWorkspace.shared.urlForApplication(withBundleIdentifier: AntigravityReader.appID).map { NSWorkspace.shared.icon(forFile: $0.path) }

    /// The line with the logo in it, or the name if there is no logo to be had.
    static func fill(_ line: String, _ font: NSFont, faded: Bool) -> NSAttributedString {
        guard line.contains(mark), let image else { return NSAttributedString(string: spelled(line)) }
        let size = ceil(font.capHeight * 1.8), logo = NSTextAttachment()
        logo.image = !faded ? image : NSImage(size: NSSize(width: size, height: size), flipped: false) { image.draw(in: $0, from: .zero, operation: .sourceOver, fraction: 0.55); return true }
        logo.bounds = NSRect(x: 0, y: (font.capHeight - size) / 2, width: size, height: size)
        let filled = NSMutableAttributedString()
        for (i, part) in line.components(separatedBy: mark).enumerated() {
            if i > 0 { filled.append(NSAttributedString(attachment: logo)) }
            filled.append(NSAttributedString(string: part))
        }
        return filled
    }
    static func spelled(_ line: String) -> String { line.replacingOccurrences(of: mark, with: "Antigravity") }
}

/// The terminal icon that goes before a session on an SSH host, in the colour of its text.
enum TerminalIcon {
    static func put(before line: NSMutableAttributedString, _ font: NSFont, _ color: NSColor) {
        let look = NSImage.SymbolConfiguration(pointSize: font.pointSize, weight: .medium).applying(.init(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: "apple.terminal", accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return }
        let icon = NSTextAttachment()
        icon.image = image
        icon.bounds = NSRect(x: 0, y: (font.capHeight - image.size.height) / 2, width: image.size.width, height: image.size.height)
        line.insert(NSAttributedString(string: "  "), at: 0)
        line.insert(NSAttributedString(attachment: icon), at: 0)
    }
}

/// Where things go. All rects are in the view's coordinates, top left first.
struct PetLayout {
    static let cat = NSSize(width: 120, height: 108)      // floating
    static let perch = NSSize(width: 80, height: 72)      // in the notch banner
    static let wing: CGFloat = 36                         // black left of the notch; the right side belongs to menu bar icons
    static let flare: CGFloat = 6                         // the curve where the black meets the top of the screen
    static let rowHeight: CGFloat = 30, maxRows = 6
    static let panelWidth: CGFloat = 344, bubbleWidth: CGFloat = 270, gap: CGFloat = 12

    var size: NSSize
    var cat: NSRect?          // the whole cat
    var tinyCat: NSRect?      // only the head, left of the notch
    var bubble: NSRect?
    var text: NSRect = .zero
    var rows: [NSRect] = []
    var notch: NSSize = .zero // only when docked

    /// The part level with the menu bar: the notch and the cat's perch left of it, never wider, so menu bar buttons beside the
    /// notch stay visible and clickable. An open panel hangs below. Follows the window while it changes size.
    func strip(in size: NSSize) -> NSRect {
        let rest = Self.flare + Self.wing + notch.width, open = max(notch.width + 2 * Self.wing, Self.panelWidth) + 2 * Self.flare
        let opened = min(max((size.width - rest) / (open - rest), 0), 1)
        return NSRect(x: size.width - opened * (open - notch.width) / 2 - rest, y: 0, width: rest, height: min(size.height, notch.height))
    }

    static func rowCount(_ s: PetState) -> Int {
        (s.rows.isEmpty ? 1 : min(s.rows.count, maxRows) + (s.rows.count > maxRows ? 1 : 0)) + (s.unreachable.isEmpty ? 0 : 1)
    }

    static func docked(_ s: PetState, notch: NSSize) -> PetLayout {
        guard s.showsPanel else {
            return PetLayout(size: NSSize(width: flare + wing + notch.width, height: notch.height), tinyCat: tinyCat(x: flare + 9, notch.height), notch: notch)
        }
        let body = max(notch.width + 2 * wing, panelWidth)
        let content = s.hovering ? CGFloat(rowCount(s)) * rowHeight + 14 : perch.height + 16
        let width = body + 2 * flare, top = notch.height
        var l = PetLayout(size: NSSize(width: width, height: top + content), notch: notch)
        if s.hovering {
            l.tinyCat = tinyCat(x: l.strip(in: l.size).minX + flare + 9, top) // stays where it was
            l.text = NSRect(x: flare + 20, y: top + 7, width: body - 40, height: content - 14)
            l.placeRows(s)
        } else {
            l.cat = NSRect(origin: NSPoint(x: flare + 22, y: top + 8), size: perch)
            l.text = NSRect(x: flare + 22 + perch.width + 18, y: top + 8, width: body - perch.width - 62, height: perch.height)
        }
        return l
    }

    private static func tinyCat(x: CGFloat, _ height: CGFloat) -> NSRect { NSRect(x: x, y: ((height - 20) / 2).rounded(), width: 22, height: 20) }

    /// catX: how far the cat sits from the window's left edge. below: bubble under the cat, near the top of the screen.
    static func floating(_ s: PetState, catX: CGFloat, below: Bool) -> PetLayout {
        guard s.showsPanel else { return PetLayout(size: cat, cat: NSRect(origin: .zero, size: cat)).withRoomToMove() }
        let h = bubbleHeight(s)
        let bubble = NSRect(x: 0, y: below ? cat.height + gap : 0, width: bubbleWidth, height: h)
        var l = PetLayout(size: NSSize(width: bubbleWidth, height: h + gap + cat.height),
                          cat: NSRect(origin: NSPoint(x: catX, y: below ? 0 : h + gap), size: cat),
                          bubble: bubble, text: bubble.insetBy(dx: 18, dy: 6))
        l.placeRows(s)
        return l.withRoomToMove()
    }
    /// The floating window is larger than the cat, so arms, hearts and the bulb aren't cut off.
    private func withRoomToMove() -> PetLayout {
        let r = CatArt.reach, by = { (q: NSRect) in q.offsetBy(dx: r.left, dy: r.top) }
        var l = self
        l.size.width += r.left + r.right; l.size.height += r.top + r.bottom
        l.cat = cat.map(by); l.bubble = bubble.map(by); l.text = by(text); l.rows = rows.map(by)
        return l
    }
    static func bubbleHeight(_ s: PetState) -> CGFloat { s.hovering ? CGFloat(rowCount(s)) * rowHeight + 12 : 54 }

    private mutating func placeRows(_ s: PetState) {
        guard s.hovering else { return }
        rows = (0..<Self.rowCount(s)).map { NSRect(x: text.minX, y: text.minY + CGFloat($0) * Self.rowHeight, width: text.width, height: Self.rowHeight) }
    }
}

final class PetView: NSView {
    var state = PetState() { didSet { words = nil; needsDisplay = true } }
    var layout_ = PetLayout(size: .zero) { didSet { words = nil; needsDisplay = true; updateTrackingAreas() } }
    /// Redrawn only when something moved.
    var pose = Loop.sleep.pose(at: 1) { didSet { if pose != oldValue, layout_.cat != nil { needsDisplay = true } } }
    var tinyPose = TinyLoop.sleep.pose(at: 1) { didSet { if tinyPose != oldValue, layout_.tinyCat != nil { needsDisplay = true } } }
    /// Text and list fade in while the black shape is still opening.
    var contentAlpha: CGFloat = 1 { didSet { needsDisplay = true } }
    var hotRow: Int? { didSet { if hotRow != oldValue { words = nil; needsDisplay = true } } }
    /// The text, kept between frames because laying it out costs more than drawing the cat.
    private var words: CGImage?

    var onHover: ((Bool) -> Void)?
    var onDrag: ((NSPoint) -> Void)?
    var onDrop: (() -> Void)?
    var onOpen: ((Session?) -> Void)?
    var onPet: (() -> Void)?
    var makeMenu: (() -> NSMenu)?

    private var pressedAt: NSPoint?
    private var dragging = false

    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; layerContentsRedrawPolicy = .duringViewResize
    }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        for r in activeAreas { addTrackingArea(NSTrackingArea(rect: r, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways], owner: self)) }
    }
    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); updateTrackingAreas() }
    /// Where the pointer counts as being on the cat. The room around a floating cat doesn't.
    var activeAreas: [NSRect] {
        if state.docked {
            let strip = layout_.strip(in: bounds.size)
            return bounds.height > strip.height ? [strip, NSRect(x: 0, y: strip.maxY, width: bounds.width, height: bounds.height - strip.maxY)] : [strip]
        }
        guard let cat = layout_.cat else { return [bounds] }
        guard let b = layout_.bubble else { return [cat] }
        return [NSRect(x: b.minX, y: min(b.minY, cat.minY), width: b.width, height: max(b.maxY, cat.maxY) - min(b.minY, cat.minY))]
    }
    override func mouseEntered(with event: NSEvent) { if !dragging { onHover?(true) } }
    override func mouseExited(with event: NSEvent) { hotRow = nil; if !dragging { onHover?(false) } }
    override func mouseMoved(with event: NSEvent) { hotRow = row(at: event) }

    override func mouseDown(with event: NSEvent) { pressedAt = NSEvent.mouseLocation; dragging = false }
    override func mouseDragged(with event: NSEvent) {
        guard let start = pressedAt else { return }
        let p = NSEvent.mouseLocation
        if !dragging, hypot(p.x - start.x, p.y - start.y) < 5 { return }
        if !dragging { dragging = true; onDrag?(start) } // take hold where it was pressed, so the cat doesn't trail behind
        onDrag?(p)
    }
    override func mouseUp(with event: NSEvent) {
        defer { pressedAt = nil; dragging = false }
        if dragging { onDrop?(); return }
        guard pressedAt != nil else { return }
        if let i = row(at: event), i < state.rows.count { onOpen?(state.rows[i].session); return }
        if let c = layout_.cat, c.contains(convert(event.locationInWindow, from: nil)) { onPet?() }
        onOpen?(state.subject)
    }
    override func rightMouseDown(with event: NSEvent) {
        if let menu = makeMenu?() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }
    private func row(at event: NSEvent) -> Int? {
        let p = convert(event.locationInWindow, from: nil)
        return layout_.rows.firstIndex { $0.contains(p) }.flatMap { $0 < min(state.rows.count, PetLayout.maxRows) ? $0 : nil }
    }

    // MARK: Drawing

    private static let screen = NSColor(cgColor: CatArt.screen)!, yellow = NSColor(cgColor: CatArt.yellow)!
    private static let quiet = NSColor(white: 0.62, alpha: 1)
    private static func font(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        let f = NSFont.systemFont(ofSize: size, weight: weight)
        return f.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? f
    }

    /// tinyCat is the head; the laptop and dots sit around it.
    private static func tinyBox(_ head: NSRect) -> NSRect { NSRect(origin: NSPoint(x: head.minX - 8.5, y: head.minY - 6), size: CatArt.tinyBox) }

    // Drawn into a small bitmap of our own. Left to itself, macOS moves an animated view onto the graphics chip, which holds
    // about 145 MB and uses more energy than the drawing needs.
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        let scale = window?.backingScaleFactor ?? 2
        layer?.contentsScale = scale
        layer?.contents = picture(scale: scale)
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); words = nil; needsDisplay = true }

    func picture(scale: CGFloat) -> CGImage? { Self.picture(bounds.size, scale) { paint(scale) } }

    private static func picture(_ size: NSSize, _ scale: CGFloat, _ paint: () -> Void) -> CGImage? {
        let w = Int((size.width * scale).rounded(.up)), h = Int((size.height * scale).rounded(.up))
        guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        paint()
        return c.makeImage()
    }

    private func paint(_ scale: CGFloat) {
        if state.docked {
            NSColor.black.setFill()
            Self.notchShape(bounds, strip: layout_.strip(in: bounds.size)).fill()
        }
        if let t = layout_.tinyCat {
            let slide = layout_.strip(in: bounds.size).minX - layout_.strip(in: layout_.size).minX
            CatArt.drawTiny(tinyPose, at: Self.tinyBox(t.offsetBy(dx: slide, dy: 0)).origin)
        }
        NSGraphicsContext.saveGraphicsState()
        if state.docked {
            // The window is still changing size during the opening, so keep things centred on the notch.
            let shift = NSAffineTransform(); shift.translateX(by: (bounds.width - layout_.size.width) / 2, yBy: 0); shift.concat()
        }
        let context = NSGraphicsContext.current?.cgContext, fading = contentAlpha < 1
        if fading { context?.setAlpha(contentAlpha); context?.beginTransparencyLayer(auxiliaryInfo: nil) } // fades the cat as one piece
        if let c = layout_.cat { CatArt.draw(pose, in: c, outlined: !state.docked) }
        if let b = layout_.bubble {
            Self.screen.withAlphaComponent(0.97).setFill()
            NSBezierPath(roundedRect: b, xRadius: 18, yRadius: 18).fill()
        }
        if state.showsPanel {
            if words == nil { words = Self.picture(layout_.size, scale) { drawText() } }
            if let words { NSImage(cgImage: words, size: layout_.size).draw(in: NSRect(origin: .zero, size: layout_.size), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) }
        }
        if fading { context?.endTransparencyLayer() }
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Black that grows out of the top edge of the screen. At rest it is only the strip; open, a rounded panel hangs under it.
    private static func notchShape(_ r: NSRect, strip s: NSRect) -> NSBezierPath {
        let f = PetLayout.flare, l = s.minX + f, x = s.maxX, open = r.maxY > s.maxY, k: CGFloat = open ? 0 : 11
        let path = NSBezierPath(); path.windingRule = .nonZero
        path.move(to: NSPoint(x: s.minX, y: 0))
        path.curve(to: NSPoint(x: l, y: f), controlPoint1: NSPoint(x: l - f * 0.35, y: 0), controlPoint2: NSPoint(x: l, y: f * 0.35))
        path.line(to: NSPoint(x: l, y: s.maxY - k))
        path.curve(to: NSPoint(x: l + k, y: s.maxY), controlPoint1: NSPoint(x: l, y: s.maxY - k * 0.38), controlPoint2: NSPoint(x: l + k * 0.38, y: s.maxY))
        path.line(to: NSPoint(x: x - k, y: s.maxY))
        path.curve(to: NSPoint(x: x, y: s.maxY - k), controlPoint1: NSPoint(x: x - k * 0.38, y: s.maxY), controlPoint2: NSPoint(x: x, y: s.maxY - k * 0.38))
        path.line(to: NSPoint(x: x, y: 0))
        path.close()
        if open {
            let body = NSRect(x: r.minX + f, y: s.maxY, width: r.width - 2 * f, height: r.maxY - s.maxY), c = min(22, body.height / 2)
            path.append(NSBezierPath(roundedRect: body, xRadius: c, yRadius: c))
            for (edge, out) in [(l, -f), (x, f)] { // soft inner corners where the two meet
                let soft = NSBezierPath()
                soft.move(to: NSPoint(x: edge, y: s.maxY - f)); soft.line(to: NSPoint(x: edge, y: s.maxY)); soft.line(to: NSPoint(x: edge + out, y: s.maxY))
                soft.curve(to: NSPoint(x: edge, y: s.maxY - f), controlPoint1: NSPoint(x: edge + out * 0.35, y: s.maxY), controlPoint2: NSPoint(x: edge, y: s.maxY - f * 0.35))
                path.append(out < 0 ? soft : soft.reversed)
            }
        }
        return path
    }

    private func drawText() {
        func put(_ s: String, _ r: NSRect, _ font: NSFont, _ color: NSColor, right: Bool = false, terminal: Bool = false) {
            let style = NSMutableParagraphStyle(); style.lineBreakMode = .byTruncatingTail; style.alignment = right ? .right : .left
            let h = ceil(font.ascender - font.descender)
            let line = NSMutableAttributedString(attributedString: AntigravityLogo.fill(s, font, faded: state.hovering && color == Self.quiet))
            if terminal { TerminalIcon.put(before: line, font, color) }
            line.addAttributes([.font: font, .foregroundColor: color, .paragraphStyle: style], range: NSRange(location: 0, length: line.length))
            line.draw(in: NSRect(x: r.minX, y: r.midY - h / 2, width: r.width, height: h + 1))
        }
        let t = layout_.text, yellow = Self.yellow
        guard state.hovering else {
            guard let m = state.message else { return }
            put(m.title, NSRect(x: t.minX, y: t.midY - 20, width: t.width, height: 20), Self.font(14, .semibold), .white)
            var color = Self.quiet
            if case .needsYou = state.mood { color = yellow }
            put(m.detail, NSRect(x: t.minX, y: t.midY, width: t.width, height: 18), Self.font(12, .medium), color)
            return
        }
        var lines = layout_.rows
        if !state.unreachable.isEmpty, let r = lines.popLast() {
            put("Can't check " + state.unreachable.joined(separator: ", "), r, Self.font(12, .medium), Self.quiet)
        }
        if state.rows.isEmpty, let r = lines.first {
            put(state.mood == .confused ? "Can't read Claude sessions" : "Nothing needs you", r, Self.font(13, .medium), Self.quiet)
            return
        }
        for (i, r) in lines.enumerated() {
            guard i < PetLayout.maxRows else { put("\(state.rows.count - PetLayout.maxRows) more", r, Self.font(12, .medium), Self.quiet); continue }
            let row = state.rows[i]
            if hotRow == i {
                NSColor(white: 1, alpha: 0.10).setFill()
                NSBezierPath(roundedRect: r.insetBy(dx: -10, dy: 1), xRadius: 9, yRadius: 9).fill()
            }
            if let note = state.note, note.session == row.session.id {
                put(note.text, r, Self.font(13, .medium), .white, terminal: true)
                continue
            }
            // Only a session that needs you gets colour; everything else stays quiet.
            let (word, color, name): (String, NSColor, NSColor) = switch row.kind {
            case .waiting: ("Needs you", yellow, .white)
            case .done: ("Done", NSColor(white: 0.85, alpha: 1), .white)
            case .working: ("Working", Self.quiet, Self.quiet)
            }
            let title = row.session.app == .antigravity ? AntigravityLogo.mark + (AntigravityLogo.image == nil ? ": " : "  ") : row.session.host.map { SSHHosts.shortName($0) + ": " } ?? ""
            put(title + row.session.name, NSRect(x: r.minX, y: r.minY, width: r.width - 72, height: r.height), Self.font(13, .medium), name, terminal: row.session.host != nil)
            put(word, NSRect(x: r.maxX - 66, y: r.minY, width: 66, height: r.height), Self.font(12, .medium), color, right: true)
        }
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? {
        if let m = state.message { return AntigravityLogo.spelled("claude-cat. \(m.title) \(m.detail)") }
        if state.mood == .stillWaiting { return "claude-cat. A session is still waiting for your answer" }
        return state.mood == .working ? "claude-cat. A session is working" : "claude-cat. Nothing needs you"
    }
    override func accessibilityPerformPress() -> Bool { onOpen?(state.subject); return true }
}
