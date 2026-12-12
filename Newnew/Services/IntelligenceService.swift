import Foundation

#if canImport(FoundationModels)
  import FoundationModels
#endif

/// Apple Intelligence on the device, used only on a tap: one story's perspective brief, or one
/// new mute topic. Never in a loop over the feed (thermal and battery watchdogs), and every
/// result is kept so it's made once.
///
/// Where the model isn't available (older iPhones, Apple Intelligence off, most simulators) it
/// falls back to a plain preview built from the headlines, labelled as such.
enum IntelligenceService {
  /// The headline and snippet of one article: all the model ever sees.
  struct Source: Sendable {
    var outlet: String
    var title: String
    var snippet: String
  }

  /// Nil when available; otherwise why not, in a few words.
  ///
  /// Read once and kept: asking the model for its availability from a view body set off a
  /// redraw loop that froze the page.
  private(set) static var unavailability: String? = currentUnavailability()

  static var isAvailable: Bool { unavailability == nil }
  static var unavailableReason: String { unavailability ?? "" }

  /// Asks again (when the app comes forward, and before each use).
  static func refreshAvailability() {
    unavailability = currentUnavailability()
  }

  private static func currentUnavailability() -> String? {
    #if canImport(FoundationModels)
      switch SystemLanguageModel.default.availability {
      case .available: nil
      case .unavailable(.appleIntelligenceNotEnabled): "Apple Intelligence is turned off"
      case .unavailable(.modelNotReady): "Apple Intelligence is still downloading"
      case .unavailable(.deviceNotEligible): "This device doesn't support Apple Intelligence"
      default: "Apple Intelligence isn't available"
      }
    #else
      "Apple Intelligence isn't available"
    #endif
  }

  // MARK: Perspective brief

  /// One story's read, by its pillar's mode: how outlets frame the news (perspective), what
  /// reviewers make of a release (verdict), or the look and why it matters (trend). The three
  /// share one shape: a summary, two lists, each outlet's angle, and for trends the takeaways.
  static func brief(for sources: [Source], mode: BriefMode = .perspective) async throws -> ClusterPerspectiveBrief {
    // Outlets whose terms reserve AI use aren't read by the model; with none left, the
    // headline preview (no model) stands in.
    let allowed = sources.filter { OutletRules.allowsAI($0.outlet) }
    guard !allowed.isEmpty else { return previewBrief(sources, mode: mode) }
    let sources = allowed
    let cleanedSources = sources.map {
      Source(outlet: $0.outlet, title: cleanHTML($0.title), snippet: cleanHTML($0.snippet))
    }
    refreshAvailability()
    #if canImport(FoundationModels)
      if isAvailable {
        do {
          let session = LanguageModelSession(instructions: instructions(mode))
          let generated = try await structuredBrief(session: session, sources: cleanedSources, mode: mode)
          return ensureComplete(generated, sources: cleanedSources, mode: mode)
        } catch {
          // 1st fallback: Try structured generation with permissive content transformations
          let permissiveModel = SystemLanguageModel(guardrails: .permissiveContentTransformations)
          let permissiveSession = LanguageModelSession(model: permissiveModel, instructions: instructions(mode))
          if let structured = try? await structuredBrief(session: permissiveSession, sources: cleanedSources, mode: mode) {
            return ensureComplete(structured, sources: cleanedSources, mode: mode)
          }
          // 2nd fallback: Permissive plain-text generation with flexible markdown/section parser
          if let brief = try? await plainTextBrief(cleanedSources, mode: mode) {
            return ensureComplete(brief, sources: cleanedSources, mode: mode)
          }
          var preview = previewBrief(cleanedSources, mode: mode)
          preview.note = isDeclined(error)
            ? "Apple Intelligence declined to compare this story; it avoids some subjects, such as violence. Here is each outlet's headline instead."
            : "Apple Intelligence couldn't compare this story just now. Here is each outlet's headline instead."
          return preview
        }
      }
    #endif
    return previewBrief(cleanedSources, mode: mode)
  }

