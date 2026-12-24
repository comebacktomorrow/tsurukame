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
import WaniKaniAPI

// FORK-ONLY. History's lens, drawn (docs/ITEM-HISTORY.md, step 4): ItemLens.swift's layout in the
// sink's colours (views/mini.css), after the History page's timeline. Each sector's kind has a
// button on the circle's edge, turned to follow it, with the kind's full count; it opens the kind's
// list ("A count, tapped"). A kind the phone's data can't fill says "not available", never 0.
struct ItemLensPage {
  var pie: ItemLens.PieLayout
  var centreType: TKMSubject.TypeEnum
  var source: String
  var available: Set<String>
  var partial: Set<String>
  /// Every item the lens might draw or list: its characters and type.
  var others: [Int64: (glyph: String, type: TKMSubject.TypeEnum)]
  /// Mix-ups with each item, both ways, in encounters.
  var mixups: [Int64: Int]

  /// `via` gives what LensVia's rules read: asked for only when a mix-up has no link.
  static func make(subject: TKMSubject, source: ItemLensSource, mixups: ItemTimeline.Mixups,
                   lookup: (Int64) -> TKMSubject?, assignment: (Int64) -> TKMAssignment?,
                   via: () -> LensVia.Source) -> ItemLensPage {
    let input = ItemLens.input(subject: subject, source: source, mixups: mixups, lookup: lookup,
                               assignment: assignment)
    let pie = ItemLens.pie(input, available: source.available) {
      LensVia.wedges(for: $0, on: subject.id, via())
    }
    var others = [Int64: (glyph: String, type: TKMSubject.TypeEnum)]()
    for list in pie.byKind.values {
      for e in list where others[e.id] == nil {
        if let s = lookup(e.id) { others[e.id] = (ItemMistakesPage.name(s), s.subjectType) }
      }
    }
    var counts = [Int64: Int]()
    for p in ItemMistakes.pairs(ItemMistakes.confusions(mixups, id: subject.id), id: subject.id) {
      counts[p.other] = p.total
    }
    return ItemLensPage(pie: pie, centreType: subject.subjectType, source: source.name,
                        available: source.available, partial: source.partial, others: others,
                        mixups: counts)
  }
}

extension ItemLens {
  /// The sink's kind colours (views/mini.css), light and dark.
  static func ink(_ kind: String) -> UIColor {
    switch kind {
    case "look": return ItemStatsCard.adaptive(0x7048E8, 0xB197FC)
    case "parts": return ItemStatsCard.adaptive(0x2B8A3E, 0x69DB7C)
    case "sound": return ItemStatsCard.adaptive(0xA07000, 0xFFD43B)
    case "meaning": return ItemStatsCard.adaptive(0x1C7ED6, 0x74C0FC)
    case "words": return ItemStatsCard.adaptive(0xA61E4D, 0xF783AC)
    case "twin": return ItemStatsCard.adaptive(0x868E96, 0xADB5BD)
    default: return ItemStatsCard.adaptive(0x495057, 0xCED4DA)
    }
  }
}

final class ItemLensView: UIView {
  private let page: ItemLensPage
  var onItem: ((Int64) -> Void)?
  var onKind: ((String) -> Void)?
  /// One clear button per kind's label: its taps and VoiceOver.
  private var chips = [UIButton]()
  private typealias P = ItemLens.Pie

