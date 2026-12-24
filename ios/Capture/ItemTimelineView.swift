// Copyright 2026 comebacktomorrow
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import Foundation
import UIKit

// FORK-ONLY. The timeline as drawn on the History page (docs/ITEM-HISTORY.md, step 2; Dave's
// mock-up of 21 December, "Timeline", the "one number" variant): the sink's mini timeline at rest
// (practice-sink web/landscape/views/minitime.js `timeSvg`), with one plain number per column.
//   - A column per review day in the stage the day left it at, hatched before it passed.
//   - The day's wrong answers, meaning and reading together, centred; nothing on a clean day.
//   - What it was taken for at the column's edges: the meaning's at the top, the reading's at the
//     bottom, "+" when there was more than one.
//   - The stages' names over their runs, M and R at the left, and beneath, the date bar: the same
//     stages along true time, each column joined to its day, with the months.
//   - Recovery: a thin bracket labelled "recovery" from entry to release, and each session as an
//     outlined column of its own, numbered 1 to 3, in the item's stage then.
// Tapping a column shows its card beneath (`ItemTimelineCard`).
extension ItemTimeline {
  /// The stages' colours on the sink's timeline: WaniKani's hue for the group, lighter as it
  /// climbs.
  static func fill(stage: Int) -> UIColor {
    let hsl: (CGFloat, CGFloat, CGFloat)
    switch stage {
    case 1: hsl = (322, 1, 0.30)
    case 2: hsl = (322, 1, 0.36)
    case 3: hsl = (322, 1, 0.42)
    case 4: hsl = (322, 1, 0.48)
    case 5: hsl = (286, 0.56, 0.34)
    case 6: hsl = (286, 0.56, 0.44)
    case 7: hsl = (228, 0.70, 0.48)
    case 8: hsl = (200, 1, 0.43)
    case 9: hsl = (0, 0, 0.42)
    default: hsl = (322, 1, 0.30)
    }
    return color(h: hsl.0, s: hsl.1, l: hsl.2)
  }

  /// The day card's box: the column's colour, darkened until white text on it reaches 4.5:1
  /// (Apprentice 4 and Enlightened fall short as drawn).
  static func cardFill(stage: Int) -> UIColor {
    var l = lightness(stage)
    while l > 0.1,
          contrastWithWhite(color(h: hue(stage).0, s: hue(stage).1, l: l)) < 4.5 { l -= 0.02 }
    return color(h: hue(stage).0, s: hue(stage).1, l: l)
  }

  private static func hue(_ stage: Int) -> (CGFloat, CGFloat) {
    switch stage {
    case 5, 6: return (286, 0.56)
    case 7: return (228, 0.70)
    case 8: return (200, 1)
    case 9: return (0, 0)
    default: return (322, 1)
    }
  }

  private static func lightness(_ stage: Int) -> CGFloat {
    [0.30, 0.30, 0.36, 0.42, 0.48, 0.34, 0.44, 0.48, 0.43, 0.42][max(0, min(9, stage))]
  }

  static func contrastWithWhite(_ c: UIColor) -> CGFloat {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    c.getRed(&r, green: &g, blue: &b, alpha: &a)
    let f = { (v: CGFloat) -> CGFloat in v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    let lum = 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
    return 1.05 / (lum + 0.05)
  }

  static let group = [nil, "Apprentice", "Apprentice", "Apprentice", "Apprentice", "Guru", "Guru",
                      "Master", "Enlightened", "Burned"]

  /// The sides' colours on the sink: meaning blue, reading orange.
  static let meaningInk = ItemStatsCard.adaptive(0x3B5BDB, 0x748FFC)
  static let readingInk = ItemStatsCard.adaptive(0xD9480F, 0xFF8A4C)

  private static func color(h: CGFloat, s: CGFloat, l: CGFloat) -> UIColor {
    let c = (1 - abs(2 * l - 1)) * s
    let x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1))
    let m = l - c / 2
    let (r, g, b): (CGFloat, CGFloat, CGFloat)
    switch h {
    case 0 ..< 60: (r, g, b) = (c, x, 0)
    case 60 ..< 120: (r, g, b) = (x, c, 0)
    case 120 ..< 180: (r, g, b) = (0, c, x)
    case 180 ..< 240: (r, g, b) = (0, x, c)
    case 240 ..< 300: (r, g, b) = (x, 0, c)
    default: (r, g, b) = (c, 0, x)
    }
    return UIColor(red: r + m, green: g + m, blue: b + m, alpha: 1)
  }
}

