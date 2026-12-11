import Foundation
import Observation
import SwiftData

#if canImport(FoundationModels)
  import FoundationModels
#endif

/// One story written as one article from every outlet's full text, with numbered citations
/// ("… said on Tuesday [2][4]"), its key points, a timeline and where the outlets disagree.
/// Kept on disk per story and source count (`PlusCache`).
nonisolated struct WrittenStory: Codable, Sendable, Equatable {
  struct Source: Codable, Sendable, Equatable, Identifiable, Hashable {
    var number: Int
    var outlet: String
    var title: String
    var url: String
    /// Written from the whole article, not only its headline and snippet.
    var isFull: Bool
    var id: Int { number }
  }

  struct Moment: Codable, Sendable, Equatable, Hashable {
    var when: String
    var what: String
  }

  enum Engine: String, Codable, Sendable {
    /// Apple's larger model on Private Cloud Compute (iOS 27): every article whole, reasoning on.
    case cloud
    /// The model on this iPhone: each article boiled down to its facts first (small context).
    case device

    var label: String {
      switch self {
      case .cloud: "Apple Intelligence in Private Cloud Compute"
      case .device: "Apple Intelligence on this iPhone"
      }
    }
  }

  /// A quote the articles carry word for word, with who said it.
  struct Quote: Codable, Sendable, Equatable, Hashable {
    var text: String
    var speaker: String?
    /// The article it's from.
    var number: Int?
  }

  var headline: String
  var dek: String?
  /// The story at a glance: two or three short sentences, cited. Older stories have none.
  var short: String?
  /// The most telling quote, shown pulled out. Older stories have none.
  var quote: Quote?
  /// Paragraphs with their citations inline: "[2]", "[1][3]".
  var paragraphs: [String]
  var keyPoints: [String]
  var timeline: [Moment]
  var disagreements: [String]
  var sources: [Source]
  var engine: Engine
  var createdAt: Date
  /// Why the cloud model wasn't used, when it wasn't (quota, network).
  var note: String?
}

/// Reads a story's articles (`ArticleExtractor`) and has Apple Intelligence write it up.
@MainActor @Observable final class StoryWriter {
  enum Phase: Equatable {
    case idle
    case reading(done: Int, of: Int)
    case writing(WrittenStory.Engine)
    case done
    case failed(String)
  }

  private(set) var phase: Phase = .idle
  /// Each source's article by its link, as it arrives.
  private(set) var articles: [String: ExtractedArticle] = [:]
  private(set) var failures: Set<String> = []
  private(set) var story: WrittenStory?
  /// The articles written from, numbered as cited.
  private(set) var sources: [ArticleItem] = []
  /// The device model's notes on each article by its number, as they're written; with
  /// `noted`, the ones finished.
  private(set) var notes: [Int: String] = [:]
  private(set) var noted: Set<Int> = []
  /// Private Cloud Compute declined or failed, and this iPhone took over.
  private(set) var handedOver = false
  /// This run writes the story (none kept yet, or a rewrite), not only refreshes its articles.
  private(set) var willWrite = false

  /// Written articles, at most this many outlets: enough for every side, small enough to read.
  static let maxSources = 8

  var isWorking: Bool {
    switch phase {
    case .reading, .writing: true
    default: false
    }
  }

  static func storyKey(_ cluster: StoryCluster, count: Int) -> String { "\(cluster.id.uuidString)-\(count)" }

  /// One article per outlet, newest first, written pieces only (videos and episodes have
  /// their own place).
  static func pickSources(_ cluster: StoryCluster) -> [ArticleItem] {
    var seen = Set<String>()
    return cluster.sortedArticles.filter { !$0.isMedia && seen.insert($0.outlet).inserted }.prefix(maxSources).map { $0 }
  }