  #if canImport(FoundationModels)
    private static func structuredBrief(
      session: LanguageModelSession,
      sources: [Source],
      mode: BriefMode
    ) async throws -> ClusterPerspectiveBrief {
      let prompt = briefPrompt(sources, mode: mode)
      var brief: ClusterPerspectiveBrief
      switch mode {
      case .perspective:
        let r = try await session.respond(to: prompt, generating: GeneratedBrief.self).content
        brief = ClusterPerspectiveBrief(
          summary: r.summary, sharedFacts: r.sharedFacts, differences: r.differences,
          angles: r.angles.map { .init(outlet: $0.outlet, focus: $0.focus) },
          sourceCount: sources.count, isGenerated: true, createdAt: .now)
      case .verdict:
        let r = try await session.respond(to: prompt, generating: GeneratedVerdict.self).content
        brief = ClusterPerspectiveBrief(
          summary: r.verdict, sharedFacts: r.praised, differences: r.criticised,
          angles: r.angles.map { .init(outlet: $0.outlet, focus: $0.focus) },
          sourceCount: sources.count, isGenerated: true, createdAt: .now)
      case .trend:
        let r = try await session.respond(to: prompt, generating: GeneratedTrend.self).content
        brief = ClusterPerspectiveBrief(
          summary: r.shift, sharedFacts: r.names, differences: r.context,
          angles: r.angles.map { .init(outlet: $0.outlet, focus: $0.focus) },
          sourceCount: sources.count, isGenerated: true, createdAt: .now)
        brief.takeaways = r.takeaways
      }
      brief.mode = mode
      return brief
    }

    static func isDeclined(_ error: Error) -> Bool {
      if let error = error as? LanguageModelSession.GenerationError {
        switch error {
        case .guardrailViolation, .refusal: return true
        default: break
        }
      }
      return String(describing: error).localizedCaseInsensitiveContains("refus")
    }

