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

import UIKit

// FORK-ONLY. Ink and models on the drawing screen: plain round lines of one width, no pressure or
// tilt.
enum DrawInk {
  /// A smooth line through the points: curves between their midpoints.
  static func path(_ points: [CGPoint]) -> CGPath {
    let path = CGMutablePath()
    guard let first = points.first else { return path }
    path.move(to: first)
    guard points.count > 2 else {
      path.addLine(to: points.last!)
      return path
    }
    for i in 1 ..< points.count - 1 {
      let next = points[i + 1]
      path.addQuadCurve(to: i == points.count - 2 ? next
        : CGPoint(x: (points[i].x + next.x) / 2, y: (points[i].y + next.y) / 2),
        control: points[i])
    }
    return path
  }

  static func layer(width: CGFloat) -> CAShapeLayer {
    let layer = CAShapeLayer()
    layer.fillColor = nil
    layer.lineWidth = width
    layer.lineCap = .round
    layer.lineJoin = .round
    return layer
  }

  /// How many points make a real millimetre here. The judge allows for a hand's own unsteadiness in
  /// millimetres, so it has to know. iOS doesn't say: worked out from the screen's pixels per inch
  /// for its family, which are all within 3% (iPhone 15 Pro: 460 at 3 pixels a point, 6.04).
  static func pointsPerMm(screen: UIScreen, isPad: Bool) -> CGFloat {
    pointsPerMm(pixels: screen.nativeBounds.size, scale: screen.nativeScale, isPad: isPad)
  }

  static func pointsPerMm(pixels: CGSize, scale: CGFloat, isPad: Bool) -> CGFloat {
    let width = min(pixels.width, pixels.height)
    let ppi: CGFloat
    if isPad {
      ppi = width == 1488 ? 326 : 264 // the mini
    } else {
      switch width {
      case 640, 750, 828: ppi = 326
      case 1080: ppi = max(pixels.width, pixels.height) == 1920 ? 401 : 476 // Plus, mini
      default: ppi = 460
      }
    }
    return ppi / max(scale, 1) / 25.4
  }
}

/// The square's paper: a card with faint dashed lines through its middle.
class DrawPaperView: UIView {
  private let guides = CAShapeLayer()

  override init(frame: CGRect) {
    super.init(frame: frame)
    layer.cornerRadius = CaptureUI.cornerRadius
    layer.cornerCurve = .continuous
    layer.borderWidth = 1
    clipsToBounds = true
    guides.fillColor = nil
    guides.lineWidth = 1
    guides.lineDashPattern = [4, 5]
    layer.addSublayer(guides)
    recolor()
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func recolor() {
    backgroundColor = TKMStyle.Color.cellBackground
    traitCollection.performAsCurrent {
      layer.borderColor = TKMStyle.Color.cardBorder.cgColor
      guides.strokeColor = TKMStyle.Color.grey80.cgColor
    }
  }

  override func traitCollectionDidChange(_ previous: UITraitCollection?) {
    super.traitCollectionDidChange(previous)
    if traitCollection.hasDifferentColorAppearance(comparedTo: previous) { recolor() }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let path = CGMutablePath()
    path.move(to: CGPoint(x: bounds.midX, y: 0))
    path.addLine(to: CGPoint(x: bounds.midX, y: bounds.maxY))
    path.move(to: CGPoint(x: 0, y: bounds.midY))
    path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.midY))
    guides.path = path
  }
}

/// Strokes in a square, a model's or a drawing's, with one marked. Can draw them in order.
final class DrawStrokesView: DrawPaperView {
  /// Points in units of the square's side.
  private var strokes = [[CGPoint]]()
  private var marked: Int?
  private var numbered = Set<Int>()
  private var layers = [CAShapeLayer]()
  private var numbers = [UILabel]()
  private var laidOut = CGSize.zero

  /// `numbered`: the strokes to put their number beside (all from 0).
  func show(_ strokes: [[CGPoint]], marked: Int? = nil, numbered: Set<Int> = []) {
    self.strokes = strokes
    self.marked = marked
    self.numbered = numbered
    build()
  }

  private func build() {
    layers.forEach { $0.removeFromSuperlayer() }
    numbers.forEach { $0.removeFromSuperview() }
    let side = bounds.width
    laidOut = bounds.size
    guard side > 0 else { return }
    layers = strokes.map { stroke in
      let line = DrawInk.layer(width: max(2, side * 0.04))
      line.path = DrawInk.path(stroke.map { CGPoint(x: $0.x * side, y: $0.y * side) })
      return line
    }
    // The marked stroke lies over the others.
    for (i, line) in layers.enumerated() where i != marked { layer.addSublayer(line) }
    if let marked = marked, layers.indices.contains(marked) { layer.addSublayer(layers[marked]) }
    numbers = strokes.enumerated().compactMap { i, stroke in
      guard numbered.contains(i), let start = stroke.first else { return nil }
      let label = UILabel()
      label.text = "\(i + 1)"
      label.font = .systemFont(ofSize: 11, weight: i == marked ? .heavy : .medium)
      label.isAccessibilityElement = false
      label.sizeToFit()
      // Beside the stroke's start, on the side away from where it goes.
      let ahead = stroke[min(stroke.count - 1, stroke.count / 5)]
      let dx = ahead.x - start.x, dy = ahead.y - start.y, length = max(hypot(dx, dy), 0.001)
      label.center = CGPoint(x: start.x * side - dx / length * 9,
                             y: start.y * side - dy / length * 9)
      label.frame.origin.x = min(max(label.frame.minX, 3), side - label.frame.width - 3)
      label.frame.origin.y = min(max(label.frame.minY, 2), side - label.frame.height - 2)
      label.tag = i
      addSubview(label)
      return label
    }
    recolor()
  }