  init(page: ItemLensPage) {
    self.page = page
    super.init(frame: .zero)
    backgroundColor = .clear
    contentMode = .redraw
    isOpaque = false
    heightAnchor.constraint(equalTo: widthAnchor,
                            multiplier: CGFloat(page.pie.height / P.width)).isActive = true
    for (i, w) in page.pie.wedges.enumerated() {
      let b = UIButton(type: .custom)
      b.tag = i
      b.addTarget(self, action: #selector(chipTapped(_:)), for: .touchUpInside)
      let label = ItemLens.kinds.first { $0.key == w.key }?.label ?? w.key
      b.accessibilityLabel = "\(label): \(w.total)"
      b.accessibilityHint = "Lists every item that \(label.lowercased())"
      chips.append(b)
      addSubview(b)
    }
    addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func traitCollectionDidChange(_ previous: UITraitCollection?) {
    super.traitCollectionDidChange(previous)
    setNeedsLayout()
    setNeedsDisplay()
  }

  private var scale: CGFloat { bounds.width / CGFloat(P.width) }
  private func point(_ x: Double, _ y: Double) -> CGPoint {
    CGPoint(x: CGFloat(x) * scale, y: CGFloat(y) * scale)
  }

  private func polar(_ r: Double, _ a: Double) -> CGPoint {
    point(P.cx + r * cos(a), P.cy + r * sin(a))
  }

  // MARK: Labels

  private struct Label {
    var text: NSAttributedString
    var width: Double
    var half: Double
    var flipped: Bool
  }

  /// "parts 88 ›", in units of the drawing, shrunk to fit its wedge so labels never meet.
  private func label(_ w: ItemLens.PieWedge) -> Label {
    let short = ItemLens.short[w.key] ?? w.key
    func build(_ f: CGFloat) -> NSAttributedString {
      let out = NSMutableAttributedString(string: short + " ", attributes: [
        .font: UIFont.systemFont(ofSize: 12.5 * f, weight: .semibold),
        .foregroundColor: UIColor.white,
      ])
      out.append(NSAttributedString(string: "\(w.total)", attributes: [
        .font: UIFont.systemFont(ofSize: 14 * f, weight: .heavy), .foregroundColor: UIColor.white,
      ]))
      out.append(NSAttributedString(string: " ›", attributes: [
        .font: UIFont.systemFont(ofSize: 12.5 * f, weight: .semibold),
        .foregroundColor: UIColor.white,
      ]))
      return out
    }
    // Grows with the reader's text size, up to a third bigger, but never past its wedge.
    let grow = min(UIFontMetrics(forTextStyle: .footnote).scaledValue(for: 1), 1.33)
    var text = build(grow)
    var width = Double(text.size().width)
    let room = 2 * w.half * P.labelR * 0.92 - P.labelWidth
    if width > room, room > 0 {
      text = build(grow * CGFloat(room / width))
      width = Double(text.size().width)
    }
    let flipped = sin(w.mid) > 0.02
    return Label(text: text, width: width, half: (width / 2 + 4) / P.labelR, flipped: flipped)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    for (i, w) in page.pie.wedges.enumerated() {
      let l = label(w)
      let pts = stride(from: -l.half, through: l.half, by: l.half / 4).map {
        polar(P.labelR, w.mid + $0)
      }
      let pad = CGFloat(P.labelWidth / 2 + 4) * scale
      let xs = pts.map(\.x), ys = pts.map(\.y)
      chips[i].frame = CGRect(x: xs.min()! - pad, y: ys.min()! - pad,
                              width: xs.max()! - xs.min()! + pad * 2,
                              height: ys.max()! - ys.min()! + pad * 2)
    }
  }

  @objc private func chipTapped(_ b: UIButton) {
    onKind?(page.pie.wedges[b.tag].key)
  }

  /// A tile or dot under a tap: the nearest whose box, a little enlarged, holds it.
  @objc private func tapped(_ g: UITapGestureRecognizer) {
    let p = g.location(in: self)
    let x = Double(p.x / scale), y = Double(p.y / scale)
    var best: (Int64, Double)?
    for n in page.pie.nodes {
      let w = max(n.w, 10) / 2 + 3, h = max(n.h, 10) / 2 + 3
      guard abs(n.x - x) <= w, abs(n.y - y) <= h else { continue }
      let d = hypot(n.x - x, n.y - y)
      if best == nil || d < best!.1 { best = (n.id, d) }
    }
    if let b = best { onItem?(b.0) }
  }

  override var accessibilityElements: [Any]? {
    get {
      let e = UIAccessibilityElement(accessibilityContainer: self)
      let L = page.pie
      e.accessibilityLabel = "Neighbours of \(L.centre): " + L.wedges.map { w in
        "\(ItemLens.kinds.first { $0.key == w.key }?.label ?? w.key) \(w.total)"
      }.joined(separator: ", ")
      e.accessibilityFrameInContainerSpace = bounds
      e.accessibilityCustomActions = L.nodes.filter { $0.shape != "dot" }.prefix(30).map { n in
        UIAccessibilityCustomAction(name: "Open \(n.text)") { [weak self] _ in
          self?.onItem?(n.id)
          return true
        }
      }
      return [e] + chips
    }
    set {}
  }

  // MARK: Drawing

  /// A band of a wedge, its corners rounded.
  private func sector(_ r0: Double, _ r1: Double, _ mid: Double, _ half: Double) -> UIBezierPath {
    let c = 5.0
    let a0 = mid - half, a1 = mid + half
    let p = UIBezierPath()
    let s = scale
    let centre = point(P.cx, P.cy)
    p.move(to: polar(r0, a0 + c / r0))
    p.addArc(withCenter: centre, radius: CGFloat(r0) * s, startAngle: CGFloat(a0 + c / r0),
             endAngle: CGFloat(a1 - c / r0), clockwise: true)
    p.addQuadCurve(to: polar(r0 + c, a1), controlPoint: polar(r0, a1))
    p.addLine(to: polar(r1 - c, a1))
    p.addQuadCurve(to: polar(r1, a1 - c / r1), controlPoint: polar(r1, a1))
    p.addArc(withCenter: centre, radius: CGFloat(r1) * s, startAngle: CGFloat(a1 - c / r1),
             endAngle: CGFloat(a0 + c / r1), clockwise: false)
    p.addQuadCurve(to: polar(r1 - c, a0), controlPoint: polar(r1, a0))
    p.addLine(to: polar(r0 + c, a0))
    p.addQuadCurve(to: polar(r0, a0 + c / r0), controlPoint: polar(r0, a0))
    p.close()
    return p
  }

  override func draw(_: CGRect) {
    guard let ctx = UIGraphicsGetCurrentContext() else { return }
    let L = page.pie
    let s = scale
    let fg = TKMStyle.Color.label, muted = TKMStyle.Color.grey33
    let burnedInk = ItemLens.burnedInk

    // The wedges, three bands each, the strongest innermost.
    for w in L.wedges {
      for (ring, alpha) in [(3, 0.24), (2, 0.14), (1, 0.07)] {
        let (r0, r1) = P.band(ring)
        ItemLens.ink(w.key).withAlphaComponent(CGFloat(alpha)).setFill()
        sector(r0, r1, w.mid, w.half).fill()
      }
    }

    // Dots, under everything else.
    for n in L.nodes where n.shape == "dot" {
      (n.burned ? burnedInk.withAlphaComponent(0.4) : ItemLens.ink(n.kind).withAlphaComponent(0.65))
        .setFill()
      let r = CGFloat(P.dotR) * s, c = point(n.x, n.y)
      UIBezierPath(ovalIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)).fill()
    }

    // Arrows, then the tiles over them.
    for a in L.arrows {
      let ink = a.axis == "meaning" ? ItemTimeline.meaningInk : ItemTimeline.readingInk
      let st = point(a.start.x, a.start.y), cp = point(a.control.x, a.control.y),
          en = point(a.end.x, a.end.y)
      let p = UIBezierPath()
      p.move(to: st)
      p.addQuadCurve(to: en, controlPoint: cp)
      p.lineWidth = CGFloat(a.width) * s
      p.lineCapStyle = .round
      if !a.accounted { p.setLineDash([4 * s, 3 * s], count: 2, phase: 0) }
      ink.setStroke()
      p.stroke()
      let ang = atan2(en.y - cp.y, en.x - cp.x), m = 6 * s
      let head = UIBezierPath()
      head.move(to: CGPoint(x: en.x + cos(ang) * m * 0.2, y: en.y + sin(ang) * m * 0.2))
      head.addLine(to: CGPoint(x: en.x - cos(ang) * m + sin(ang) * m / 2,
                               y: en.y - sin(ang) * m - cos(ang) * m / 2))
      head.addLine(to: CGPoint(x: en.x - cos(ang) * m - sin(ang) * m / 2,
                               y: en.y - sin(ang) * m + cos(ang) * m / 2))
      head.close()
      ink.setFill()
      head.fill()
    }
    let tileFont = UIFont(name: TKMStyle.japaneseFontName, size: 14 * s) ??
      .systemFont(ofSize: 16 * s)
    // Bare characters in their wedge's colour, as the dots are (Dave, 22 Dec), grey once burned.
    for n in L.nodes where n.shape == "glyph" {
      let f = UIFont(name: TKMStyle.japaneseFontName, size: CGFloat(n.h) * s) ??
        .systemFont(ofSize: CGFloat(n.h) * s)
      let ink = n.burned ? burnedInk : ItemLens.ink(n.kind)
      let t = NSAttributedString(string: n.text, attributes: [.font: f, .foregroundColor: ink])
      let ts = t.size(), c = point(n.x, n.y)
      t.draw(at: CGPoint(x: c.x - ts.width / 2, y: c.y - ts.height / 2))
    }
    // Mix-ups as the web draws them: a ringed pill, dashed when no link joins them.
    for n in L.nodes where n.tile {
      let c = point(n.x, n.y)
      let r = CGRect(x: c.x - CGFloat(n.w / 2) * s, y: c.y - CGFloat(n.h / 2) * s,
                     width: CGFloat(n.w) * s, height: CGFloat(n.h) * s)
      ctx.saveGState()
      if n.burned { ctx.setAlpha(0.5) }
      let pill = UIBezierPath(roundedRect: r, cornerRadius: r.height / 2)
      TKMStyle.Color.cellBackground.setFill()
      pill.fill()
      if n.kind == "silent" { pill.setLineDash([3 * s, 2 * s], count: 2, phase: 0) }
      pill.lineWidth = 1.3 * s
      TKMStyle.Color.label.setStroke()
      pill.stroke()
      let t = NSAttributedString(string: n.text, attributes: [.font: tileFont,
                                                              .foregroundColor: TKMStyle.Color
                                                                .label])
      let ts = t.size()
      t.draw(at: CGPoint(x: c.x - ts.width / 2, y: c.y - ts.height / 2))
      ctx.restoreGState()
    }
    if let y = L.silentY {
      let t = NSAttributedString(string: "no link", attributes: [
        .font: UIFont.systemFont(ofSize: 11 * s), .foregroundColor: muted,
      ])
      let ts = t.size(), c = point(P.cx, y + P.pillH / 2 + 10)
      t.draw(at: CGPoint(x: c.x - ts.width / 2, y: c.y - ts.height / 2))
    }
    for m in L.more {
      let t = NSAttributedString(string: "+\(m.n)", attributes: [
        .font: UIFont.systemFont(ofSize: 9.5 * s, weight: .semibold), .foregroundColor: muted,
      ])
      let ts = t.size(), c = point(m.x, m.y)
      t.draw(at: CGPoint(x: c.x - ts.width / 2, y: c.y - ts.height / 2))
    }

    // The hub: the item in its type's colour, with a thin ring.
    let centre = point(P.cx, P.cy)
    ctx.setStrokeColor(ItemStatsCard.adaptive(0xD8CFBD, 0x4A453D).cgColor)
    ctx.setLineWidth(1)
    let rr = CGFloat(P.ringR) * s
    ctx.strokeEllipse(in: CGRect(x: centre.x - rr, y: centre.y - rr, width: rr * 2, height: rr * 2))
    let hr = CGFloat(P.hubR) * s
    ItemStatsCard.color(page.centreType).setFill()
    UIBezierPath(ovalIn: CGRect(x: centre.x - hr, y: centre.y - hr, width: hr * 2,
                                height: hr * 2)).fill()
    let size: CGFloat = [30, 30, 20, 15, 12][min(4, L.centre.count)]
    let ct = NSAttributedString(string: L.centre, attributes: [
      .font: UIFont(name: TKMStyle.japaneseFontName, size: size * s) ??
        .systemFont(ofSize: size * s),
      .foregroundColor: UIColor.white,
    ])
    let cs = ct.size()
    ct.draw(at: CGPoint(x: centre.x - cs.width / 2, y: centre.y - cs.height / 2))

    // Each kind's label: a filled strip just outside its wedge, the text along it.
    for w in L.wedges {
      let l = label(w)
      // The deeper, light-mode shade in both modes: white text needs it.
      ItemLens.ink(w.key).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        .setStroke()
      let strip = UIBezierPath(arcCenter: centre, radius: CGFloat(P.labelR) * s,
                               startAngle: CGFloat(w.mid - l.half),
                               endAngle: CGFloat(w.mid + l.half), clockwise: true)
      strip.lineWidth = CGFloat(P.labelWidth) * s
      strip.lineCapStyle = .round
      strip.stroke()
      curved(l, w.mid, ctx)
    }

    // Kinds the phone's data can't fill. One with no links just isn't there.
    let na = L.quiet.filter { !$0.available }
    if !na.isEmpty {
      let q = na.map { "\(ItemLens.short[$0.key] ?? $0.key) n/a" }
        .joined(separator: "   ·   ")
      let t = NSAttributedString(string: q, attributes: [
        .font: UIFont.systemFont(ofSize: 12.5 * s), .foregroundColor: muted,
      ])
      let ts = t.size(), c = point(P.cx, L.height - 12)
      t.draw(at: CGPoint(x: c.x - ts.width / 2, y: c.y - ts.height / 2))
    }
    _ = fg
  }

  /// The label's characters one by one along the strip: clockwise on the top half, and on the
  /// bottom half anticlockwise and turned over, so it always reads left to right.
  private func curved(_ l: Label, _ mid: Double, _ ctx: CGContext) {
    let s = scale
    let centre = point(P.cx, P.cy)
    let r = CGFloat(P.labelR) * s
    var x = 0.0
    let total = l.width
    l.text.enumerateAttributes(in: NSRange(location: 0, length: l.text.length)) { attrs, range, _ in
      let run = (l.text.string as NSString).substring(with: range)
      for ch in run {
        let piece = NSAttributedString(string: String(ch), attributes: attrs.mapValues { v in
          if let f = v as? UIFont { return f.withSize(f.pointSize * s) }
          return v
        })
        let size = piece.size()
        let w = Double(size.width / s)
        let along = (x + w / 2 - total / 2) / P.labelR
        let a = l.flipped ? mid - along : mid + along
        ctx.saveGState()
        ctx.translateBy(x: centre.x + r * CGFloat(cos(a)), y: centre.y + r * CGFloat(sin(a)))
        ctx.rotate(by: CGFloat(l.flipped ? a - Double.pi / 2 : a + Double.pi / 2))
        piece.draw(at: CGPoint(x: -size.width / 2, y: -size.height / 2))
        ctx.restoreGState()
        x += w
      }
    }
  }
}

extension ItemStatsCard {
  /// History's lens section, after the timeline and above the mistakes.
  /// The header's terrain symbol is `network` when every kind is there (the bundle's link table),
  /// `network.slash` when some count only in part or not at all.
  static func addLens(_ page: ItemLensPage, left: ItemTimeline.LeftOut,
                      open: @escaping (Int64) -> Void,
                      list: @escaping (String) -> Void, terrain: @escaping () -> Void,
                      to model: MutableTableModel) {
    model.add(section: "Neighbours")
    let complete = page.partial.isEmpty && page.available.count == ItemLens.kinds.count
    model.sections[model.sections.count - 1].headerAccessory = HiddenMark
      .beside(TerrainSlice.headerButton(complete: complete, open: terrain), hides: left.mixups)
    model.add(ItemCardRow(id: "ItemLens") {
      let lens = ItemLensView(page: page)
      lens.onItem = open
      lens.onKind = list
      return lens
    })
  }
}

// MARK: - A kind's list ("A count, tapped")

/// Every item linked to this one by a kind: mix-ups first, then those linked two or more ways, then
/// this way only. Each tile opens its item.
final class ItemLensKindViewController: UITableViewController, TKMViewController {
  private let page: ItemLensPage
  private let kind: String
  private let services: TKMServices
  private var model: TableModel?