/// The strip itself, drawn in `draw(_:)`. `onSelect` is told the slot tapped.
///
/// The sink's sliding window, the iOS way: when the columns don't all fit at the target width, a
/// window of them keeps that width and the rest narrow with their distance from it
/// (`windowWidths`).
/// On the web the pointer moves it; here a sideways drag slides it, with the window's dates in a
/// chip under the strip, and lifting the finger opens the card of the column under it. A tap opens
/// a column's card and centres the window on it. It opens at the latest days.
final class ItemTimelineView: UIView, UIGestureRecognizerDelegate {
  private let layout: ItemTimeline.Layout
  private let recovery: ItemTimeline.Recovery?
  private let slots: [ItemTimeline.Slot]
  private let glyph: (Int64) -> String
  var selected: Int? {
    didSet {
      if let s = selected { focus = Double(s) + 0.5 }
      setNeedsDisplay()
    }
  }

  var onSelect: ((Int) -> Void)?
  /// The window's centre, in columns; it starts at the end.
  private var focus: Double
  /// While a drag slides the window: its dates show in a chip.
  private var scrubbing = false
  /// The width a column in the window keeps (the sink's compact `target`).
  private let target: CGFloat = 18

  // The sink's compact geometry, in points: M and R at the left, the stage names over the strip.
  private let left: CGFloat = 14, right: CGFloat = 4
  private var top: CGFloat { recovery == nil ? 16 : 30 }
  private let colH: CGFloat = 64
  private var rulerY: CGFloat { top + colH + 22 }
  private let rulerH: CGFloat = 6

  init(layout: ItemTimeline.Layout, recovery: ItemTimeline.Recovery?,
       glyph: @escaping (Int64) -> String) {
    self.layout = layout
    self.recovery = recovery
    slots = ItemTimeline.slots(layout, recovery: recovery)
    self.glyph = glyph
    focus = Double(slots.count)
    super.init(frame: .zero)
    backgroundColor = .clear
    isOpaque = false
    contentMode = .redraw
    heightAnchor.constraint(equalToConstant: rulerY + rulerH + 18).isActive = true
    addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
    let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
    pan.delegate = self
    addGestureRecognizer(pan)
    isAccessibilityElement = true
    accessibilityTraits = .adjustable
    accessibilityLabel = "Timeline, \(layout.columns.count) review days"
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private var span: CGFloat { max(1, bounds.width - left - right) }
  /// Whether the columns need the window: they don't all fit at the target width.
  private var windowed: Bool { CGFloat(slots.count) * target > span }

  /// Each column's width, and where it starts.
  private func geometry() -> (widths: [CGFloat], xs: [CGFloat]) {
    let ws = ItemTimeline.windowWidths(slots.count, span: Double(span), target: Double(target),
                                       focus: focus).map { CGFloat($0) }
    var xs = [CGFloat](), x = left
    for w in ws {
      xs.append(x)
      x += w
    }
    return (ws, xs)
  }

  private func slot(at x: CGFloat) -> Int? {
    let g = geometry()
    return g.xs.indices.first { x >= g.xs[$0] && x < g.xs[$0] + g.widths[$0] }
      ?? (x >= left + span ? slots.count - 1 : x < left ? 0 : nil)
  }

  /// Only a sideways drag slides the window; an up-and-down one scrolls the page.
  override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
    guard let pan = g as? UIPanGestureRecognizer else { return true }
    let v = pan.velocity(in: self)
    return windowed && abs(v.x) > abs(v.y)
  }

