import Foundation
import Observation

#if canImport(FoundationModels)
  import FoundationModels
#endif

/// "More details" on a story, written on a tap from the articles' own text (the original app's
/// read had only headlines and snippets): each outlet's angle, what they agree on, where they
/// differ, the background, a timeline and what isn't known yet. Kept on disk per story and
/// source count (`PlusCache`, kind `analyses`).
nonisolated struct StoryAnalysis: Codable, Sendable, Equatable {
  struct Angle: Codable, Sendable, Equatable, Hashable {
    var number: Int
    var outlet: String
    var focus: String
  }

  var angles: [Angle]
  var agree: [String]
  var differ: [String]
  var context: [String]
  var timeline: [WrittenStory.Moment]
  var unknown: [String]
  var engine: WrittenStory.Engine
  var createdAt: Date

  var isEmpty: Bool { angles.isEmpty && agree.isEmpty && differ.isEmpty && context.isEmpty && timeline.isEmpty && unknown.isEmpty }
}

/// Writes one story's analysis when asked; the page keeps one per story.
@MainActor @Observable final class StoryAnalyst {
  enum Phase: Equatable { case idle, working, done, failed(String) }

  private(set) var phase: Phase = .idle
  private(set) var analysis: StoryAnalysis?

  var isWorking: Bool { phase == .working }
  /// For the progress card: how many articles it reads, and how long the last pass took.
  private(set) var articleCount = 0
  private(set) var tookSeconds: Double?

  /// A kept analysis, without writing one.
  func load(_ cluster: StoryCluster) {
    guard analysis == nil else { return }
    let key = Self.key(cluster)
    if let kept: StoryAnalysis = PlusCache.load(.analyses, key: key) {
      analysis = kept
      phase = .done
    }
  }

  /// Writes it from the articles the writer read (their whole text where it was read).
  func run(_ cluster: StoryCluster, writer: StoryWriter, rewrite: Bool = false) async {
    guard !isWorking else { return }
    let key = Self.key(cluster)
    if !rewrite, let kept: StoryAnalysis = PlusCache.load(.analyses, key: key) {
      analysis = kept
      phase = .done
      return
    }
    let picked = writer.sources.isEmpty ? StoryWriter.pickSources(cluster) : writer.sources
    let inputs = picked.enumerated().map { index, item in
      let article = writer.article(for: item)
      let full = article?.isFull == true
      return StoryAI.SourceText(
        number: index + 1, url: item.url, outlet: item.outlet, title: item.title,
        text: full ? article!.text : item.snippet, isFull: full
      )
    }
    guard IntelligenceService.isAvailable || StoryAI.cloudAvailable else {
      phase = .failed(IntelligenceService.unavailableReason)
      return
    }
    articleCount = inputs.count
    tookSeconds = nil
    analysis = nil
    let started = Date.now
    phase = .working
    do {
      let topic = writer.story?.headline ?? cluster.lead?.title ?? ""
      let written = try await Self.write(Self.focused(inputs), topic: topic) { [weak self] draft in self?.analysis = draft }
      guard !written.isEmpty else { throw StoryAI.Failure.empty }
      PlusCache.save(written, .analyses, key: key)
      analysis = written
      tookSeconds = Date.now.timeIntervalSince(started)
      phase = .done
    } catch {
      phase = analysis?.isEmpty == false ? .done : .failed(StoryAI.describe(error).replacingOccurrences(of: "write this story", with: "analyse this story"))
    }
  }