  func run(_ cluster: StoryCluster, rewrite: Bool = false) async {
    let picked = Self.pickSources(cluster)
    sources = picked
    guard !picked.isEmpty else {
      phase = .failed("This story has no written articles.")
      return
    }
    let key = Self.storyKey(cluster, count: picked.count)
    notes = [:]
    noted = []
    handedOver = false
    if !rewrite, let cached: WrittenStory = PlusCache.load(.stories, key: key) { story = cached }
    willWrite = rewrite || story == nil

    // Every article, in parallel; each shows as it arrives.
    phase = .reading(done: 0, of: picked.count)
    let links = picked.compactMap { URL(string: $0.url) }
    await withTaskGroup(of: (String, ExtractedArticle?).self) { group in
      for url in links {
        group.addTask { (url.absoluteString, try? await ArticleExtractor.article(at: url, refresh: rewrite)) }
      }
      var done = 0
      for await (link, article) in group {
        done += 1
        if let article { articles[link] = article } else { failures.insert(link) }
        phase = .reading(done: done, of: picked.count)
      }
    }

    if story != nil, !rewrite {
      phase = .done
      return
    }
    guard IntelligenceService.isAvailable || StoryAI.cloudAvailable else {
      phase = .failed(IntelligenceService.unavailableReason)
      return
    }
    let inputs = picked.enumerated().map { index, item in
      let article = articles[item.url]
      let full = article?.isFull == true
      return StoryAI.SourceText(
        number: index + 1, url: item.url, outlet: item.outlet, title: item.title,
        text: full ? article!.text : item.snippet, isFull: full
      )
    }
    phase = .writing(StoryAI.cloudAvailable ? .cloud : .device)
    do {
      let numbered = picked.enumerated().map { index, item in
        WrittenStory.Source(number: index + 1, outlet: item.outlet, title: item.title, url: item.url, isFull: inputs[index].isFull)
      }
      var written = try await StoryAI.write(inputs) { [weak self] engine in
        if engine == .device { self?.handedOver = true }
        self?.phase = .writing(engine)
      } noting: { [weak self] note in
        switch note {
        case .writing(let number, let text): self?.notes[number] = text
        case .done(let number, let text):
          self?.notes[number] = text
          self?.noted.insert(number)
        }
      } partial: { [weak self] draft in
        // The story as it's written: headline, short version and paragraphs appear as they come.
        var draft = draft
        draft.sources = numbered
        self?.story = draft
      }
      written.sources = numbered
      PlusCache.save(written, .stories, key: key)
      story = written
      phase = .done
    } catch {
      phase = story == nil ? .failed(StoryAI.describe(error)) : .done
    }
  }

  func article(for item: ArticleItem) -> ExtractedArticle? { articles[item.url] }
}

