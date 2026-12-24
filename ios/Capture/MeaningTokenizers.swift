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

// FORK-ONLY. The two tokenizers the on-device meaning models need (MeaningModel.swift), read from
// the Hugging Face tokenizer.json each model ships with, and checked id for id against the Python
// tokenizers library (Tests/Fixtures/tokenizer-cases.json, MeaningTokenizersTest):
// - WordPiece, as BERT has it: the distilled small model (bge-small-en-v1.5's tokenizer).
// - Byte-level BPE, as Qwen2 has it: the stock Qwen3-Embedding port.
// Only what those two files use is implemented.

protocol MeaningTokenizer {
  /// The token ids of `text`, with the model's own special tokens around it.
  func encode(_ text: String) -> [Int]
}

enum TokenizerError: Error {
  case unreadable(String)
}

private func readJSON(_ url: URL) throws -> [String: Any] {
  guard let data = try? Data(contentsOf: url),
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
    throw TokenizerError.unreadable(url.lastPathComponent)
  }
  return json
}

// MARK: - WordPiece (BERT)

struct WordPieceTokenizer: MeaningTokenizer {
  private let vocab: [String: Int]
  private let unk: Int
  private let cls: Int
  private let sep: Int
  private let maxChars: Int

  init(tokenizerJSON url: URL) throws {
    let json = try readJSON(url)
    guard let model = json["model"] as? [String: Any], model["type"] as? String == "WordPiece",
          let vocab = model["vocab"] as? [String: Int],
          let unk = vocab[model["unk_token"] as? String ?? "[UNK]"],
          let cls = vocab["[CLS]"], let sep = vocab["[SEP]"] else {
      throw TokenizerError.unreadable("not a WordPiece tokenizer")
    }
    self.vocab = vocab
    self.unk = unk
    self.cls = cls
    self.sep = sep
    maxChars = model["max_input_chars_per_word"] as? Int ?? 100
  }

  func encode(_ text: String) -> [Int] {
    var ids = [cls]
    for word in Self.preTokenize(Self.normalize(text)) {
      ids += wordPiece(word)
    }
    ids.append(sep)
    return ids
  }

  /// BertNormalizer with clean_text, handle_chinese_chars, lowercase and (so) accents stripped.
  static func normalize(_ text: String) -> String {
    var out = String.UnicodeScalarView()
    for s in text.unicodeScalars {
      let v = s.value
      if v == 0 || v == 0xFFFD || isControl(s) { continue }
      if isWhitespace(s) {
        out.append(" ")
      } else if isChineseChar(v) {
        out.append(" ")
        out.append(s)
        out.append(" ")
      } else {
        out.append(s)
      }
    }
    let lowered = String(out).lowercased()
    // Accents stripped: decompose, drop the combining marks.
    var stripped = String.UnicodeScalarView()
    for s in lowered.decomposedStringWithCanonicalMapping.unicodeScalars
      where s.properties.generalCategory != .nonspacingMark {
      stripped.append(s)
    }
    return String(stripped)
  }

  /// BertPreTokenizer: split on whitespace, and every punctuation character is a word of its own.
  static func preTokenize(_ text: String) -> [String] {
    var words = [String](), current = String.UnicodeScalarView()
    func flush() {
      if !current.isEmpty { words.append(String(current))
        current = String.UnicodeScalarView()
      }
    }
    for s in text.unicodeScalars {
      if isWhitespace(s) {
        flush()
      } else if isPunctuation(s) {
        flush()
        words.append(String(s))
      } else {
        current.append(s)
      }
    }
    flush()
    return words
  }

  private func wordPiece(_ word: String) -> [Int] {
    let chars = Array(word.unicodeScalars)
    if chars.count > maxChars { return [unk] }
    var ids = [Int](), start = 0
    while start < chars.count {
      var end = chars.count, found: Int?
      while start < end {
        var piece = String(String.UnicodeScalarView(chars[start ..< end]))
        if start > 0 { piece = "##" + piece }
        if let id = vocab[piece] {
          found = id
          break
        }
        end -= 1
      }
      guard let id = found else { return [unk] }
      ids.append(id)
      start = end
    }
    return ids
  }

  static func isWhitespace(_ s: Unicode.Scalar) -> Bool {
    s == " " || s == "\t" || s == "\n" || s == "\r" || s.properties
      .generalCategory == .spaceSeparator
  }

  static func isControl(_ s: Unicode.Scalar) -> Bool {
    if s == "\t" || s == "\n" || s == "\r" { return false }
    switch s.properties.generalCategory {
    case .control, .format: return true
    default: return false
    }
  }

  static func isPunctuation(_ s: Unicode.Scalar) -> Bool {
    let v = s.value
    if (33 ... 47).contains(v) || (58 ... 64).contains(v) || (91 ... 96).contains(v)
      || (123 ... 126).contains(v) { return true }
    switch s.properties.generalCategory {
    case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
         .initialPunctuation, .finalPunctuation, .otherPunctuation: return true
    default: return false
    }
  }