  /// Live pages ("Germany news: …") cover many stories: a long article keeps its first
  /// paragraph and the paragraphs that share two telling words with the story's headlines.
  static func focused(_ sources: [StoryAI.SourceText]) -> [StoryAI.SourceText] {
    func words(_ text: String) -> Set<String> {
      Set(text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count >= 5 })
    }
    let headlineWords = sources.reduce(into: Set<String>()) { $0.formUnion(words($1.title)) }
    return sources.map { source in
      let paragraphs = source.text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
      guard paragraphs.count > 12 else { return source }
      let kept = paragraphs.enumerated().filter { index, paragraph in
        index == 0 || words(paragraph).intersection(headlineWords).count >= 2
      }.map(\.element)
      guard kept.count >= 2 else { return source }
      var focused = source
      focused.text = kept.joined(separator: "\n")
      return focused
    }
  }

  static func key(_ cluster: StoryCluster) -> String {
    StoryWriter.storyKey(cluster, count: StoryWriter.pickSources(cluster).count)
  }

  // MARK: Writing

  static let instructions = """
    You are a media analyst. You compare how the numbered articles report the same news. Use \
    only what the articles say; never add facts of your own. Cite the article numbers in square \
    brackets, like [2] or [1][3]. Describe; don't judge the outlets. Write in the language most \
    of the articles use. Be concise.
    """

  static let format = """
    Answer in exactly this format, with these labels and nothing before them:
    ANGLES:
    - n | what article n puts first or stresses, in one short sentence (one line per article)
    AGREE:
    - a fact the articles share, stated plainly and cited (2 to 4 lines)
    DIFFER:
    - one real difference per line (a number, an account, a cause or what is left out), each \
    side cited; "- none" if they agree
    CONTEXT:
    - background the articles give that helps understand the news, cited (1 to 3 lines)
    TIMELINE:
    - the day or time | what happened [n] (as the articles give it; never add a year they don't)
    UNKNOWN:
    - what the articles say is not yet known or confirmed, cited; "- none" if nothing
    State each line as the fact itself: never begin with "all articles", "the articles", a \
    category name or a label from this format.
    """

  /// One pass: Private Cloud Compute with every article long, else the device model with each
  /// article's text shared out (more of it than the brief reads, in one call).
  static func write(
    _ sources: [StoryAI.SourceText], topic: String, partial: @MainActor @escaping (StoryAnalysis) -> Void
  ) async throws -> StoryAnalysis {
    #if canImport(FoundationModels)
      if StoryAI.cloudAvailable {
        do {
          let model = PrivateCloudComputeLanguageModel()
          let prompt = prompt(sources, topic: topic, share: 10_000)
          let session = LanguageModelSession(model: model, instructions: instructions)
          var result = try await stream(session.streamResponse(to: prompt, contextOptions: ContextOptions(reasoningLevel: .light)), sources: sources, partial: partial)
          result.engine = .cloud
          return result
        } catch {
          // Declined, over quota or offline: the device's permissive pass may still do it.
        }
      }
      let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
      var budget = 9_000
      while true {
        let session = LanguageModelSession(model: model, instructions: instructions)
        do {
          var result = try await stream(session.streamResponse(to: prompt(sources, topic: topic, share: min(3_000, budget / max(sources.count, 1)))), sources: sources, partial: partial)
          result.engine = .device
          return result
        } catch LanguageModelSession.GenerationError.exceededContextWindowSize where budget > 2_000 {
          budget /= 2
        }
      }
    #else
      throw StoryAI.Failure.empty
    #endif
  }

  #if canImport(FoundationModels)
    static func prompt(_ sources: [StoryAI.SourceText], topic: String, share: Int) -> String {
      "The story: \(topic)\nSome articles are live pages about several stories: use only what is about this story.\n\n"
        + sources.map { "[\($0.number)] \($0.outlet): \($0.title)\n\(StoryAI.opening($0.text, share))" }
        .joined(separator: "\n\n") + "\n\n" + format
    }

    static func stream(
      _ response: LanguageModelSession.ResponseStream<String>, sources: [StoryAI.SourceText],
      partial: @MainActor @escaping (StoryAnalysis) -> Void
    ) async throws -> StoryAnalysis {
      var content = ""
      var shown = Date.distantPast
      for try await snapshot in response {
        content = snapshot.content
        guard Date.now.timeIntervalSince(shown) > 0.3 else { continue }
        shown = .now
        await partial(parse(content, sources: sources))
      }
      return parse(content, sources: sources)
    }
  #endif

  /// A line without the scaffolding the model copies: "what |", "numbers:", "all articles
  /// agree that", a trailing "– none mention …"; first letter capitalised.
  static func clean(_ line: String) -> String {
    var text = line
    for pattern in [
      #"^(\[\d+\]\s*)+[–—:-]?\s*(?=.*\[\d+\])"#,
      #"^(what|when|the day or time)\s*\|\s*"#,
      #"^(numbers?|accounts?|causes?|emphasis|omissions?|what is left out)\s*:\s*"#,
      #"^(all|both|the|most)\s+(articles|outlets|reports)\s+(agree|confirm|state|report|say|note|mention)s?\s+(on\s+|that\s+)?"#,
      #"\s*[–—-]\s*(none|no article|neither)\b[^\[]*?(?=(\s*(\[\d+\])+)?\.?$)"#,
    ] {
      text = text.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
    }
    text = text.replacingOccurrences(of: #"\s+([.,;:])"#, with: "$1", options: .regularExpression)
    text = text.trimmingCharacters(in: .whitespaces)
    if let first = text.first, first.isLowercase { text = first.uppercased() + text.dropFirst() }
    return text
  }

  /// "None; all outlets report the same…": a line saying there's nothing.
  nonisolated static func saysNone(_ text: String) -> Bool {
    text.range(of: #"^\s*(none|no differences?|nothing)\s*[;:,.–—-]"#, options: [.regularExpression, .caseInsensitive]) != nil
  }

  /// The labelled answer; lines that say "none" and citations past the last article go.
  static func parse(_ raw: String, sources: [StoryAI.SourceText]) -> StoryAnalysis {
    enum Section { case none, angles, agree, differ, context, timeline, unknown }
    var result = StoryAnalysis(angles: [], agree: [], differ: [], context: [], timeline: [], unknown: [], engine: .device, createdAt: .now)
    var section = Section.none
    let count = sources.count
    let labels: [(String, Section)] = [("ANGLES", .angles), ("AGREE", .agree), ("DIFFER", .differ), ("CONTEXT", .context), ("TIMELINE", .timeline), ("UNKNOWN", .unknown)]

    for line in raw.components(separatedBy: .newlines) {
      let plain = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "#", with: "").trimmingCharacters(in: .whitespaces)
      if let (_, next) = labels.first(where: { plain.uppercased().hasPrefix($0.0 + ":") }) {
        section = next
        continue
      }
      guard let first = plain.first, "-•*".contains(first) else { continue }
      let text = String(plain.dropFirst()).trimmingCharacters(in: .whitespaces)
      let bare = text.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
      guard !text.isEmpty, !["none", "n/a", "nothing", "none so far"].contains(bare), !Self.saysNone(text) else { continue }
      let cited = StoryAI.validCitations(clean(text), count: count)
      // "[1]" alone, or a line of only citations and dashes: nothing to say.
      guard section == .angles || CitedText.plain(cited).filter(\.isLetter).count >= 12 else { continue }
      switch section {
      case .angles:
        // "2 | focus", "[2] | focus" or "The Guardian [2]: focus".
        let parts = text.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        let head = parts.count == 2 ? parts[0] : text
        guard let number = head.firstMatch(of: /(\d+)/).flatMap({ Int($0.output.1) }), (1...max(count, 1)).contains(number), count > 0 else { continue }
        var focus = parts.count == 2 ? parts[1] : text
        if parts.count < 2, let colon = focus.firstIndex(of: ":") { focus = String(focus[focus.index(after: colon)...]) }
        focus = clean(focus.replacing(/\[[\d,\s]+\]/, with: ""))
        guard !focus.isEmpty, !result.angles.contains(where: { $0.number == number }) else { continue }
        result.angles.append(.init(number: number, outlet: sources[number - 1].outlet, focus: focus))
      case .agree: result.agree.append(cited)
      case .differ: result.differ.append(cited)
      case .context: result.context.append(cited)
      case .unknown: result.unknown.append(cited)
      case .timeline:
        let parts = text.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        // "when | …" copied from the format: no time given.
        let when = parts.count == 2 && !["when", "the day or time", "date", "time"].contains(parts[0].lowercased()) ? parts[0] : ""
        result.timeline.append(.init(when: when, what: StoryAI.validCitations(clean(parts.count == 2 ? parts[1] : text), count: count)))
      case .none: break
      }
    }
    return result
  }
}