/// The writing itself, Apple Intelligence only (no paid APIs): the Private Cloud Compute model
/// when this iPhone can use it, else the model on the device.
nonisolated enum StoryAI {
  /// The device model's notes on one article, as they're written: shown while it works.
  enum Note: Sendable {
    /// Notes so far on article `number` (it may still be writing them).
    case writing(number: Int, text: String)
    case done(number: Int, text: String)
  }

  struct SourceText: Sendable {
    var number: Int
    /// The article's link: the key its notes are kept under.
    var url: String = ""
    var outlet: String
    var title: String
    var text: String
    var isFull: Bool
  }

  enum Failure: LocalizedError {
    case empty
    var errorDescription: String? { "Apple Intelligence didn't write anything for this story." }
  }

  /// `plus.deviceOnly` (UserDefaults, or `-plus.deviceOnly YES` at launch): never the cloud model.
  /// Without `PCC` (device builds until the entitlement is granted) making the model would crash.
  static var cloudAvailable: Bool {
    #if canImport(FoundationModels) && PCC
      !UserDefaults.standard.bool(forKey: "plus.deviceOnly") && PrivateCloudComputeLanguageModel().isAvailable
    #else
      false
    #endif
  }

  static func describe(_ error: Error) -> String {
    #if canImport(FoundationModels)
      if let error = error as? LanguageModelError {
        switch error {
        case .guardrailViolation, .refusal: return "Apple Intelligence declined to write this story."
        case .contextSizeExceeded: return "The articles were too long for Apple Intelligence."
        case .rateLimited: return "Apple Intelligence is busy; try again in a moment."
        default: break
        }
      }
      if let error = error as? PrivateCloudComputeLanguageModel.Error {
        switch error {
        case .quotaLimitReached: return "Private Cloud Compute's limit is reached for now."
        case .networkFailure: return "Private Cloud Compute couldn't be reached."
        default: return error.errorDescription ?? "Private Cloud Compute isn't available."
        }
      }
      if let error = error as? LanguageModelSession.GenerationError {
        switch error {
        case .guardrailViolation, .refusal: return "Apple Intelligence declined to write this story."
        case .exceededContextWindowSize: return "The articles were too long for Apple Intelligence."
        default: break
        }
      }
    #endif
    return (error as? LocalizedError)?.errorDescription ?? "Apple Intelligence couldn't write this story."
  }

  static let instructions = """
    You are the editor of a private news digest. From the numbered articles you are given, write \
    one clear, neutral news article that brings together what they report. Use only facts from \
    the articles; never add your own. After each sentence, cite the numbers of the articles it \
    comes from in square brackets, like [2] or [1][3]. Say who said what. When outlets give \
    different numbers, causes or accounts, say so and cite each. Lead with the newest and most \
    important fact. Write in the language most of the articles use.
    """

  static let format = """
    Answer in exactly this format, with these labels and nothing before them:
    HEADLINE: a plain, factual headline, at most 12 words
    DEK: one sentence on why it matters
    SHORT: the story at a glance in 2 or 3 short, lively sentences a busy reader remembers; \
    plain facts from the articles, no hype, no questions, each sentence cited
    QUOTE: the most telling direct quote in the articles, copied word for word, as \
    "the words" — who said it [n]; write "none" if there is no direct quote
    ARTICLE:
    4 to 8 paragraphs, separated by blank lines, every sentence cited; with 5 or more, \
    start each new part with a short subhead (2 to 5 words) on its own line, as "## Subhead"
    KEY POINTS:
    - 3 to 6 points, each cited
    TIMELINE:
    - when | what happened [n] (the time as the articles give it; never add a year they don't)
    DISAGREE:
    - where the outlets differ, each side cited; write "- none" if they agree
    """

  /// Writes the story; `progress` hears which model is writing (the cloud one can hand over).
  static func write(
    _ sources: [SourceText],
    progress: @MainActor @escaping (WrittenStory.Engine) -> Void,
    noting: @MainActor @escaping (Note) -> Void = { _ in },
    partial: @MainActor @escaping (WrittenStory) -> Void = { _ in }
  ) async throws -> WrittenStory {
    #if canImport(FoundationModels)
      var note: String?
      if cloudAvailable {
        do {
          return try await writeInCloud(sources, partial: partial)
        } catch {
          // Declined (the cloud model has no permissive guardrails, and war and crime trip it),
          // over quota or offline: the device's own permissive pass may still write it.
          note = describe(error).replacingOccurrences(of: "Apple Intelligence", with: "Private Cloud Compute")
        }
        await progress(.device)
      }
      var story = try await writeOnDevice(sources, noting: noting, partial: partial)
      story.note = note
      return story
    #else
      throw Failure.empty
    #endif
  }

  #if canImport(FoundationModels)
    /// Private Cloud Compute: every article whole (as much as its context holds), one pass,
    /// with the model reasoning before it writes.
    static func writeInCloud(_ sources: [SourceText], partial: @MainActor @escaping (WrittenStory) -> Void) async throws -> WrittenStory {
      let model = PrivateCloudComputeLanguageModel()
      let tokens = (try? await model.contextSize) ?? 32_000
      // About 3.5 characters a token; room kept for the instructions, the reasoning and the answer.
      let budget = max(8_000, Int(Double(tokens - 6_000) * 3.5))
      let share = min(24_000, budget / max(sources.count, 1))
      let prompt = sources.map { source in
        "[\(source.number)] \(source.outlet): \(source.title)\n\(String(source.text.prefix(share)))"
      }.joined(separator: "\n\n") + "\n\n" + format
      let session = LanguageModelSession(model: model, instructions: instructions)
      let content = try await stream(session.streamResponse(to: prompt, contextOptions: ContextOptions(reasoningLevel: .moderate)), count: sources.count, partial: partial)
      guard var story = parse(content, count: sources.count) else { throw Failure.empty }
      story.engine = .cloud
      story.quote = verified(story.quote, in: sources)
      return story
    }

    /// The device model's context is small: each article is boiled down to its facts first, then
    /// the story is written from those. Permissive guardrails: the default ones refuse much
    /// hard news (see Rule 3 in CLAUDE.md).
    static func writeOnDevice(
      _ sources: [SourceText], noting: @MainActor @escaping (Note) -> Void, partial: @MainActor @escaping (WrittenStory) -> Void
    ) async throws -> WrittenStory {
      let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
      var facts: [String] = []
      for source in sources {
        guard source.isFull else {
          facts.append("[\(source.number)] \(source.outlet): \(source.title). \(source.text)")
          continue
        }
        // Notes are kept per article: a rewrite, or a story sharing the article, skips this step.
        let notesKey = "\(source.url)|\(source.text.count)"
        if !source.url.isEmpty, let kept: String = PlusCache.load(.facts, key: notesKey) {
          facts.append("[\(source.number)] \(source.outlet): \(source.title)\n" + kept)
          await noting(.done(number: source.number, text: kept))
          continue
        }
        var length = 6_000
        var found: String?
        while found == nil, length >= 1_500 {
          let session = LanguageModelSession(model: model, instructions: """
            You list the facts in one news article: names, numbers, places, dates, and quotes \
            with who said them. Short lines, no opinions.
            """)
          do {
            // Streamed, so the notes show as they're written.
            var text = ""
            var shown = Date.distantPast
            await noting(.writing(number: source.number, text: ""))
            for try await snapshot in session.streamResponse(to: """
              Article: \(source.title)
              \(source.text.prefix(length))

              List its 4 to 6 most important facts, one per line, each starting with "- ".
              """) {
              text = snapshot.content
              if Date.now.timeIntervalSince(shown) > 0.15 {
                shown = .now
                await noting(.writing(number: source.number, text: text))
              }
            }
            found = text
          } catch LanguageModelSession.GenerationError.exceededContextWindowSize {
            length /= 2
          } catch {
            break
          }
        }
        let lines = (found ?? "- \(source.title)").components(separatedBy: .newlines)
          .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-•* ").union(.whitespaces)) }.filter { !$0.isEmpty }
        let notes = lines.prefix(6).map { "- \($0)" }.joined(separator: "\n")
        if found != nil, !source.url.isEmpty { PlusCache.save(notes, .facts, key: notesKey) }
        await noting(.done(number: source.number, text: notes))
        facts.append("[\(source.number)] \(source.outlet): \(source.title)\n" + notes)
      }
      let session = LanguageModelSession(model: model, instructions: instructions)
      let prompt = "Notes on each article (not to be copied; write the article from them):\n\n" + facts.joined(separator: "\n\n") + "\n\n" + format
      let content = try await stream(session.streamResponse(to: prompt), count: sources.count, partial: partial)
      guard var story = parse(content, count: sources.count) else { throw Failure.empty }
      // The small model can copy its notes' heading ("The Independent: <headline> [2]") into the article.
      story.paragraphs = story.paragraphs.compactMap { paragraph in
        var text = paragraph
        for source in sources {
          for heading in ["\(source.outlet): \(source.title) [\(source.number)]", "\(source.outlet): \(source.title)"]
          where text.hasPrefix(heading) {
            text = String(text.dropFirst(heading.count)).trimmingCharacters(in: .whitespaces)
          }
        }
        return text.isEmpty ? nil : text
      }
      story.engine = .device
      story.quote = verified(story.quote, in: sources)
      return story
    }
  #endif

  // MARK: Parsing

  #if canImport(FoundationModels)
  /// Reads a streamed answer, handing a draft on about four times a second; returns the whole text.
  static func stream(
    _ response: LanguageModelSession.ResponseStream<String>, count: Int,
    partial: @MainActor @escaping (WrittenStory) -> Void
  ) async throws -> String {
    var content = ""
    var shown = Date.distantPast
    for try await snapshot in response {
      content = snapshot.content
      guard Date.now.timeIntervalSince(shown) > 0.25, var draft = parse(content, count: count, partial: true) else { continue }
      shown = .now
      draft.quote = nil  // checked against the articles only once it's whole
      await partial(draft)
    }
    return content
  }
  #endif

  /// The labelled answer as a story; citations to articles that don't exist are dropped.
  /// With `partial`, a story still being written: anything from its headline on.
  static func parse(_ raw: String, count: Int, partial: Bool = false) -> WrittenStory? {
    enum Section { case none, short, article, points, timeline, disagree }
    var headline = "", dek: String?, short: [String] = [], quote: WrittenStory.Quote?
    var paragraphs: [String] = [], points: [String] = [], timeline: [WrittenStory.Moment] = [], disagree: [String] = []
    var section = Section.none
    var paragraph: [String] = []
    var articleLines = 0

    func flush() {
      let text = paragraph.joined(separator: " ")
        .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
      if !text.isEmpty { paragraphs.append(validCitations(text, count: count)) }
      paragraph = []
    }
    /// The small model sometimes starts a line "[1] The Guardian reported…": the number goes to the end.
    func sentence(_ line: String) -> String {
      var text = line.trimmingCharacters(in: .whitespaces)
      // A list dash the model put in front of a sentence.
      if let first = text.first, "-•*".contains(first), text.dropFirst().first == " " {
        text = String(text.dropFirst(2))
      }
      if let match = text.firstMatch(of: /^\[(\d+)\]\s+/) {
        text = String(text[match.range.upperBound...])
        if !text.contains("[\(match.output.1)]") { text += " [\(match.output.1)]" }
      }
      return text
    }
    func label(_ line: String, _ name: String) -> String? {
      let plain = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "#", with: "").trimmingCharacters(in: .whitespaces)
      guard plain.uppercased().hasPrefix(name + ":") else { return nil }
      return String(plain.dropFirst(name.count + 1)).trimmingCharacters(in: .whitespaces)
    }
    func item(_ line: String) -> String? {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      guard let first = trimmed.first, "-•*".contains(first) else { return trimmed.isEmpty ? nil : trimmed }
      return String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
    }

    for line in raw.components(separatedBy: .newlines) {
      if let value = label(line, "HEADLINE") {
        headline = value.replacingOccurrences(of: #"\s*\[[\d,\s]+\]"#, with: "", options: .regularExpression)
          .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”").union(.whitespaces))
        continue
      }
      if let value = label(line, "DEK") { dek = value.isEmpty ? nil : validCitations(value, count: count); continue }
      if let value = label(line, "SHORT") { section = .short; if !value.isEmpty { short.append(sentence(value)) }; continue }
      if let value = label(line, "QUOTE") { section = .none; quote = parseQuote(value, count: count); continue }
      if let value = label(line, "ARTICLE") { section = .article; if !value.isEmpty { paragraph.append(value) }; continue }
      if label(line, "KEY POINTS") != nil { flush(); section = .points; continue }
      if label(line, "TIMELINE") != nil { flush(); section = .timeline; continue }
      if label(line, "DISAGREE") != nil { flush(); section = .disagree; continue }
      switch section {
      case .short:
        // The short version is one block: a blank line or a subhead ends it.
        let text = line.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { if !short.isEmpty { section = .none } } else if text.hasPrefix("#") { section = .none } else { short.append(sentence(text)) }
      case .article:
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { flush() } else if trimmed.hasPrefix("#") {
          // A subhead: its own block, without citations or a full stop.
          flush()
          let words = CitedText.plain(trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "#* ")))
            .trimmingCharacters(in: CharacterSet(charactersIn: ".:").union(.whitespaces))
          if !words.isEmpty, words.count <= 60 { paragraphs.append("## " + words) }
        } else { paragraph.append(sentence(line)); articleLines += 1 }
      case .points:
        if let text = item(line) { points.append(validCitations(text, count: count)) }
      case .timeline:
        guard let text = item(line) else { continue }
        let parts = text.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        timeline.append(parts.count == 2
          ? .init(when: parts[0], what: validCitations(parts[1], count: count))
          : .init(when: "", what: validCitations(text, count: count)))
      case .disagree:
        guard let text = item(line) else { continue }
        let bare = text.lowercased().trimmingCharacters(in: .punctuationCharacters)
        guard !["none", "no disagreements", "n/a"].contains(bare) else { continue }
        // "UK watchdog (FRC) - Al Jazeera: none": a line that says nobody differs.
        guard text.range(of: #"[:\-–—]\s*none\.?$"#, options: [.regularExpression, .caseInsensitive]) == nil
          || text.contains(" while ") else { continue }
        let kept = text
        disagree.append(validCitations(kept, count: count))
      case .none:
        break
      }
    }
    flush()
    // "None." or "N/A" under a subhead: the model had nothing to say there.
    paragraphs.removeAll { ["none", "n/a", "none so far"].contains($0.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))) }
    // A subhead with nothing after it, or two in a row: only the last of a run stays.
    paragraphs = paragraphs.enumerated().filter { index, text in
      !text.hasPrefix("## ") || (index + 1 < paragraphs.count && !paragraphs[index + 1].hasPrefix("## "))
    }.map(\.element)
    if paragraphs.first?.hasPrefix("## ") == true { paragraphs.removeFirst() }
    guard !paragraphs.isEmpty || (partial && !headline.isEmpty) else { return nil }
    // No blank lines between paragraphs: one long block. Regroup it, about three sentences a paragraph.
    if paragraphs.count <= 2, articleLines >= 5, !paragraphs.contains(where: { $0.hasPrefix("## ") }) {
      let sentences = paragraphs.flatMap { $0.replacing(/([.!?\]”"])\s+(?=[A-Z“"])/) { "\($0.output.1)\u{1}" }.split(separator: "\u{1}").map(String.init) }
      paragraphs = stride(from: 0, to: sentences.count, by: 3).map {
        sentences[$0..<min($0 + 3, sentences.count)].joined(separator: " ")
      }
    }
    // At most three sentences: the small model can run on into the article.
    let shortSentences = short.joined(separator: " ")
      .replacing(/([.!?]”?(?:\s*\[\d+\])*)\s+(?=[A-Z“"])/) { "\($0.output.1)\u{1}" }
      .split(separator: "\u{1}").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    // and short means short: about 300 characters, never less than a sentence.
    var kept: [String] = []
    for sentence in shortSentences.prefix(3) where kept.isEmpty || (kept + [sentence]).joined(separator: " ").count <= 300 {
      kept.append(sentence)
    }
    let shortText = kept.joined(separator: " ")
    return WrittenStory(
      headline: headline, dek: dek, short: shortText.isEmpty ? nil : validCitations(shortText, count: count), quote: quote,
      paragraphs: paragraphs, keyPoints: points, timeline: timeline,
      disagreements: disagree, sources: [], engine: .device, createdAt: .now
    )
  }

  /// `"the words" — who said it [n]`; nil for "none" or a line with no quoted words.
  static func parseQuote(_ line: String, count: Int) -> WrittenStory.Quote? {
    let text = line.trimmingCharacters(in: .whitespaces)
    guard text.lowercased().trimmingCharacters(in: .punctuationCharacters) != "none",
          let match = text.firstMatch(of: /["“«](.{12,400}?)["”»]/) else { return nil }
    var rest = String(text[match.range.upperBound...])
    let number = rest.firstMatch(of: /\[(\d+)/).flatMap { Int($0.output.1) }.flatMap { (1...count).contains($0) ? $0 : nil }
    rest = rest.replacing(/\[[\d,\s]+\]/, with: "")
      .trimmingCharacters(in: CharacterSet(charactersIn: " -–—,.:").union(.whitespaces))
    let words = String(match.output.1).trimmingCharacters(in: .whitespaces)
    return WrittenStory.Quote(text: words, speaker: rest.isEmpty ? nil : rest, number: number)
  }

  /// A model's quote stays only when an article really has those words (letters and digits
  /// compared, so curly quotes and spacing don't matter): a quote must never be made up.
  static func verified(_ quote: WrittenStory.Quote?, in sources: [SourceText]) -> WrittenStory.Quote? {
    guard let quote else { return nil }
    func bare(_ text: String) -> String { String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init)) }
    let needle = bare(quote.text)
    guard needle.count >= 12 else { return nil }
    return sources.contains { bare($0.text).contains(needle) || bare($0.title).contains(needle) } ? quote : nil
  }

  /// "[2, 3]" → "[2][3]"; numbers past the last source go.
  static func validCitations(_ text: String, count: Int) -> String {
    text.replacing(/\[(\d+(?:\s*[,;]\s*\d+)*)\]/) { match in
      String(match.output.1).split(whereSeparator: { ",; ".contains($0) }).compactMap { Int($0) }
        .filter { (1...count).contains($0) }.map { "[\($0)]" }.joined()
    }
  }
}