  override func recolor() {
    super.recolor()
    traitCollection.performAsCurrent {
      for (i, line) in layers.enumerated() {
        line.strokeColor = (i == marked ? TKMStyle.Color.accent : TKMStyle.Color.label).cgColor
      }
    }
    for label in numbers {
      label.textColor = label.tag == marked ? TKMStyle.Color.accent : TKMStyle.Color.grey33
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if bounds.size != laidOut { build() }
  }

  /// Draws the strokes one after another. With Reduce Motion on they appear in turn instead.
  func animate() {
    layoutIfNeeded()
    let start = CACurrentMediaTime() + 0.25
    var at = 0.0
    for (line, stroke) in zip(layers, strokes) {
      let length = zip(stroke, stroke.dropFirst()).reduce(0) {
        $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y)
      }
      let reduced = UIAccessibility.isReduceMotionEnabled
      let animation = CABasicAnimation(keyPath: reduced ? "opacity" : "strokeEnd")
      animation.fromValue = 0
      animation.toValue = 1
      animation.duration = reduced ? 0.01 : 0.2 + Double(length) * 0.6
      animation.beginTime = start + at
      animation.fillMode = .backwards
      animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      // The round cap would leave a dot where a stroke has yet to start.
      let hidden = CABasicAnimation(keyPath: "lineWidth")
      hidden.fromValue = 0
      hidden.toValue = 0
      hidden.duration = 0.25 + at
      line.removeAllAnimations()
      line.add(hidden, forKey: "hidden")
      line.add(animation, forKey: "draw")
      at += (reduced ? 0.45 : animation.duration + 0.18)
    }
  }
}

/// The square to draw in. One finger or the Pencil; once the Pencil has been used, fingers and the
/// palm are ignored.
final class DrawCanvasView: DrawPaperView {
  private(set) var strokes = [DrawStore.Stroke]()
  private(set) var undos = 0
  private(set) var clears = 0
  /// Called when there is something to undo, or no longer.
  var onChange: (() -> Void)?

  private var lines = [CAShapeLayer]()
  private var touch: UITouch?
  private var points = [DrawStore.Point]()
  private var began: TimeInterval?
  private var pencilUsed = false

  override init(frame: CGRect) {
    super.init(frame: frame)
    isMultipleTouchEnabled = true // so that a palm doesn't shut the Pencil out
    isAccessibilityElement = true
    accessibilityLabel = "Drawing square"
    accessibilityTraits = .allowsDirectInteraction
  }

  var isEmpty: Bool { strokes.isEmpty }

  /// A clean square for the next kanji.
  func reset() {
    dropStroke()
    lines.forEach { $0.removeFromSuperlayer() }
    lines = []
    strokes = []
    undos = 0
    clears = 0
    began = nil
    changed()
  }

  func undo() {
    guard !strokes.isEmpty else { return }
    strokes.removeLast()
    lines.removeLast().removeFromSuperlayer()
    undos += 1
    changed()
  }

  func clear() {
    guard !strokes.isEmpty else { return }
    lines.forEach { $0.removeFromSuperlayer() }
    lines = []
    strokes = []
    clears += 1
    changed()
  }

  private func changed() {
    accessibilityValue = "\(strokes.count) stroke\(strokes.count == 1 ? "" : "s")"
    onChange?()
  }

  override func recolor() {
    super.recolor()
    traitCollection.performAsCurrent {
      lines.forEach { $0.strokeColor = TKMStyle.Color.label.cgColor }
    }
  }

  // MARK: - Touches

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard let new = touches.first(where: { $0.type == .pencil }) ?? touches.first else { return }
    if new.type == .pencil {
      pencilUsed = true
      if touch?.type != .pencil { dropStroke() }
    }
    guard touch == nil, new.type == .pencil || !pencilUsed else { return }
    touch = new
    points = []
    if began == nil { began = new.timestamp }
    let line = DrawInk.layer(width: max(4, bounds.width * 0.035))
    traitCollection.performAsCurrent { line.strokeColor = TKMStyle.Color.label.cgColor }
    layer.addSublayer(line)
    lines.append(line)
    add(new, event)
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    if let touch = touch, touches.contains(touch) { add(touch, event) }
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard let touch = touch, touches.contains(touch) else { return }
    add(touch, event)
    strokes.append(DrawStore.Stroke(touch: touch.type == .pencil ? "pencil" : "finger",
                                    points: points))
    self.touch = nil
    changed()
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with _: UIEvent?) {
    if let touch = touch, touches.contains(touch) { dropStroke() }
  }

  /// Forgets a stroke that was never finished.
  private func dropStroke() {
    guard touch != nil else { return }
    touch = nil
    lines.removeLast().removeFromSuperlayer()
  }

  private func add(_ touch: UITouch, _ event: UIEvent?) {
    func tenth(_ value: CGFloat) -> Double { (Double(value) * 10).rounded() / 10 }
    for one in event?.coalescedTouches(for: touch) ?? [touch] {
      let at = one.preciseLocation(in: self)
      let point = [tenth(at.x), tenth(at.y), ((one.timestamp - (began ?? 0)) * 1000).rounded()]
      if let last = points.last, last[0] == point[0], last[1] == point[1] { continue }
      points.append(point)
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    lines.last?.path = DrawInk.path(points.map { CGPoint(x: $0[0], y: $0[1]) })
    CATransaction.commit()
  }
}