    /// The same brief with the permissive guardrails, in a line format the app parses:
    /// SUMMARY:, AGREE:, DIFFER:, TAKE: and ANGLE: outlet | focus.
    static func plainTextBrief(_ sources: [Source], mode: BriefMode = .perspective) async throws -> ClusterPerspectiveBrief? {
      let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
      let session = LanguageModelSession(model: model, instructions: instructions(mode))
      let format: String
      switch mode {
      case .perspective:
        format = """
          SUMMARY: one or two sentences on what happened, using facts most outlets agree on
          AGREE: a fact several outlets report (write 2 to 4 separate AGREE: lines)
          DIFFER: how one outlet's headline or framing differs, naming the outlet (write 1 to 3 separate DIFFER: lines)
          """
      case .verdict:
        format = """
          SUMMARY: the overall verdict, in one or two sentences
          AGREE: something reviewers praise (write 1 to 4 separate AGREE: lines)
          DIFFER: something reviewers criticise (write 0 to 3 separate DIFFER: lines)
          """
      case .trend:
        format = """
          SUMMARY: the key shift in style or taste, in one or two sentences
          AGREE: a designer, brand, piece or place it features (write 1 to 5 separate AGREE: lines)
          DIFFER: why people are talking about it (write 1 to 2 separate DIFFER: lines)
          TAKE: something a reader could try or take from it (write 1 to 3 separate TAKE: lines)
          """
      }
      let prompt = briefPrompt(sources, mode: mode) + """


        Answer in plain text using these exact line prefixes (do not use markdown bolding):
        \(format)
        ANGLE: outlet name | what it focuses on, under 10 words (one ANGLE: line per outlet)
        """
      let text = try await session.respond(to: prompt).content

      enum SectionKey { case none, summary, agree, differ, take, angle }
      var currentSection: SectionKey = .none

      var summary = ""
      var agree: [String] = []
      var differ: [String] = []
      var take: [String] = []
      var angles: [ClusterPerspectiveBrief.Angle] = []

      func tidy(_ raw: String) -> String {
        let parts = raw.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        return parts.count == 2 ? "\(parts[0]): \(parts[1])" : raw
      }

      func parseAngle(_ raw: String) -> ClusterPerspectiveBrief.Angle? {
        for sep in ["|", ":", "–", " - "] {
          let parts = raw.components(separatedBy: sep).map { $0.trimmingCharacters(in: .whitespaces) }
          if parts.count >= 2, !parts[0].isEmpty {
            let focus = parts.dropFirst().joined(separator: ": ").trimmingCharacters(in: .whitespaces)
            if !focus.isEmpty {
              return .init(outlet: parts[0], focus: focus)
            }
          }
        }
        return nil
      }

      for rawLine in text.split(whereSeparator: \.isNewline) {
        // Strip markdown asterisks, leading bullets (-, *, •), and numbering
        var line = rawLine.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
        while let first = line.first, ["-", "*", "•"].contains(first) {
          line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        guard !line.isEmpty else { continue }

        let upper = line.uppercased()
        func extractAfter(_ prefix: String) -> String? {
          guard upper.hasPrefix(prefix) else { return nil }
          return String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }

        if let v = extractAfter("SUMMARY:") {
          currentSection = .summary
          if !v.isEmpty { summary = summary.isEmpty ? v : "\(summary) \(v)" }
        } else if let v = extractAfter("AGREE:") ?? extractAfter("THEY AGREE:") ?? extractAfter("SHARED FACTS:") {
          currentSection = .agree
          if !v.isEmpty { agree.append(tidy(v)) }
        } else if let v = extractAfter("DIFFER:") ?? extractAfter("THEY DIFFER:") ?? extractAfter("DIFFERENCES:") {
          currentSection = .differ
          if !v.isEmpty { differ.append(tidy(v)) }
        } else if let v = extractAfter("TAKE:") ?? extractAfter("TAKEAWAY:") ?? extractAfter("TAKEAWAYS:") {
          currentSection = .take
          if !v.isEmpty { take.append(tidy(v)) }
        } else if let v = extractAfter("ANGLE:") ?? extractAfter("ANGLES:") ?? extractAfter("EACH OUTLET'S ANGLE:") {
          currentSection = .angle
          if !v.isEmpty, let parsed = parseAngle(v) {
            angles.append(parsed)
          }
        } else {
          // Continuation line under the current section header
          switch currentSection {
          case .summary:
            summary = summary.isEmpty ? line : "\(summary) \(line)"
          case .agree:
            agree.append(tidy(line))
          case .differ:
            differ.append(tidy(line))
          case .take:
            take.append(tidy(line))
          case .angle:
            if let parsed = parseAngle(line) { angles.append(parsed) }
          case .none:
            break
          }
        }
      }

      guard !summary.isEmpty else { return nil }
      return ClusterPerspectiveBrief(
        summary: summary,
        sharedFacts: Array(agree.prefix(5)),
        differences: Array(differ.prefix(3)),
        angles: angles,
        sourceCount: sources.count,
        isGenerated: true,
        createdAt: .now,
        mode: mode,
        takeaways: take.isEmpty ? nil : Array(take.prefix(3))
      )
    }
  #endif

  /// Ensures that even when outlets run near-identical wire copy (or when the fallback text
  /// parser is used), the brief never renders with missing outlet angles.
  private static func ensureComplete(
    _ brief: ClusterPerspectiveBrief,
    sources: [Source],
    mode: BriefMode
  ) -> ClusterPerspectiveBrief {
    var result = brief
    if result.angles.isEmpty {
      var seen = Set<String>()
      let unique = sources.filter { seen.insert($0.outlet).inserted }
      result.angles = unique.prefix(6).map { .init(outlet: $0.outlet, focus: $0.title) }
    }
    return result
  }

  /// Decodes common HTML entities (`&rsquo;`, `&#039;`, `&amp;`, `&quot;`, etc.) so neither the UI
  /// nor the on-device language model sees raw HTML codes.
  nonisolated static func cleanHTML(_ text: String) -> String {
    guard text.contains("&") else { return text }
    var out = text
    let entities: [(String, String)] = [
      ("&rsquo;", "’"), ("&lsquo;", "‘"), ("&#8217;", "’"), ("&#8216;", "‘"),
      ("&#039;", "'"), ("&#39;", "'"), ("&apos;", "'"),
      ("&ldquo;", "“"), ("&rdquo;", "”"), ("&#8220;", "“"), ("&#8221;", "”"),
      ("&quot;", "\""), ("&#34;", "\""),
      ("&ndash;", "–"), ("&mdash;", "—"), ("&#8211;", "–"), ("&#8212;", "—"),
      ("&nbsp;", " "), ("&#160;", " "), ("&hellip;", "…"), ("&amp;", "&")
    ]
    for (entity, replacement) in entities {
      out = out.replacingOccurrences(of: entity, with: replacement)
    }
    return out
  }

  static let briefInstructions = """
    You compare how news outlets cover one event. You only see each outlet's headline and \
    snippet, never the full article. Be neutral and brief. Always include 2 to 4 shared facts \
    that outlets agree on, 1 to 3 differences in wording, framing or details between outlets \
    (even when outlets use similar wire copy, note differences in headline emphasis), and \
    each outlet's angle. Don't invent facts, quotes or numbers that aren't in the text.
    """

  static func instructions(_ mode: BriefMode) -> String {
    switch mode {
    case .perspective: briefInstructions
    case .verdict: """
      You sum up what reviewers and outlets make of one release: a gadget, film, show, album \
      or game. You only see each outlet's headline and snippet, never the full review. Say \
      what they praise, what they criticise and the overall verdict. Be brief. Use only what \
      the text says; if it says little, keep the lists short. Don't invent scores or quotes.
      """
    case .trend: """
      You read one fashion, design, food or travel story the way a magazine editor would: the \
      key shift in style or taste, the designers, brands, pieces or places it features, why \
      people are talking about it, and what a reader could take from it. You only see each \
      outlet's headline and snippet. Be brief and concrete. Use only what the text says; if it \
      says little, keep the lists short.
      """
    }
  }

  /// Headlines and snippets only, trimmed so ten outlets fit well inside the context window.
  static func briefPrompt(_ sources: [Source], mode: BriefMode = .perspective) -> String {
    let lines = sources.prefix(10).map { source in
      "- \(source.outlet): \(source.title). \(String(source.snippet.prefix(280)))"
    }
    let heading =
      switch mode {
      case .perspective: "Coverage of one event by \(sources.count) outlets:"
      case .verdict: "What \(sources.count == 1 ? "one outlet says" : "\(sources.count) outlets say") about one release:"
      case .trend: "\(sources.count == 1 ? "One story" : "\(sources.count) stories") about one look, place or dish:"
      }
    return heading + "\n" + lines.joined(separator: "\n")
  }

  /// Without the model: the facts are the snippets, each outlet's angle its own headline.
  static func previewBrief(_ sources: [Source], mode: BriefMode = .perspective) -> ClusterPerspectiveBrief {
    var seen = Set<String>()
    let unique = sources.filter { seen.insert($0.outlet).inserted }
    return ClusterPerspectiveBrief(
      summary: sources.first?.snippet ?? "",
      sharedFacts: [],
      differences: [],
      angles: unique.map { .init(outlet: $0.outlet, focus: $0.title) },
      sourceCount: sources.count, isGenerated: false, createdAt: .now, mode: mode)
  }

  // MARK: Breaking alerts

  /// A breaking alert's line, from the headlines this iPhone read itself: what happened, in
  /// under 80 characters, neutral, from facts the outlets share, no outlet named. The one use
  /// that isn't a tap (2026-11-17): at most 6 breaking alerts a day, each once. Nil without
  /// the model or when it declines; the alert keeps the words it came with.
  static func alertSubject(_ sources: [Source]) async -> String? {
    refreshAvailability()
    #if canImport(FoundationModels)
      let sources = sources.filter { OutletRules.allowsAI($0.outlet) }
      guard isAvailable, !sources.isEmpty else { return nil }
      let instructions = """
        Write the one line of a breaking-news alert: what happened, as plain fact, under 80 \
        characters. Use only what several of the headlines agree on. No outlet names, no \
        quotation marks, no opinion, no question, no full stop at the end.
        """
      let prompt = sources.prefix(6).map { "\($0.title). \(cleanHTML($0.snippet))" }.joined(separator: "\n")
      func tidy(_ text: String) -> String? {
        var line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        line = line.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"“”.")))
        guard line.count >= 12, line.count <= 110 else { return nil }
        return line
      }
      if let response = try? await LanguageModelSession(instructions: instructions).respond(to: prompt),
        let line = tidy(response.content)
      {
        return line
      }
      // Hard news often trips the default guardrails (war, attacks): the permissive ones.
      let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
      if let response = try? await LanguageModelSession(model: model, instructions: instructions).respond(to: prompt) {
        return tidy(response.content)
      }
    #endif
    return nil
  }

  /// A breaking alert whose story this iPhone doesn't have: the push's three words ("Kress,
  /// interim, Colette") as a short topic label ("Colette Kress, interim"). Every word kept, at
  /// most six words in all and no verb, so it can't claim what the words don't say. Nil without
  /// the model or when it adds too much; the alert keeps its words.
  static func alertTopic(_ words: String) async -> String? {
    refreshAvailability()
    #if canImport(FoundationModels)
      guard isAvailable else { return nil }
      let keys = words.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count >= 3 }
      guard !keys.isEmpty else { return nil }
      let instructions = """
        Turn the keywords of a news story into a short topic label, like a newspaper section \
        heading: at most six words, every keyword kept, names written in full order. Names and \
        nouns only: no verb, no claim about what happened, no quotation marks, no full stop.
        """
      func tidy(_ text: String) -> String? {
        let line = (text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "")
          .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"“”.")))
        let lower = line.lowercased()
        guard !line.isEmpty, line.split(separator: " ").count <= 6, keys.allSatisfy({ lower.contains($0) }) else { return nil }
        return line
      }
      let prompt = "Keywords: \(words)"
      if let response = try? await LanguageModelSession(instructions: instructions).respond(to: prompt),
        let line = tidy(response.content)
      {
        return line
      }
      let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
      if let response = try? await LanguageModelSession(model: model, instructions: instructions).respond(to: prompt) {
        return tidy(response.content)
      }
    #endif
    return nil
  }

  // MARK: The page being read

  /// The publisher's page the reader has open, summed up in 3 to 5 lines, on a tap
  /// (`PublisherPageView`, never for `OutletRules.noAI` outlets). Nothing is stored. The default
  /// guardrails first, then the permissive ones (they decline much hard news); the text halved
  /// if it doesn't fit. Nil without the model or when it declines.
  static func pageSummary(_ text: String) async -> [String]? {
    refreshAvailability()
    #if canImport(FoundationModels)
      guard isAvailable else { return nil }
      let instructions = """
        You sum up the news article on a web page for its reader. Use only what the page says; \
        add nothing. Ignore menus, adverts, captions and links to other stories. Write in the \
        article's language.
        """
      func lines(_ raw: String) -> [String] {
        // "- ", "• - ", "1. ": every list mark before the words goes; lines without one aren't points.
        raw.split(whereSeparator: \.isNewline).compactMap { line in
          let plain = line.replacingOccurrences(of: "**", with: "")
          let marks = #"^\s*((?:[-•*–·]|\d+[.)])\s*)+"#
          guard let range = plain.range(of: marks, options: .regularExpression) else { return nil }
          let text = plain[range.upperBound...].trimmingCharacters(in: .whitespaces)
          return text.isEmpty ? nil : text
        }
      }
      var limit = 6_000
      for model in [SystemLanguageModel.default, SystemLanguageModel(guardrails: .permissiveContentTransformations)] {
        while true {
          let prompt = "\(cleanHTML(String(text.prefix(limit))))\n\nSum up this article in 3 to 5 short points, each a full sentence on its own line starting with \"- \"."
          do {
            let response = try await LanguageModelSession(model: model, instructions: instructions).respond(to: prompt)
            let points = lines(response.content)
            if !points.isEmpty { return Array(points.prefix(5)) }
            break
          } catch LanguageModelSession.GenerationError.exceededContextWindowSize where limit > 1_500 {
            limit /= 2
          } catch {
            break
          }
        }
      }
    #endif
    return nil
  }

  // MARK: Ranking

  /// How much a news story matters for a general reader, 1–5, worked out from two plain
  /// questions the model answers about it: what kind of story it is, and how far its
  /// consequences reach. Asked for a 1–5 directly, the model gave nearly every story a 4; asked to
  /// compare 20 at once, it picked a migrant-boat probe over an election (2026-11-27). The
  /// second use that isn't a tap: the top 20 news stories after a sync, one short call each,
  /// while ranking with Apple Intelligence is on (`ImportanceSignals.ranksWithAI`). `story` is
  /// one line from an outlet that allows AI use. Nil without the model or when it declines.
  static func importance(of story: String) async -> Int? {
    #if canImport(FoundationModels)
      guard isAvailable else { return nil }
      let instructions = "You classify news stories for a front-page editor. Answer about the story as reported."
      let prompt = "Story: \(story)"
      if let response = try? await LanguageModelSession(instructions: instructions).respond(to: prompt, generating: GeneratedStoryTraits.self) {
        return response.content.importance
      }
      // Hard news trips the guardrails even with the permissive ones when the answer is typed:
      // the same two questions in plain text, parsed.
      let kinds = StoryKind.allCases.map { "\($0)" }
      let reaches = StoryReach.allCases.map { "\($0)" }
      let plain = prompt + """

        Answer in two lines only:
        KIND: one of \(kinds.joined(separator: ", "))
        REACH: one of \(reaches.joined(separator: ", ")) (how far its consequences reach)
        """
      let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
      if let response = try? await LanguageModelSession(model: model, instructions: instructions).respond(to: plain) {
        let text = response.content.lowercased()
        func pick<T>(_ label: String, _ all: [T]) -> T? {
          let line = text.split(whereSeparator: \.isNewline).first { $0.contains(label) }.map(String.init) ?? text
          return all.first { line.contains("\($0)") }
        }
        if let kind = pick("kind", StoryKind.allCases), let reach = pick("reach", StoryReach.allCases) {
          return GeneratedStoryTraits(kind: kind, reach: reach).importance
        }
      }
    #endif
    return nil
  }

  // MARK: Topics

  /// A followed or muted topic as example headlines (compared with stories by meaning) and a
  /// few telling words or names (matched exactly).
  static func topicExamples(_ phrase: String) async -> (headlines: [String], keywords: [String]) {
    refreshAvailability()
    #if canImport(FoundationModels)
      if isAvailable {
        let session = LanguageModelSession(instructions: """
          You help someone describe a topic for their news feed, to follow or to hide. Write \
          realistic, varied, neutral headlines a news site might publish about the topic, and \
          list the names and specific terms that only stories about this topic would use: \
          the people, companies, products, places, agencies and events this topic is about. \
          Never broad words like device, service, tool, developer, conference, technology, \
          business, market, news or update.
          """)
        if let response = try? await session.respond(to: "Topic: \(phrase)", generating: GeneratedMuteTopic.self) {
          let keywords = response.content.keywords.map { $0.lowercased() }.filter { $0.count > 2 }
          return (response.content.exampleHeadlines, keywords)
        }
      }
    #endif
    // Without the model the phrase itself stands in for the headlines; its words for keywords.
    return ([phrase], [phrase.lowercased()])
  }
}