  @objc private func panned(_ g: UIPanGestureRecognizer) {
    let x = g.location(in: self).x
    switch g.state {
    case .began, .changed:
      scrubbing = true
      focus = max(0, min(1, Double((x - left) / span))) * Double(slots.count)
      setNeedsDisplay()
    default:
      scrubbing = false
      if let i = slot(at: x) {
        selected = i
        onSelect?(i)
      } else {
        setNeedsDisplay()
      }
    }
  }

  /// Where a day falls on the date bar.
  private func xt(_ day: String) -> CGFloat {
    let t = ItemTimeline.dayMillis(day)
    return left + CGFloat((t - layout.t0) / max(86_400_000, layout.t1 - layout.t0)) * span
  }

  private func day(of slot: ItemTimeline.Slot) -> String {
    switch slot {
    case let .day(i): return layout.columns[i].day
    case let .session(s): return recovery?.sessions[s].day ?? ""
    }
  }

  @objc private func tapped(_ g: UITapGestureRecognizer) {
    let p = g.location(in: self)
    guard p.y < rulerY + rulerH + 6 else { return }
    guard let i = slot(at: p.x) else { return }
    selected = i
    onSelect?(i)
  }

  override func accessibilityIncrement() { step(1) }
  override func accessibilityDecrement() { step(-1) }

  private func step(_ d: Int) {
    let i = max(0, min(slots.count - 1, (selected ?? (d > 0 ? -1 : slots.count)) + d))
    selected = i
    onSelect?(i)
  }

  /// The stage a slot is drawn in: a session in the item's stage on its day.
  private func stage(of slot: ItemTimeline.Slot) -> Int {
    switch slot {
    case let .day(i): return layout.columns[i].stage
    case let .session(s):
      let d = recovery?.sessions[s].day ?? ""
      return layout.columns.last { $0.day <= d }?.stage ?? layout.columns.first?.stage ?? 1
    }
  }

  override func draw(_: CGRect) {
    guard let ctx = UIGraphicsGetCurrentContext(), !slots.isEmpty else { return }
    let n = slots.count
    let (ws, xs) = geometry()
    let x = { (k: Int) in xs[k] }
    let mid = top + colH / 2
    let grey = TKMStyle.Color.grey33, faint = TKMStyle.Color.grey66
    let font = { (size: CGFloat, weight: UIFont.Weight) in UIFont.systemFont(ofSize: size,
                                                                             weight: weight) }
    func text(_ s: String, _ f: UIFont, _ color: UIColor, at p: CGPoint, centred: Bool = true,
              stroke: UIColor? = nil) {
      var a: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: color]
      if let stroke = stroke { a[.strokeColor] = stroke
        a[.strokeWidth] = -2.5
      }
      let str = NSAttributedString(string: s, attributes: a)
      let size = str.size()
      str.draw(at: CGPoint(x: centred ? p.x - size.width / 2 : p.x, y: p.y - size.height / 2))
    }

    // The stages' names over runs wide enough for them.
    var i = 0
    while i < n {
      var j = i
      let g = ItemTimeline.group[min(9, max(0, stage(of: slots[i])))] ?? ""
      while j < n, (ItemTimeline.group[min(9, max(0, stage(of: slots[j])))] ?? "") == g { j += 1 }
      let f = font(9, .medium)
      let need = NSAttributedString(string: g, attributes: [.font: f]).size().width + 4
      if ws[i ..< j].reduce(0, +) > need { text(g, f, grey, at: CGPoint(x: x(i) + 2, y: top - 7),
                                                centred: false) }
      i = j
    }