  init(page: ItemLensPage, kind: String, services: TKMServices) {
    self.page = page
    self.kind = kind
    self.services = services
    super.init(style: .insetGrouped)
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  var canSwipeToGoBack: Bool { true }

  override func viewDidLoad() {
    super.viewDidLoad()
    let label = ItemLens.kinds.first { $0.key == kind }?.label ?? kind
    let all = page.pie.byKind[kind] ?? []
    navigationItem.title = "\(label) · \(all.count)"
    navigationItem.largeTitleDisplayMode = .never
    tableView.backgroundColor = TKMStyle.Color.background
    let model = MutableTableModel(tableView: tableView)
    let groups: [(String, [(id: Int64, kinds: Int, confused: Bool)])] = [
      ("Mixed up", all.filter { $0.confused }),
      ("Linked several ways", all.filter { !$0.confused && $0.kinds >= 2 }),
      ("Only this way", all.filter { !$0.confused && $0.kinds < 2 }),
    ]
    for (title, items) in groups where !items.isEmpty {
      model.add(section: "\(title) · \(items.count)")
      let chips = items.map { e -> ChipsLabel.Chip in
        let o = page.others[e.id]
        let n = page.mixups[e.id] ?? 0
        return .init(id: e.id, tile: o?.glyph ?? "?",
                     tileColor: ItemStatsCard.color(o?.type ?? .kanji),
                     text: e.confused && n > 0 ? "×\(n)" : "")
      }
      model.add(ItemCardRow(id: "LensKind\(title)") { [weak self] in
        let l = ChipsLabel(chips: chips)
        l.onTap = { self?.open($0) }
        return l
      })
    }
    self.model = model
    tableView.reloadData()
  }

  private func open(_ id: Int64) {
    guard let s = services.localCachingClient?.getSubject(id: id) else { return }
    let vc = StoryboardScene.SubjectDetails.initialScene.instantiate()
    vc.setup(services: services, subject: s)
    navigationController?.pushViewController(vc, animated: true)
  }
}

extension ItemLens {
  /// Burned items' grey, characters and dots alike.
  static let burnedInk = ItemStatsCard.adaptive(0x9A9284, 0x7D7566)
}