/// Keeps one writer per story for the whole visit, so a story written ahead (or still being
/// written when you leave its page) is there when you open it, and writes ahead in the
/// background: the top stories after a sync, and the next ones in the pager while you read.
/// One background story at a time, and only while the story you're reading isn't being
/// written; not in Low Power Mode.
@MainActor @Observable final class StoryDesk {
  static let shared = StoryDesk()

  @ObservationIgnored private var writers: [UUID: StoryWriter] = [:]
  @ObservationIgnored private var order: [UUID] = []
  @ObservationIgnored private var queue: [StoryCluster] = []
  @ObservationIgnored private var draining = false
  /// The story on screen: its writing goes before anything written ahead.
  @ObservationIgnored private weak var foreground: StoryWriter?

  /// Stories kept in memory with their full texts.
  static let kept = 24

  func writer(for cluster: StoryCluster) -> StoryWriter {
    if let writer = writers[cluster.id] { return writer }
    let writer = StoryWriter()
    writers[cluster.id] = writer
    order.append(cluster.id)
    // The oldest finished ones go; a story still being written stays.
    while order.count > Self.kept, let old = order.first(where: { writers[$0]?.isWorking == false }) {
      writers[old] = nil
      order.removeAll { $0 == old }
    }
    return writer
  }

  /// The reader opened it: write it now unless it's written or being written. Not tied to the
  /// page, so leaving it doesn't throw the work away.
  func open(_ cluster: StoryCluster) {
    let writer = writer(for: cluster)
    foreground = writer
    switch writer.phase {
    case .idle, .failed: Task { await writer.run(cluster) }
    default: break
    }
  }