    // Recovery's bracket, over the slots from entry to its end.
    if let r = recovery {
      let inside = slots.indices.filter { k in
        let d = day(of: slots[k])
        return d >= r.entryDay && (r.endDay.map { d <= $0 } ?? true)
      }
      if let a = inside.first, let b = inside.last {
        let x0 = x(a) + 1, x1 = x(b) + ws[b] - 1, y = top - 18
        ctx.setStrokeColor(grey.cgColor)
        ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: x0, y: y + 5))
        ctx.addLine(to: CGPoint(x: x0, y: y))
        ctx.addLine(to: CGPoint(x: x1, y: y))
        ctx.addLine(to: CGPoint(x: x1, y: y + 5))
        ctx.strokePath()
        let f = font(9, .semibold)
        let label = NSAttributedString(string: " recovery ", attributes: [.font: f])
        let lw = label.size().width
        let lx = max(x0, min(x1 - lw, (x0 + x1) / 2 - lw / 2))
        ctx.setFillColor(TKMStyle.Color.cellBackground.cgColor)
        ctx.fill(CGRect(x: lx, y: y - 6, width: lw, height: 12))
        text("recovery", f, grey, at: CGPoint(x: lx + lw / 2, y: y))
      }
    }

    for (k, slot) in slots.enumerated() {
      let w = ws[k]
      let x0 = x(k), cx = x0 + w / 2
      let cw = max(0.6, w - (w > 6 ? 1 : 0))
      let stage = self.stage(of: slot)
      // As tall as its stage, evenly above and below the middle line, so the strip reads as a
      // chart of the climb (Dave, 22 Dec).
      let h = colH * ItemTimeline.heightShare(stage: stage)
      let rect = CGRect(x: x0, y: mid - h / 2, width: cw, height: h)
      let path = UIBezierPath(roundedRect: rect, cornerRadius: w > 8 ? 2 : 0)
      switch slot {
      case let .day(i):
        let c = layout.columns[i]
        ItemTimeline.fill(stage: stage).withAlphaComponent(c.coarse ? 0.7 : 1).setFill()
        path.fill()
        if i < layout.passedAt { hatch(ctx, path: path, rect: rect) }
        // What it was taken for, the meaning's at the top edge and the reading's at the bottom.
        for (axis, y, ink) in [("meaning", rect.minY + 8, ItemTimeline.meaningInk),
                               ("reading", rect.maxY - 8, ItemTimeline.readingInk)] {
          let mine = c.mixups.filter { $0.axis == axis && $0.target != nil }
          guard !mine.isEmpty else { continue }
          var counts = [Int64: (n: Int, acc: Bool)]()
          for m in mine { let t = m.target!
            counts[t] = ((counts[t]?.n ?? 0) + 1, (counts[t]?.acc ?? false) || m.accounted)
          }
          let top1 = counts
            .sorted {
              $0.value.n > $1.value.n || ($0.value.n == $1.value.n && $0.value.acc && !$1.value.acc)
            }[0]
          let g = String(glyph(top1.key).prefix(2))
          let size: CGFloat = g.count > 1 ? 8.5 : 10.5
          let f = UIFont(name: "HiraginoSans-W6", size: size) ?? font(size, .semibold)
          if w >= CGFloat(min(2, g.count)) * size * 0.95 {
            let shown = g + (counts.count > 1 ? "+" : "")
            text(shown, f, UIColor.white.withAlphaComponent(top1.value.acc ? 1 : 0.6),
                 at: CGPoint(x: cx, y: y), stroke: UIColor.black.withAlphaComponent(0.45))
          } else {
            let d = UIBezierPath()
            d.move(to: CGPoint(x: cx, y: y - 2.6))
            d.addLine(to: CGPoint(x: cx + 2.6, y: y))
            d.addLine(to: CGPoint(x: cx, y: y + 2.6))
            d.addLine(to: CGPoint(x: cx - 2.6, y: y))
            d.close()
            ink.setFill()
            d.fill()
          }
        }
        // The day's one number.
        if c.wrong > 0 {
          text("\(c.wrong)", font(min(12, max(7, w * 1.25)), .bold), .white,
               at: CGPoint(x: cx, y: mid),
               stroke: UIColor.black.withAlphaComponent(0.35))
        }
      case let .session(s):
        // A session: outlined in the stage it was at, its number in place of a count.
        let ink = ItemTimeline.fill(stage: stage)
        ink.withAlphaComponent(0.12).setFill()
        path.fill()
        ink.setStroke()
        path.lineWidth = 1.5
        path.stroke()
        text("\(recovery?.sessions[s].number ?? s + 1)", font(min(12, max(7, w * 1.2)), .bold), ink,
             at: CGPoint(x: cx, y: mid))
      }
      if selected == k {
        let hl = UIBezierPath(roundedRect: rect.insetBy(dx: -1.5, dy: -1.5), cornerRadius: 3)
        TKMStyle.Color.label.setStroke()
        hl.lineWidth = 1.5
        hl.stroke()
      }
      // The join to its day on the date bar.
      let xd = xt(day(of: slot))
      // From a full-height column's foot, whatever this column's height: a shorter one leaves a
      // gap above it.
      let j0 = top + colH + 1
      ctx.setStrokeColor(faint.cgColor)
      ctx.setLineWidth(0.6)
      ctx.move(to: CGPoint(x: cx, y: j0))
      ctx.addCurve(to: CGPoint(x: xd, y: rulerY - 2), control1: CGPoint(x: cx, y: j0 + 10),
                   control2: CGPoint(x: xd, y: rulerY - 12))
      ctx.strokePath()
    }

    // The date bar: the same stages along true time.
    for (i, c) in layout.columns.enumerated() {
      let a = xt(c.day)
      let b = i + 1 < layout.columns.count ? xt(layout.columns[i + 1].day) : left + span
      let r = CGRect(x: a, y: rulerY, width: max(0.6, b - a), height: rulerH)
      ItemTimeline.fill(stage: c.stage).setFill()
      ctx.fill(r)
      if i < layout.passedAt { hatch(ctx, path: UIBezierPath(rect: r), rect: r) }
    }
    if let capture = layout.capture, ItemTimeline.dayMillis(capture) > layout.t0 {
      let xc = xt(capture)
      ctx.setStrokeColor(ItemStatsCard.adaptive(0x0B7285, 0x3BC9DB).cgColor)
      ctx.setLineWidth(1.2)
      ctx.move(to: CGPoint(x: xc, y: rulerY - 3))
      ctx.addLine(to: CGPoint(x: xc, y: rulerY + rulerH + 3))
      ctx.strokePath()
    }
    if let s = selected, slots.indices.contains(s) {
      let xd = xt(day(of: slots[s]))
      let t = UIBezierPath()
      t.move(to: CGPoint(x: xd, y: rulerY - 1))
      t.addLine(to: CGPoint(x: xd - 3.5, y: rulerY - 6))
      t.addLine(to: CGPoint(x: xd + 3.5, y: rulerY - 6))
      t.close()
      TKMStyle.Color.label.setFill()
      t.fill()
    }
    // The months, spaced so their labels don't meet.
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let t0 = Date(timeIntervalSince1970: layout.t0 / 1000),
        t1 = Date(timeIntervalSince1970: layout.t1 / 1000)
    let months = (layout.t1 - layout.t0) / (30.4 * 86_400_000)
    let every = months > 30 ? 6 : months > 14 ? 3 : months > 6 ? 2 : 1
    var lastX = -CGFloat.infinity
    let f = font(9, .regular)
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_AU")
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = "MMM yy"
    var mo = calendar.date(from: calendar.dateComponents([.year, .month], from: t0))!
    mo = calendar.date(byAdding: .month, value: 1, to: mo)!
    while mo < t1 {
      defer { mo = calendar.date(byAdding: .month, value: 1, to: mo)! }
      if (calendar.component(.month, from: mo) - 1) % every != 0 { continue }
      let tx = left + CGFloat((mo.timeIntervalSince1970 * 1000 - layout.t0) / max(86_400_000,
                                                                                  layout.t1 - layout
                                                                                    .t0)) * span
      if tx - lastX < 9 * 3.6 || tx > left + span - 8 { continue }
      lastX = tx
      ctx.setStrokeColor(faint.cgColor)
      ctx.setLineWidth(1)
      ctx.move(to: CGPoint(x: tx, y: rulerY + rulerH))
      ctx.addLine(to: CGPoint(x: tx, y: rulerY + rulerH + 3))
      ctx.strokePath()
      text(formatter.string(from: mo), f, grey, at: CGPoint(x: tx, y: rulerY + rulerH + 10))
    }
    // The window: a faint box round the columns at full width, and while a drag slides it, its
    // dates in a chip under the strip (the sink's `mt-win`).
    if windowed {
      let span = ItemTimeline.windowSpan(n, span: Double(self.span), target: Double(target),
                                         focus: focus)
      let at = { (u: Double) -> CGFloat in
        let i = min(n - 1, Int(u.rounded(.down)))
        return xs[i] + CGFloat(u - Double(i)) * ws[i]
      }
      let xa = at(span.start)
      let xb = span.start + Double(span.count) >= Double(n) ? left + self.span
        : at(span.start + Double(span.count))
      let box = UIBezierPath(roundedRect: CGRect(x: xa - 1, y: top - 3, width: xb - xa + 2,
                                                 height: colH + 6), cornerRadius: 4)
      faint.setStroke()
      box.lineWidth = 1
      box.stroke()
      if scrubbing {
        let i0 = min(n - 1, Int(span.start.rounded())), i1 = min(n - 1,
                                                                 max(i0,
                                                                     Int((span
                                                                         .start +
                                                                         Double(span.count))
                                                                       .rounded()) - 1))
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_AU")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "d MMM yy"
        let date = { (k: Int) in
          f
            .string(from: Date(timeIntervalSince1970: ItemTimeline
                .dayMillis(self.day(of: self.slots[k])) / 1000 + 43200))
        }
        let label = NSAttributedString(string: "\(date(i0)) – \(date(i1))",
                                       attributes: [.font: font(9.5, .semibold),
                                                    .foregroundColor: TKMStyle.Color.label])
        let size = label.size()
        let cw = size.width + 14, ch = size.height + 6
        let cx = max(left + cw / 2, min(left + self.span - cw / 2, (xa + xb) / 2))
        let chip = UIBezierPath(roundedRect: CGRect(x: cx - cw / 2, y: top + colH + 3, width: cw,
                                                    height: ch), cornerRadius: ch / 2)
        TKMStyle.Color.cellBackground.setFill()
        chip.fill()
        faint.setStroke()
        chip.stroke()
        label.draw(at: CGPoint(x: cx - size.width / 2, y: top + colH + 6))
      }
    }

    // M and R.
    text("M", font(8, .bold), ItemTimeline.meaningInk, at: CGPoint(x: 1, y: top + 7),
         centred: false)
    text("R", font(8, .bold), ItemTimeline.readingInk, at: CGPoint(x: 1, y: top + colH - 7),
         centred: false)
  }

  /// The sink's hatching: thin light lines at 45°, inside `path`.
  private func hatch(_ ctx: CGContext, path: UIBezierPath, rect: CGRect) {
    ctx.saveGState()
    path.addClip()
    ctx.setStrokeColor(UIColor.white.withAlphaComponent(0.28).cgColor)
    ctx.setLineWidth(1.4)
    var x = rect.minX - rect.height
    while x < rect.maxX {
      ctx.move(to: CGPoint(x: x, y: rect.maxY))
      ctx.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
      x += 4
    }
    ctx.strokePath()
    ctx.restoreGState()
  }
}