#if canImport(FoundationModels)
  @Generable
  struct GeneratedBrief {
    @Guide(description: "One or two sentences on what happened, using only facts most outlets agree on.")
    var summary: String
    @Guide(description: "Facts several outlets report, each under 15 words.", .count(2...4))
    var sharedFacts: [String]
    @Guide(description: "How the coverage differs: emphasis, headline framing, or details only some outlets mention. Each is one sentence that names the outlet once, as its subject, like \"Fjord Herald focuses on the cost.\" Under 20 words.", .count(1...3))
    var differences: [String]
    @Guide(description: "Each outlet's angle on the story, one entry per outlet.")
    var angles: [GeneratedAngle]
  }

  @Generable
  struct GeneratedVerdict {
    @Guide(description: "The overall verdict in one or two sentences, from what the outlets say.")
    var verdict: String
    @Guide(description: "What reviewers praise, each under 15 words.", .count(1...4))
    var praised: [String]
    @Guide(description: "What reviewers criticise, each under 15 words. Empty if nothing is criticised.", .maximumCount(3))
    var criticised: [String]
    @Guide(description: "Each outlet's take, one entry per outlet.")
    var angles: [GeneratedAngle]
  }

  @Generable
  struct GeneratedTrend {
    @Guide(description: "The key shift in style or taste, in one or two sentences.")
    var shift: String
    @Guide(description: "Designers, brands, pieces, places or dishes it features, each a short phrase.", .count(1...5))
    var names: [String]
    @Guide(description: "Why people are talking about it: the cultural context, each one sentence under 20 words.", .count(1...2))
    var context: [String]
    @Guide(description: "What a reader could try or take from it, each under 15 words.", .count(1...3))
    var takeaways: [String]
    @Guide(description: "Each outlet's angle, one entry per outlet.")
    var angles: [GeneratedAngle]
  }

  @Generable
  struct GeneratedAngle {
    @Guide(description: "The outlet's name, exactly as given.")
    var outlet: String
    @Guide(description: "What this outlet focuses on, under 10 words.")
    var focus: String
  }

  @Generable
  struct GeneratedMuteTopic {
    @Guide(description: "Realistic news headlines about the topic, each a different kind of story, each naming a specific person, product or event.", .count(4))
    var exampleHeadlines: [String]
    @Guide(description: "Names of people, products, places or events that rarely appear outside this topic, lower case. Never broad words like device, service or tech.", .maximumCount(6))
    var keywords: [String]
  }

  @Generable
  struct GeneratedStoryTraits {
    @Guide(description: "What the story is mainly about.")
    var kind: StoryKind
    @Guide(description: "How far the consequences of what happened reach.")
    var reach: StoryReach

    /// War 5 … sport, entertainment and lifestyle 1; then a step up for consequences reaching
    /// the world, down for a city or a few people.
    var importance: Int {
      let base: Double = switch kind {
      case .war: 4.5
      case .disaster: 4
      case .election, .government: 3.5
      case .economy, .epidemic: 3.5
      case .court: 3
      case .crime: 2.5
      case .science: 2.5
      case .company: 2
      case .sport, .entertainment, .lifestyle: 1
      case .human: 1.5
      }
      let step: Double = switch reach {
      case .world: 1
      case .country: 0.5
      case .region: 0
      case .city: -0.5
      case .few: -1
      }
      return Int(min(max((base + step).rounded(), 1), 5))
    }
  }

  @Generable
  enum StoryKind: CaseIterable {
    case war, disaster, election, government, economy, epidemic, court, crime, science, company, sport, entertainment, lifestyle, human
  }

  @Generable
  enum StoryReach: CaseIterable {
    case world, country, region, city, few
  }
#endif