  func rewrite(_ cluster: StoryCluster) {
    let writer = writer(for: cluster)
    foreground = writer
    Task { await writer.run(cluster, rewrite: true) }
  }

  /// Writes these ahead, in order, unless already written.
  func prewrite(_ clusters: [StoryCluster]) {
    guard !ProcessInfo.processInfo.isLowPowerModeEnabled, IntelligenceService.isAvailable || StoryAI.cloudAvailable else { return }
    for cluster in clusters where !queue.contains(where: { $0.id == cluster.id }) && !isWritten(cluster) {
      queue.append(cluster)
    }
    guard !draining else { return }
    draining = true
    Task {
      while !queue.isEmpty {
        // The story you're reading first.
        while foreground?.isWorking == true { try? await Task.sleep(for: .milliseconds(500)) }
        let cluster = queue.removeFirst()
        guard !isWritten(cluster) else { continue }
        let writer = writer(for: cluster)
        guard writer.phase == .idle else { continue }
        await writer.run(cluster)
      }
      draining = false
    }
  }

  /// Written this visit or before (on disk).
  func isWritten(_ cluster: StoryCluster) -> Bool {
    if writers[cluster.id]?.story != nil, writers[cluster.id]?.isWorking == false { return true }
    let picked = StoryWriter.pickSources(cluster)
    return PlusCache.exists(.stories, key: StoryWriter.storyKey(cluster, count: picked.count))
  }

  /// After a sync: the day's top three stories with several outlets.
  func prewriteTop(_ context: ModelContext) {
    let since = Date.now.addingTimeInterval(-24 * 3600)
    guard let clusters = try? context.fetch(FetchDescriptor<StoryCluster>()) else { return }
    let now = Date.now
    let ranked = clusters
      .filter { $0.updatedAt > since }
      .map { ($0, $0.outlets.count) }
      .filter { $0.1 >= 2 }
      .sorted { FeedSections.importance($0.0, outlets: $0.1, now: now) > FeedSections.importance($1.0, outlets: $1.1, now: now) }
    prewrite(ranked.prefix(3).map(\.0))
  }
}