/// A tapped column's card (the sink's `colCard`): the day and its stage, the answers on each side,
/// and what it was taken for; or a Recovery session's number, day and answers.
final class ItemTimelineCard: UIStackView {
  private let layout: ItemTimeline.Layout
  private let recovery: ItemTimeline.Recovery?
  private let glyph: (Int64) -> String
  /// The item's own characters, for its mix-ups' arrows.
  private let me: String

  init(layout: ItemTimeline.Layout, recovery: ItemTimeline.Recovery?, me: String,
       glyph: @escaping (Int64) -> String) {
    self.layout = layout
    self.recovery = recovery
    self.me = me
    self.glyph = glyph
    super.init(frame: .zero)
    axis = .horizontal
    spacing = 10
    alignment = .top
    isLayoutMarginsRelativeArrangement = true
    layoutMargins = UIEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
    layer.cornerRadius = 12
    layer.cornerCurve = .continuous
  }

  @available(*, unavailable) required init(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private static func date(_ day: String) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_AU")
    f.timeZone = TimeZone(identifier: "UTC")
    f.dateFormat = "EEE d MMM yyyy"
    return f.string(from: Date(timeIntervalSince1970: ItemTimeline.dayMillis(day) / 1000 + 43200))
  }

  private func line(_ parts: [(String, UIColor, UIFont.Weight)], size: CGFloat = 13) -> UILabel {
    let out = NSMutableAttributedString()
    for (s, c, w) in parts {
      out.append(NSAttributedString(string: s, attributes: [
        .font: ItemStatsCard.font(size, w), .foregroundColor: c,
      ]))
    }
    let l = UILabel()
    l.attributedText = out
    l.numberOfLines = 0
    l.adjustsFontForContentSizeCategory = true
    return l
  }

