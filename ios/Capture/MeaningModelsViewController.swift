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

// FORK-ONLY. Capture settings › Offline meaning labels: off, or one of the on-device models
// (MeaningModel.swift). Choosing a model downloads it, from the sink or from where it is public,
// with progress (one that came with the app needs no download), compiles it for this phone and
// self-tests it; the row says where it stands. Its own screen, as Offline Audio has (David,
// 2026-11-24: choices and detail go one level down).
class MeaningModelsViewController: SettingsTableViewController, TKMViewController {
  private var model: TableModel?

  init() {
    super.init(style: .insetGrouped)
    navigationItem.title = "Offline meaning labels"
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  var canSwipeToGoBack: Bool { true }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.isNavigationBarHidden = false
    NotificationCenter.default.addObserver(self, selector: #selector(modelsChanged),
                                           name: MeaningModels.didChange, object: nil)
    rerender()
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    NotificationCenter.default.removeObserver(self, name: MeaningModels.didChange, object: nil)
  }

  @objc private func modelsChanged() { rerender() }

  /// "3 min left", "about 40 s left": once the rate can be told.
  static func remaining(_ eta: TimeInterval?) -> String? {
    guard let eta = eta, eta > 0 else { return nil }
    if !eta.isFinite { return "waiting for the server" }
    if eta < 60 { return "under a minute left" }
    let f = DateComponentsFormatter()
    f.allowedUnits = eta < 3600 ? [.minute] : [.hour, .minute]
    f.unitsStyle = .abbreviated
    return f.string(from: eta).map { "about \($0) left" }
  }

  /// A ring filled to `fraction`, for a row's image while its model downloads.
  static func ring(_ fraction: Double) -> UIImage {
    let size = CGSize(width: 28, height: 28)
    return UIGraphicsImageRenderer(size: size).image { _ in
      let centre = CGPoint(x: size.width / 2, y: size.height / 2)
      let track = UIBezierPath(arcCenter: centre, radius: 11, startAngle: 0, endAngle: 2 * .pi,
                               clockwise: true)
      track.lineWidth = 3.5
      TKMStyle.Color.grey80.setStroke()
      track.stroke()
      let start = -CGFloat.pi / 2
      let arc = UIBezierPath(arcCenter: centre, radius: 11, startAngle: start,
                             endAngle: start + 2 * .pi * CGFloat(max(0.02, min(1, fraction))),
                             clockwise: true)
      arc.lineWidth = 3.5
      arc.lineCapStyle = .round
      TKMStyle.Color.accent.setStroke()
      arc.stroke()
    }
  }

  /// One line for a model's state, as the rows and Capture settings show it.
  static func describe(_ state: MeaningModels.State) -> String {
    switch state {
    case .notDownloaded: return "Not downloaded"
    case let .downloading(f, eta):
      return (["Downloading \(Int((f * 100).rounded()))%"] + [remaining(eta)].compactMap { $0 })
        .joined(separator: " · ")
    case .preparing: return "Preparing for this phone…"
    case .ready: return "Ready"
    case let .failed(why): return why
    }
  }

  /// What Capture settings shows on its row: "Off", or the choice and its state.
  static func summary() -> String {
    guard let name = MeaningModels.choice,
          let option = MeaningModels.options.first(where: { $0.name == name }) else { return "Off" }
    let state = MeaningModels.state(name)
    switch state {
    case .ready: return option.title
    // Short on the row: the detail is one level down.
    case let .downloading(f, _): return "\(option.title) · \(Int((f * 100).rounded()))%"
    case .failed: return "\(option.title) · not ready"
    default: return "\(option.title) · \(describe(state))"
    }
  }