  static func isChineseChar(_ v: UInt32) -> Bool {
    (0x4E00 ... 0x9FFF).contains(v) || (0x3400 ... 0x4DBF).contains(v)
      || (0x20000 ... 0x2A6DF).contains(v) || (0x2A700 ... 0x2B73F).contains(v)
      || (0x2B740 ... 0x2B81F).contains(v) || (0x2B820 ... 0x2CEAF).contains(v)
      || (0xF900 ... 0xFAFF).contains(v) || (0x2F800 ... 0x2FA1F).contains(v)
  }
}

// MARK: - Byte-level BPE (Qwen2)

final class ByteLevelBPETokenizer: MeaningTokenizer {
  private let vocab: [String: Int]
  private let ranks: [String: Int]
  private let suffix: [Int]
  private let regex: NSRegularExpression
  private var cache = [String: [Int]]()
  private let lock = NSLock()

  /// GPT-2's map from bytes to printable characters.
  private static let byteToChar: [Character] = {
    var bs = Array(33 ... 126) + Array(161 ... 172) + Array(174 ... 255)
    var cs = bs
    var n = 0
    for b in 0 ..< 256 where !bs.contains(b) {
      bs.append(b)
      cs.append(256 + n)
      n += 1
    }
    var map = [Character](repeating: " ", count: 256)
    for (b, c) in zip(bs, cs) { map[b] = Character(Unicode.Scalar(UInt32(c))!) }
    return map
  }()

  init(tokenizerJSON url: URL) throws {
    let json = try readJSON(url)
    guard let model = json["model"] as? [String: Any], model["type"] as? String == "BPE",
          let vocab = model["vocab"] as? [String: Int],
          let merges = model["merges"] as? [Any] else {
      throw TokenizerError.unreadable("not a BPE tokenizer")
    }
    self.vocab = vocab
    var ranks = [String: Int](minimumCapacity: merges.count)
    for (i, m) in merges.enumerated() {
      if let pair = m as? [String], pair.count == 2 { ranks[pair[0] + " " + pair[1]] = i }
      else if let line = m as? String { ranks[line] = i }
    }
    self.ranks = ranks
    // The pre-tokenizer's Split regex, and the post-processor's tokens after the text.
    var pattern =
      #"(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\r\n\p{L}\p{N}]?\p{L}+|\p{N}| ?[^\s\p{L}\p{N}]+[\r\n]*|\s*[\r\n]+|\s+(?!\S)|\s+"#
    if let pre = json["pre_tokenizer"] as? [String: Any],
       let steps = pre["pretokenizers"] as? [[String: Any]],
       let split = steps.first(where: { $0["type"] as? String == "Split" }),
       let p = (split["pattern"] as? [String: Any])?["Regex"] as? String { pattern = p }
    regex = try NSRegularExpression(pattern: pattern)
    var suffix = [Int]()
    if let post = json["post_processor"] as? [String: Any] {
      let processors = post["processors"] as? [[String: Any]] ?? [post]
      if let template = processors.first(where: { $0["type"] as? String == "TemplateProcessing" }),
         let single = template["single"] as? [[String: Any]],
         let special = template["special_tokens"] as? [String: [String: Any]] {
        var seenSequence = false
        for part in single {
          if part["Sequence"] != nil { seenSequence = true }
          if seenSequence, let token = (part["SpecialToken"] as? [String: Any])?["id"] as? String,
             let ids = special[token]?["ids"] as? [Int] { suffix += ids }
        }
      }
    }
    self.suffix = suffix
  }

  func encode(_ text: String) -> [Int] {
    let normalized = text.precomposedStringWithCanonicalMapping
    let ns = normalized as NSString
    var ids = [Int](), at = 0
    // "Isolated": every match is a piece, and so is any text between matches.
    for match in regex.matches(in: normalized, range: NSRange(location: 0, length: ns.length)) {
      if match.range.location > at {
        ids += bpe(ns.substring(with: NSRange(location: at, length: match.range.location - at)))
      }
      ids += bpe(ns.substring(with: match.range))
      at = match.range.location + match.range.length
    }
    if at < ns.length { ids += bpe(ns.substring(from: at)) }
    return ids + suffix
  }

  private func bpe(_ piece: String) -> [Int] {
    lock.lock()
    if let hit = cache[piece] {
      lock.unlock()
      return hit
    }
    lock.unlock()
    var symbols = piece.utf8.map { String(Self.byteToChar[Int($0)]) }
    while symbols.count > 1 {
      var best: (rank: Int, at: Int)?
      for i in 0 ..< symbols.count - 1 {
        if let r = ranks[symbols[i] + " " + symbols[i + 1]], best == nil || r < best!.rank {
          best = (r, i)
        }
      }
      guard let merge = best else { break }
      let pair = (symbols[merge.at], symbols[merge.at + 1])
      var merged = [String](), i = 0
      while i < symbols.count {
        if i < symbols.count - 1, symbols[i] == pair.0, symbols[i + 1] == pair.1 {
          merged.append(pair.0 + pair.1)
          i += 2
        } else {
          merged.append(symbols[i])
          i += 1
        }
      }
      symbols = merged
    }
    let ids = symbols.compactMap { vocab[$0] }
    lock.lock()
    cache[piece] = ids
    lock.unlock()
    return ids
  }
}