  /// The left side: the arrow and the stage, large, with the date small beneath (Dave, 22 Dec).
  private func stageSide(_ title: String, _ change: ItemTimeline.Change?, _ day: String) -> UIView {
    let arrow = change.map { $0 == .down ? "▼ " : "▲ " } ?? ""
    let big = line([(arrow + title, .white, .bold)], size: 17)
    big.accessibilityLabel = (change.map { $0 == .down ? "Down to " : "Up to " } ?? "") + title
    let date = line([(Self.date(day), UIColor.white.withAlphaComponent(0.85), .regular)], size: 12)
    let stack = UIStackView(arrangedSubviews: [big, date])
    stack.axis = .vertical
    stack.alignment = .leading
    stack.spacing = 1
    stack.setContentHuggingPriority(.required, for: .horizontal)
    stack.setContentCompressionResistancePriority(.required, for: .horizontal)
    return stack
  }

  private static let soft = UIColor.white.withAlphaComponent(0.82)

  /// "Meaning  ✓1 ✕1", and beneath it, small, its retries and skips. On a line of their own: run on
  /// after the counts they wrapped mid-phrase on a narrow card ("1 on / a retry").
  private func side(_ name: String, _ b: ItemTimeline.Counts) -> [UILabel] {
    let counts = line([(name + "  ", .white, .semibold), ("✓\(b.ok)  ✕\(b.wrong)", .white, .bold)],
                      size: 15)
    counts.textAlignment = .right
    var more = [String]()
    if b.wrong > b.wrongClean { more.append("\(b.wrong - b.wrongClean) on a retry") }
    if b.skip > 0 { more.append("\(b.skip) skipped") }
    counts.accessibilityLabel = "\(name): \(b.ok) right, \(b.wrong) wrong" +
      (more.isEmpty ? "" : ", " + more.joined(separator: ", "))
    guard !more.isEmpty else { return [counts] }
    let note = line([(name.lowercased() + ": " + more.joined(separator: " · "), Self.soft,
                      .regular)], size: 11.5)
    note.textAlignment = .right
    note.isAccessibilityElement = false
    return [counts, note]
  }

