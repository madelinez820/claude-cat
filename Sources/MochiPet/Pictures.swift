import AppKit
import MochiCore

/// Draws every state to PNG files, to check the look without waiting for real sessions.
func savePictures(to folder: URL) {
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    func s(_ n: String) -> Session { Session(id: n, pid: 1, name: n, status: .idle) }
    let long = s("A very long session name that cannot possibly fit on one line")
    let rows: [PetState.Row] = [.init(session: s("Weekend trip"), kind: .waiting), .init(session: s("Paint colors"), kind: .done), .init(session: long, kind: .working)]
    let away = Session(id: "r", pid: 1, name: "Fix checkout bug", status: .idle, host: "me@devbox")
    let google = Session(id: "g", pid: 0, name: "Tidy up the landing page", status: .waiting, app: .antigravity)
    let cases: [(String, PetState)] = [
        ("ssh", PetState(mood: .needsYou(away, more: 2))), ("ssh-list", PetState(mood: .working, rows: [.init(session: away, kind: .waiting), .init(session: away, kind: .working)] + rows, hovering: true, unreachable: ["buildbox"])),
        ("ssh-note", PetState(mood: .working, rows: [.init(session: away, kind: .working)] + rows, hovering: true, note: .init(session: "r", text: "Runs in the background on devbox"))),
        ("antigravity", PetState(mood: .needsYou(google, more: 2))), ("antigravity-done", PetState(mood: .done(google))), ("antigravity-list", PetState(mood: .working, rows: [.init(session: google, kind: .waiting), .init(session: google, kind: .done), .init(session: google, kind: .working)] + rows, hovering: true, unreachable: ["buildbox", AntigravityLogo.mark])),
        ("needs", PetState(mood: .needsYou(s("Weekend trip"), more: 2))), ("long", PetState(mood: .needsYou(long, more: 0))),
        ("done", PetState(mood: .done(s("Paint colors")))), ("working", PetState(mood: .working, rows: rows + [rows[2]])), ("still", PetState(mood: .stillWaiting)), ("sleeping", PetState()),
        ("confused", PetState(mood: .confused)), ("list", PetState(mood: .working, rows: rows, hovering: true)),
        ("many", PetState(mood: .working, rows: rows + rows + rows, hovering: true)), ("empty", PetState(hovering: true))]
    for docked in [true, false] {
        for (name, base) in cases {
            var state = base; state.docked = docked
            let view = PetView()
            view.state = state
            let loop = Director.still(state.mood), tiny = TinyLoop(loop)
            view.pose = loop.pose(at: loop.stillAt); view.tinyPose = tiny.pose(at: tiny.stillAt)
            view.layout_ = docked ? .docked(state, notch: NSSize(width: 185, height: 32)) : .floating(state, catX: 75, below: false)
            view.frame = NSRect(origin: .zero, size: view.layout_.size)
            savePNG(of: view, scale: 2, to: folder.appendingPathComponent("\(docked ? "notch" : "float")-\(name).png"))
        }
    }
    savePNG(of: LoopSheet(frame: NSRect(x: 0, y: 0, width: 172 * 6, height: 160 * Loop.allCases.count)), scale: 1, to: folder.appendingPathComponent("loops.png"))
    savePNG(of: TinySheet(frame: NSRect(x: 0, y: 0, width: 36 * 6, height: 32 * TinyLoop.allCases.count)), scale: 4, to: folder.appendingPathComponent("tiny-loops.png"))
}

/// Every loop at six moments, one loop to a row, to hold against the design sheet.
private final class LoopSheet: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: 0.35, green: 0.33, blue: 0.5, alpha: 1).setFill(); bounds.fill()
        for (row, loop) in Loop.allCases.enumerated() { for i in 0..<6 {
            CatArt.draw(loop.pose(at: 0.1 + loop.length * Double(i) / 6), in: NSRect(x: 172 * i + 26, y: 160 * row + 30, width: 120, height: 108), outlined: true)
        } }
    }
}
private final class TinySheet: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill(); bounds.fill()
        for (row, loop) in TinyLoop.allCases.enumerated() { for (i, t) in [0.15, 0.7, 1.5, 2.1, 3, 4.1].enumerated() { CatArt.drawTiny(loop.pose(at: t), at: NSPoint(x: 36 * i, y: 32 * row)) } }
    }
}

/// The app icon: just the happy cat, 1024 pixels square.
func saveIcon(to file: URL) {
    let view = PetView()
    view.state = PetState(mood: .done(Session(id: "", pid: 1, name: "", status: .idle)), docked: false)
    view.pose = .still(.named("happy", lid: nil))
    view.layout_ = PetLayout(size: NSSize(width: 128, height: 128), cat: NSRect(x: 4, y: 10, width: 120, height: 108))
    view.frame = NSRect(x: 0, y: 0, width: 128, height: 128)
    savePNG(of: view, scale: 8, to: file)
}

private func savePNG(of view: NSView, scale: CGFloat, to file: URL) {
    if let image = (view as? PetView)?.picture(scale: scale) {
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: file)
        return
    }
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.frame.width * scale), pixelsHigh: Int(view.frame.height * scale),
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
    rep.size = view.frame.size
    view.cacheDisplay(in: view.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: file)
}