  private func rerender() {
    let model = MutableTableModel(tableView: tableView)
    let hasData = MeaningBundle.isAvailable
    // A model in the app and sending off: it answers alone, wherever the data came from.
    let fetchedData = hasData && MeaningBundle.source == .downloaded &&
      MeaningModels.packed(MeaningModels.packedName) == nil
    model.add(section: "Model",
              footer: MeaningModels.footer(sending: CaptureSettings.pushEnabled,
                                           fetchedData: fetchedData, hasData: hasData))
    let choice = MeaningModels.choice
    model.add(RingModelItem(style: .subtitle, title: "Off",
                            subtitle: MeaningModels.offDetail(
                              sending: CaptureSettings.pushEnabled,
                              fromServer: hasData && MeaningBundle.source == .downloaded
                            ),
                            accessoryType: choice == nil ? .checkmark : .none) { [unowned self] in
        MeaningModels.choice = nil
        rerender()
      })
    for option in MeaningModels.options {
      let state = MeaningModels.state(option.name)
      let subtitle = option.detail + "\n" + Self.describe(state)
      let item = RingModelItem(style: .subtitle, title: option.title, subtitle: subtitle,
                               accessoryType: choice == option.name ? .checkmark : .none) {
        [unowned self] in
        choose(option.name)
      }
      item.numberOfSubtitleLines = 0
      // The ring takes the tick's place while it downloads (David, 2026-11-29).
      if case let .downloading(f, _) = state { item.ring = f }
      model.add(item)
    }
    // With a sink, Qwen comes from there; while it isn't here, its public copy is on offer too.
    if let name = choice, let option = MeaningModels.options.first(where: { $0.name == name }),
       PublicModel.named(name) != nil, MeaningModels.publicSource(name) == nil,
       MeaningModels.state(name) != .ready, !isWorking(MeaningModels.state(name)) {
      model.add(BasicModelItem(style: .subtitle,
                               title: "Get \(option.title) from Hugging Face instead",
                               subtitle: "Over Wi-Fi, without the server") { [unowned self] in
          MeaningModels.install(name, fromPublic: true)
          rerender()
        })
    }

    // One that came with the app goes only with the app.
    let present = MeaningModels.options.filter {
      (MeaningModels.packed($0.name) == nil || MeaningModels.folder($0.name) != MeaningModels
        .packed($0.name)) &&
        MeaningModels.state($0.name) != .notDownloaded && !isWorking(MeaningModels.state($0.name))
    }
    if !present.isEmpty {
      model.add(section: "On this phone")
      for option in present {
        let size = ByteCountFormatter.string(fromByteCount: MeaningModels.bytesOnPhone(option.name),
                                             countStyle: .file)
        let remove = BasicModelItem(style: .value1, title: "Remove \(option.title)",
                                    subtitle: size) {
          [unowned self] in
          confirmRemove(option)
        }
        remove.textColor = .systemRed
        model.add(remove)
      }
    }
    self.model = model
    styleRows(model)
    model.reloadTable()
  }

  private func isWorking(_ s: MeaningModels.State) -> Bool {
    switch s {
    case .downloading, .preparing: return true
    default: return false
    }
  }

  private func choose(_ name: String) {
    MeaningModels.choice = name
    rerender()
    let state = MeaningModels.state(name)
    guard state != .ready, !isWorking(state) else { return }
    let inApp = MeaningModels.packed(name).map { $0 == MeaningModels.folder(name) } ?? false
    guard CaptureSettings.pushEnabled || inApp || MeaningModels.publicSource(name) != nil else {
      return showMessage("Turn on sending to the server first: the model comes from there.")
    }
    MeaningModels.install(name)
  }

  private func confirmRemove(_ option: MeaningModels.Option) {
    let c = UIAlertController(title: "Remove \(option.title)?",
                              message: MeaningModels.publicSource(option.name) == nil
                                ? "It can be downloaded again from the server."
                                : "It can be downloaded again.",
                              preferredStyle: .alert)
    c.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
    c.addAction(UIAlertAction(title: "Remove", style: .destructive) { [weak self] _ in
      MeaningModels.remove(option.name)
      if MeaningModels.choice == option.name { MeaningModels.choice = nil }
      self?.rerender()
    })
    present(c, animated: true, completion: nil)
  }

  private func showMessage(_ message: String) {
    let c = UIAlertController(title: nil, message: message, preferredStyle: .alert)
    c.addAction(UIAlertAction(title: "OK", style: .default, handler: nil))
    present(c, animated: true, completion: nil)
  }
}

/// FORK-ONLY. A settings row whose accessory is a progress ring while something downloads, in
/// place of its tick or chevron (David, 2026-11-29).
final class RingModelItem: BasicModelItem {
  /// The share downloaded, or nil for the row's usual accessory.
  var ring: Double?

  override var cellFactory: TableModelCellFactory {
    .fromFunction {
      RingModelCell(style: self.style, reuseIdentifier: self.cellReuseIdentifier)
    }
  }
}

final class RingModelCell: BasicModelCell {
  @TypedModelItem var ringItem: RingModelItem

  override func update() {
    super.update()
    if let fraction = ringItem.ring {
      accessoryView = UIImageView(image: MeaningModelsViewController.ring(fraction))
    } else {
      accessoryView = nil
    }
  }
}