  private var shown: ItemTimeline.Slot?

  override func traitCollectionDidChange(_ previous: UITraitCollection?) {
    super.traitCollectionDidChange(previous)
    if let s = shown, previous?.preferredContentSizeCategory != traitCollection
      .preferredContentSizeCategory { show(s) }
  }

  func show(_ slot: ItemTimeline.Slot) {
    shown = slot
    arrangedSubviews.forEach { $0.removeFromSuperview() }
    // The counts, on the right, right-aligned.
    let left = UIStackView()
    left.axis = .vertical
    left.alignment = .trailing
    left.spacing = 2
    let small = { (text: String) -> UILabel in
      let l = self.line([(text, Self.soft, .regular)], size: 11.5)
      l.textAlignment = .right
      return l
    }
    switch slot {
    case let .day(i):
      let c = layout.columns[i]
      backgroundColor = ItemTimeline.cardFill(stage: c.stage)
      if c.coarse {
        left.addArrangedSubview(small(c.marks.joined(separator: ", ").capitalized +
            " · WaniKani date"))
      } else if !c.marks.isEmpty {
        left.addArrangedSubview(small(c.marks.joined(separator: ", ").capitalized))
      }
      for (name, b) in [("Meaning", c.meaning), ("Reading", c.reading)]
        where b.ok + b.wrong + b.skip > 0 {
        side(name, b).forEach(left.addArrangedSubview)
      }
      // Each item it was taken for, once, with the side: "減 → 域 · meaning" (Dave, 22 Dec).
      var seen = [Int64: Set<String>]()
      var order = [Int64]()
      for m in c.mixups {
        guard let t = m.target else { continue }
        if seen[t] == nil { order.append(t) }
        seen[t, default: []].insert(m.axis)
      }
      for t in order {
        let axes = ["meaning", "reading"].filter { seen[t]!.contains($0) }.joined(separator: ", ")
        let l = line([(me + " → ", Self.soft, .regular), (glyph(t), .white, .semibold),
                      (" · " + axes, Self.soft, .regular)], size: 12)
        l.textAlignment = .right
        left.addArrangedSubview(l)
      }
      // And each item taken for it, with how often: "域 → 減 ×2".
      var by = [Int64: Int]()
      var byOrder = [Int64]()
      for s in c.takenBy {
        if by[s] == nil { byOrder.append(s) }
        by[s, default: 0] += 1
      }
      for s in byOrder {
        let l = line([(glyph(s), .white, .semibold), (" → " + me + " ×\(by[s]!)", Self.soft,
                                                      .regular)], size: 12)
        l.textAlignment = .right
        left.addArrangedSubview(l)
      }
      if c.wrong == 0, c.meaning.ok + c.reading.ok == 0, !c.coarse, c.marks.isEmpty {
        left.addArrangedSubview(small("No answers logged"))
      }
      addArrangedSubview(stageSide(StackScreens.stageName(c.stage),
                                   ItemTimeline.change(layout, at: i), c.day))
      addArrangedSubview(left)
    case let .session(s):
      guard let r = recovery, r.sessions.indices.contains(s) else { return }
      let x = r.sessions[s]
      let stage = layout.columns.last { $0.day <= x.day }?.stage ?? 1
      backgroundColor = ItemTimeline.cardFill(stage: stage)
      let counts = line([("✓\(x.right)  ✕\(x.wrong)", .white, .bold)], size: 15)
      counts.textAlignment = .right
      left.addArrangedSubview(counts)
      left.addArrangedSubview(small("Not counted in the day's total"))
      addArrangedSubview(stageSide("Recovery session \(x.number)", nil, x.day))
      addArrangedSubview(left)
    }
  }
}

extension ItemStatsCard {
  /// The History page's Timeline section: the strip, and the tapped column's card beneath, the
  /// latest day's at first.
  static func addTimeline(_ layout: ItemTimeline.Layout, recovery: ItemTimeline.Recovery?,
                          me: String, left: ItemTimeline.LeftOut,
                          glyph: @escaping (Int64) -> String, to model: MutableTableModel) {
    guard !layout.columns.isEmpty else { return }
    model.add(section: "Timeline")
    if left.mixups {
      model.sections[model.sections.count - 1].headerAccessory =
        HiddenMark.headerButton(HiddenMark.others)
    }
    model.add(ItemCardRow(id: "ItemTimeline") {
      let strip = ItemTimelineView(layout: layout, recovery: recovery, glyph: glyph)
      let card = ItemTimelineCard(layout: layout, recovery: recovery, me: me, glyph: glyph)
      let slots = ItemTimeline.slots(layout, recovery: recovery)
      let stack = UIStackView(arrangedSubviews: [strip, card])
      stack.axis = .vertical
      stack.spacing = 8
      strip.onSelect = { [weak stack] i in
        card.show(slots[i])
        // The card's height changes: the table has to measure the row again.
        var v: UIView? = stack
        while let s = v, !(s is UITableView) { v = s.superview }
        if let table = v as? UITableView { table.beginUpdates()
          table.endUpdates()
        }
      }
      if let last = slots.indices.last {
        strip.selected = last
        card.show(slots[last])
      }
      return stack
    })
  }
}
