import SwiftUI

/// newnew+'s story page, in place of `StoryDetailView`: the story written as one article from
/// every outlet's full text, with numbered citations, then key points, a timeline, where the
/// outlets differ, the pictures, and each source in full.
struct PlusStoryView: View {
  let cluster: StoryCluster
  /// The next stories in the pager: written ahead while this one is read.
  var upNext: [StoryCluster] = []
  @Environment(FeedSyncPipeline.self) var pipeline
  /// Shared with the desk: it may already be written, or being written.
  @State private var writer: StoryWriter
  /// The source open in the reader.
  @State private var reading: ReaderItem?
  /// The whole written story is shown; until then, the short version and a way in.
  @State private var expanded = false
  /// The work card shows "written" for a moment; bumped to show it again.
  @State private var showsDone = false
  @State private var doneShown = 0

  init(cluster: StoryCluster, upNext: [StoryCluster] = []) {
    self.cluster = cluster
    self.upNext = upNext
    _writer = State(initialValue: StoryDesk.shared.writer(for: cluster))
  }

  private var lead: ArticleItem? { cluster.lead }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Rhythm.beat) {
        leadSection
        statusSection
        if let story = writer.story {
          articleSection(story)
        }
        if let story = writer.story, !story.keyPoints.isEmpty {
          pointsSection(story)
        } else {
          // Until the key points arrive, what each other outlet's feed says, in their place.
          feedsSection
        }
        if let story = writer.story {
          timelineSection(story)
          disagreeSection(story)
        }
        picturesSection
        sourcesSection
      }
      .frame(maxWidth: Reading.measure, alignment: .leading)
      .padding(.horizontal, Swiss.pageInset)
      .padding(.bottom, 32)
      .frame(maxWidth: .infinity)
    }
    .swissCanvas()
    // What it's doing floats over the page, so nothing moves when it comes and goes (an
    // already written story being refreshed shows nothing).
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if isWorking || showsDone {
        WorkCard(writer: writer)
          .padding(.horizontal, Swiss.pageInset)
          .padding(.bottom, 8)
          .frame(maxWidth: Reading.measure + Swiss.pageInset * 2)
          .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .animation(.smooth(duration: 0.35), value: isWorking || showsDone)
    // Once written (or opened already written), the card says so for a few seconds, then goes.
    .onChange(of: writer.isWorking) { was, now in
      if was, !now, writer.story != nil { doneShown += 1 }
    }
    .task(id: doneShown) {
      guard doneShown > 0 else { return }
      showsDone = true
      try? await Task.sleep(for: .seconds(6))
      if !Task.isCancelled { showsDone = false }
    }
    .navigationBarTitleDisplayMode(.inline)
    .environment(\.openURL, OpenURLAction { url in
      // A citation: its source in the reader.
      if url.scheme == "plus-cite", let number = Int(url.host() ?? ""), let item = source(number) {
        reading = ReaderItem(item: item)
        return .handled
      }
      guard url.scheme == "http" || url.scheme == "https" else { return .systemAction }
      LinkOpener.open(url) { LinkOpener.presentInApp(url) }
      return .handled
    })
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu("More", systemImage: "ellipsis") {
          Button("Rewrite", systemImage: "arrow.clockwise") {
            expanded = false
            StoryDesk.shared.rewrite(cluster)
          }
          .disabled(writer.isWorking)
          if let lead, let url = URL(string: lead.url) {
            ShareLink(item: url, subject: Text(lead.title)) { Label("Share article", systemImage: "square.and.arrow.up") }
          }
          Button("Follow similar stories", systemImage: "hand.thumbsup") {
            Task { await pipeline.addTopic(like: cluster, kind: .follow) }
          }
          Button("Mute similar stories", systemImage: "hand.thumbsdown") {
            Task { await pipeline.addTopic(like: cluster, kind: .mute) }
          }
        }
      }
    }
    .sheet(item: $reading) { item in
      SourceReaderView(item: item.item, number: number(of: item.item), initial: writer.article(for: item.item))
    }
    .onAppear {
      if writer.story != nil, !isWorking { doneShown += 1 }
      StoryDesk.shared.open(cluster)
      StoryDesk.shared.prewrite(upNext)
    }
    .onAppear {
      pipeline.markRead(cluster)
      ReadLedger.record(cluster)
    }
  }

  // MARK: Sections

  @ViewBuilder
  private var leadSection: some View {
    if let lead {
      // The page's own full-size picture once read, else the feed's.
      let picture = writer.article(for: lead)?.leadPicture ?? lead.imageURL
      if picture != nil {
        PlusPicture(url: picture, aspect: 4 / 3, radius: 20)
      }
      HStack(alignment: .center, spacing: 8) {
        Text(cluster.pillar.title).font(.footnote.weight(.medium))
        Text(cluster.updatedAt.shortAgo).font(Swiss.smallFigure)
        Spacer(minLength: 6)
        DotChip("\(cluster.outlets.count) \(cluster.outlets.count == 1 ? "SOURCE" : "SOURCES")")
      }
      .foregroundStyle(Swiss.muted)

      VStack(alignment: .leading, spacing: Rhythm.tight) {
        Text(writer.story?.headline.nilIfEmpty ?? lead.title)
          .font(Swiss.headline(34, relativeTo: .title))
          .foregroundStyle(Swiss.ink)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityAddTraits(.isHeader)
        if let short = writer.story?.short {
          // The story at a glance, cited: the first thing to read.
          CitedText(short, font: Ingress.font, color: Swiss.ink, lineSpacing: Ingress.leading)
            .tracking(-0.2)
            .padding(.top, Rhythm.beat - Rhythm.tight)
        } else if let dek = writer.story?.dek {
          Ingress(text: CitedText.plain(dek))
            .padding(.top, Rhythm.beat - Rhythm.tight)
        } else if let intro = intro(lead) {
          // Until the brief's short version arrives, the lead outlet's own intro from its feed:
          // something to read at once, in the place the short version takes.
          Ingress(text: intro)
            .padding(.top, Rhythm.beat - Rhythm.tight)
        }
      }
    }
  }

  private var isWorking: Bool {
    switch writer.phase {
    case .reading: writer.willWrite
    case .writing: true
    default: false
    }
  }

  @ViewBuilder
  private var statusSection: some View {
    switch writer.phase {
    case .failed(let reason):
      Text(reason).font(.footnote).foregroundStyle(Swiss.muted)
    default:
      EmptyView()
    }
  }

  private func status(chip: String, text: String) -> some View {
    HStack(alignment: .center, spacing: 10) {
      DotChip(chip)
      Text(text).font(.footnote).foregroundStyle(Swiss.muted).fixedSize(horizontal: false, vertical: true)
    }
    .padding(.top, Rhythm.tight)
  }

  @ViewBuilder
  private func articleSection(_ story: WrittenStory) -> some View {
    if story.short != nil, !expanded {
      // Short first: the quote, then (in stories written before briefs) the whole story on a tap.
      VStack(alignment: .leading, spacing: Rhythm.section) {
        if let quote = story.quote { PullQuote(quote: quote, outlet: story.sources.first { $0.number == quote.number }?.outlet) }
        if story.paragraphs.isEmpty {
          Text(credit(story))
            .font(.footnote)
            .foregroundStyle(Swiss.muted)
            .fixedSize(horizontal: false, vertical: true)
        } else {
        Button {
          withAnimation(.smooth(duration: 0.35)) { expanded = true }
        } label: {
          Label("Read the whole story · \(minutes(story)) min", systemImage: "chevron.down")
        }
        .buttonStyle(.swissSecondary)
        }
      }
      .padding(.top, Rhythm.section - Rhythm.beat)
    } else {
      VStack(alignment: .leading, spacing: Reading.paragraphGap) {
        if story.short != nil, let dek = story.dek {
          // Under the short version the dek opens the long one.
          CitedText(dek, font: .body.weight(.medium), color: Swiss.ink, lineSpacing: Reading.bodyLeading)
        }
        ForEach(Array(story.paragraphs.enumerated()), id: \.offset) { index, paragraph in
          ArticleBlock(text: paragraph)
          // The pulled quote sits after the second paragraph, where a reader starts to skim.
          if index == min(1, story.paragraphs.count - 1), let quote = story.quote {
            PullQuote(quote: quote, outlet: story.sources.first { $0.number == quote.number }?.outlet).padding(.vertical, Rhythm.tight)
          }
        }
        Text(credit(story))
          .font(.footnote)
          .foregroundStyle(Swiss.muted)
          .lineSpacing(2)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, Rhythm.tight)
      }
      .padding(.top, Rhythm.section - Rhythm.beat)
      .transition(.opacity)
    }
  }

  /// Reading time of the whole story, at 230 words a minute.
  private func minutes(_ story: WrittenStory) -> Int {
    let words = story.paragraphs.reduce(0) { $0 + $1.split(separator: " ").count }
    return max(1, Int((Double(words) / 230).rounded()))
  }

  private func credit(_ story: WrittenStory) -> String {
    let full = story.sources.filter(\.isFull).count
    var line = "Written by \(story.engine.label) from \(story.sources.count) \(story.sources.count == 1 ? "article" : "articles")"
    if full < story.sources.count { line += " (\(full) in full)" }
    line += "."
    if let note = story.note?.trimmingCharacters(in: .whitespaces), !note.isEmpty {
      line += " " + note + (note.hasSuffix(".") ? "" : ".")
    }
    return line
  }

  @ViewBuilder
  private func pointsSection(_ story: WrittenStory) -> some View {
    if !story.keyPoints.isEmpty {
      section("Key points") {
        ForEach(story.keyPoints, id: \.self) { point in
          HStack(alignment: .firstTextBaseline, spacing: 10) {
            BulletDot(color: Swiss.ink, textStyle: .body)
            CitedText(point, font: .body, color: Swiss.ink, lineSpacing: Reading.listLeading)
          }
        }
      }
    }
  }

  /// A feed's intro, when it says more than its headline.
  private func intro(_ item: ArticleItem) -> String? {
    let text = item.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
    guard text.count > 20, !item.title.localizedCaseInsensitiveContains(text), !text.localizedCaseInsensitiveContains(item.title) else { return nil }
    return text
  }

  /// The other outlets' headlines and intros from their feeds, each said once: sister sites
  /// (The Local's) carry the same headline and intro.
  private var otherFeeds: [ArticleItem] {
    var seen = Set([lead.map { Self.fingerprint($0) } ?? ""])
    return Array(StoryWriter.pickSources(cluster).filter { seen.insert(Self.fingerprint($0)).inserted }.prefix(4))
  }

  private static func fingerprint(_ item: ArticleItem) -> String {
    item.title.lowercased().filter(\.isLetter).prefix(60) + "|" + item.snippet.lowercased().filter(\.isLetter).prefix(60)
  }

  @ViewBuilder
  private var feedsSection: some View {
    let others = otherFeeds
    if !others.isEmpty {
      section("From the feeds") {
        ForEach(others, id: \.url) { item in
          VStack(alignment: .leading, spacing: Rhythm.tight) {
            Text(item.outlet).font(.footnote.weight(.medium)).foregroundStyle(Swiss.muted)
            Text(item.title)
              .font(Swiss.headline(20, relativeTo: .title3))
              .foregroundStyle(Swiss.ink)
              .fixedSize(horizontal: false, vertical: true)
            if let intro = intro(item) {
              Text(intro)
                .font(.subheadline)
                .foregroundStyle(Swiss.muted)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
        }
      }
      .transition(.opacity)
    }
  }

  @ViewBuilder
  private func timelineSection(_ story: WrittenStory) -> some View {
    if story.timeline.count > 1 {
      section("Timeline") {
        ForEach(story.timeline, id: \.self) { moment in
          VStack(alignment: .leading, spacing: 2) {
            if !moment.when.isEmpty {
              Text(moment.when).font(Swiss.smallFigure).foregroundStyle(Swiss.muted)
            }
            CitedText(moment.what, font: .subheadline, color: Swiss.ink, lineSpacing: 2)
          }
        }
      }
    }
  }

  @ViewBuilder
  private func disagreeSection(_ story: WrittenStory) -> some View {
    if !story.disagreements.isEmpty {
      section("Where they differ") {
        ForEach(story.disagreements, id: \.self) { line in
          HStack(alignment: .firstTextBaseline, spacing: 10) {
            BulletDot(color: Swiss.orange, textStyle: .body)
            CitedText(line, font: .body, color: Swiss.ink, lineSpacing: Reading.listLeading)
          }
        }
      }
    }
  }

  /// Every outlet's pictures, full size, swiped through.
  @ViewBuilder
  private var picturesSection: some View {
    let pictures = allPictures
    if pictures.count > 1 {
      VStack(alignment: .leading, spacing: Rhythm.beat) {
        Eyebrow("Pictures")
        ScrollView(.horizontal) {
          LazyHStack(alignment: .top, spacing: Rhythm.beat) {
            ForEach(pictures, id: \.picture) { entry in
              VStack(alignment: .leading, spacing: Rhythm.tight) {
                PlusPicture(url: entry.picture.url, aspect: 4 / 3, radius: 14)
                Text([entry.picture.caption, entry.outlet].compactMap { $0 }.joined(separator: " · "))
                  .font(.caption)
                  .foregroundStyle(Swiss.muted)
                  .lineLimit(3)
              }
              .frame(width: 300)
            }
          }
          .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, Swiss.pageInset)
        // Swiping through the pictures must not turn the page to the next story.
        .onScrollPhaseChange { _, phase in PagerLock.scrolling(phase != .idle) }
        .onDisappear { PagerLock.held = false }
        .padding(.horizontal, -Swiss.pageInset)
      }
      .padding(.top, Rhythm.section - Rhythm.beat)
    }
  }

  private struct OutletPicture: Hashable {
    var picture: ExtractedArticle.Picture
    var outlet: String
  }

  private var allPictures: [OutletPicture] {
    var seen = Set<String>()
    var out: [OutletPicture] = []
    for item in writer.sources {
      guard let article = writer.article(for: item) else { continue }
      let lead = article.leadPicture.map { ExtractedArticle.Picture(url: $0, caption: nil) }
      for picture in ([lead].compactMap { $0 } + article.pictures) where seen.insert(picture.url).inserted {
        out.append(OutletPicture(picture: picture, outlet: item.outlet))
      }
    }
    return Array(out.prefix(16))
  }

  private var sourcesSection: some View {
    section("Sources") {
      ForEach(Array(writer.sources.enumerated()), id: \.element.url) { index, item in
        Button {
          reading = ReaderItem(item: item)
        } label: {
          HStack(alignment: .top, spacing: 12) {
            Text("\(index + 1)")
              .font(Swiss.smallFigure)
              .frame(minWidth: 24, minHeight: 24)
              .background(Swiss.quietFill, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
              Text(item.outlet).font(.footnote.weight(.medium)).foregroundStyle(Swiss.muted)
              Text(item.title)
                .font(Swiss.headline(20, relativeTo: .headline))
                .foregroundStyle(Swiss.ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
              Text(sourceState(item)).font(.caption).foregroundStyle(Swiss.muted)
            }
            Spacer(minLength: 0)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    }
  }

  private func sourceState(_ item: ArticleItem) -> String {
    if let article = writer.article(for: item) {
      if article.isFull { return "\(article.wordCount.formatted()) words · read in full" }
      return article.isPaywalled ? "Subscribers only · sign in to read it" : "Only a part of the page could be read"
    }
    if writer.failures.contains(item.url) { return "The page couldn't be read · headline and extract only" }
    return writer.isWorking ? "Reading…" : "Headline and extract only"
  }

  private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: Rhythm.row) {
      Eyebrow(title)
      content()
    }
    .padding(.top, Rhythm.section - Rhythm.beat)
  }

  private func source(_ number: Int) -> ArticleItem? {
    writer.sources.indices.contains(number - 1) ? writer.sources[number - 1] : nil
  }

  private func number(of item: ArticleItem) -> Int { (writer.sources.firstIndex { $0.url == item.url } ?? 0) + 1 }
}

private struct ReaderItem: Identifiable {
  let item: ArticleItem
  var id: String { item.url }
}

/// Long-form reading: the measure, leading and paragraph spacing of the written story and the
/// source reader. Body text at 17 pt reads best with ~1.45 leading and paragraphs a line apart.
enum Reading {
  /// About 70 characters a line at body size: the column on iPad; a phone is narrower anyway.
  static let measure: CGFloat = 640
  static let bodyLeading: CGFloat = 5
  static let listLeading: CGFloat = 4
  static let paragraphGap: CGFloat = 20
}

/// The ingress (the dek under a headline): larger than the body and medium, in ink, set close,
/// so it reads as the way into the story and not as a caption.
struct Ingress: View {
  let text: String
  static let font: Font = .title3.weight(.medium)
  static let leading: CGFloat = 5

  var body: some View {
    Text(text)
      .font(Self.font)
      .tracking(-0.2)
      .lineSpacing(Self.leading)
      .foregroundStyle(Swiss.ink)
      .fixedSize(horizontal: false, vertical: true)
  }
}

/// Text with its citations ("[2][3]") as small raised numbers ("2,3") that open the source,
/// set close to the word they follow.
struct CitedText: View {
  let text: String
  var font: Font = .body
  var color: Color = Swiss.ink
  var lineSpacing: CGFloat = 3

  init(_ text: String, font: Font = .body, color: Color = Swiss.ink, lineSpacing: CGFloat = 3) {
    self.text = text
    self.font = font
    self.color = color
    self.lineSpacing = lineSpacing
  }

  var body: some View {
    Text(Self.attributed(text, color: color))
      .font(font)
      .foregroundStyle(color)
      .lineSpacing(lineSpacing)
      .fixedSize(horizontal: false, vertical: true)
      .tint(Swiss.muted)
  }

  /// The text without its citations, for places that show no numbers (the ingress, a headline).
  static func plain(_ text: String) -> String {
    text.replacing(/\s*\[\d+\]/, with: "")
  }

  static func attributed(_ text: String, color: Color) -> AttributedString {
    var out = AttributedString()
    var rest = Substring(text)
    // A run of citations, "[1][3]" or "[1] [3]", becomes one raised "1,3", each number its own link.
    while let match = rest.firstMatch(of: /(?:\s*\[\d+\])+/) {
      out += AttributedString(String(rest[..<match.range.lowerBound]))
      let numbers = String(rest[match.range]).matches(of: /\d+/).map { String($0.output) }
      for (index, number) in numbers.enumerated() {
        if index > 0 { out += Self.raised(",", link: nil) }
        out += Self.raised(number, link: URL(string: "plus-cite://\(number)"))
      }
      rest = rest[match.range.upperBound...]
    }
    out += AttributedString(String(rest))
    return out
  }

  private static func raised(_ text: String, link: URL?) -> AttributedString {
    var marker = AttributedString(text)
    marker.font = .caption2.monospacedDigit()
    marker.baselineOffset = 6
    marker.foregroundColor = Swiss.muted
    marker.link = link
    return marker
  }
}

extension String {
  var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// One block of a long article, set by what it is so a reader can scan: a subhead ("## …") in
/// the news serif, a quotation ("> …", or a paragraph that is mostly quoted words) inset behind
/// an ink rule, anything else as body text.
struct ArticleBlock: View {
  let text: String

  enum Kind: Equatable { case body, subhead, quote }

  static func kind(_ text: String) -> Kind {
    if text.hasPrefix("## ") { return .subhead }
    if text.hasPrefix("> ") { return .quote }
    let plain = CitedText.plain(text)
    guard plain.count >= 30 else { return .body }
    let quoted = plain.matches(of: /[“"]([^”"]{8,})[”"]/).reduce(0) { $0 + $1.output.1.count }
    return Double(quoted) >= 0.55 * Double(plain.count) ? .quote : .body
  }

  var body: some View {
    switch Self.kind(text) {
    case .subhead:
      Text(String(text.dropFirst(3)))
        .font(Swiss.headline(22, relativeTo: .title3))
        .foregroundStyle(Swiss.ink)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, Rhythm.beat)
        .accessibilityAddTraits(.isHeader)
    case .quote:
      HStack(alignment: .top, spacing: 14) {
        Capsule().fill(Swiss.ink).frame(width: 2)
        CitedText(text.hasPrefix("> ") ? String(text.dropFirst(2)) : text,
                  font: .body.italic(), color: Swiss.ink, lineSpacing: Reading.bodyLeading)
      }
      .fixedSize(horizontal: false, vertical: true)
    case .body:
      CitedText(text, font: .body, color: Swiss.ink, lineSpacing: Reading.bodyLeading)
    }
  }
}

/// The story's most telling quote, pulled out large in the news serif with who said it.
struct PullQuote: View {
  let quote: WrittenStory.Quote
  /// The article's outlet, named when the model didn't say who spoke.
  var outlet: String?

  var body: some View {
    VStack(alignment: .leading, spacing: Rhythm.tight) {
      Text("\u{201C}")
        .font(Swiss.headline(56, relativeTo: .largeTitle))
        .foregroundStyle(Swiss.muted)
        .frame(height: 30, alignment: .top)
        .accessibilityHidden(true)
      Text(quote.text)
        .font(Swiss.headline(26, relativeTo: .title2))
        .foregroundStyle(Swiss.ink)
        .lineSpacing(2)
        .fixedSize(horizontal: false, vertical: true)
      if let credit = quote.speaker ?? outlet.map({ "Quoted by \($0)" }) {
        CitedText(credit + (quote.number.map { " [\($0)]" } ?? ""), font: .footnote.weight(.medium), color: Swiss.muted)
          .padding(.top, 2)
      }
    }
    .accessibilityElement(children: .combine)
  }
}

/// Set while a sideways strip inside a story (the pictures) is being scrolled, so the story
/// pager doesn't take the same swipe as a turn to the next story.
enum PagerLock {
  nonisolated(unsafe) static var held = false
  nonisolated(unsafe) private static var release: Task<Void, Never>?

  /// Held at once; let go a moment after the strip stops, so the pager's drag, which ends
  /// after the strip settles, still sees it.
  static func scrolling(_ isScrolling: Bool) {
    release?.cancel()
    if isScrolling {
      held = true
    } else {
      release = Task {
        try? await Task.sleep(for: .milliseconds(600))
        if !Task.isCancelled { held = false }
      }
    }
  }
}

/// The steps, floating at the foot of the page: one fixed-height card with the three steps
/// and the line being worked on; a tap opens every step above it, over the page.
struct WorkCard: View {
  let writer: StoryWriter
  @State private var open = false
  @State private var stepsHeight: CGFloat = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if open {
        // As tall as the steps, up to 340 pt; then they scroll.
        ScrollView {
          WorkSteps(writer: writer, framed: false)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { stepsHeight = $0 }
        }
        .frame(height: min(max(stepsHeight, 1), 340))
        .scrollBounceBehavior(.basedOnSize)
        .transition(.opacity)
      }
      Button { open.toggle() } label: {
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 14) {
            ForEach(Array(stages.enumerated()), id: \.offset) { _, stage in
              HStack(spacing: 6) {
                WorkSteps.Indicator(state: stage.state)
                Text(stage.title)
                  .font(.footnote.weight(stage.state == .running ? .medium : .regular))
                  .foregroundStyle(stage.state == .waiting ? Swiss.muted : Swiss.ink)
                  .monospacedDigit()
                  .contentTransition(.numericText())
              }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.up")
              .font(.caption.weight(.medium))
              .foregroundStyle(Swiss.muted)
              .rotationEffect(.degrees(open ? 180 : 0))
          }
          .lineLimit(1)
          Text(detail)
            .font(.footnote)
            .foregroundStyle(Swiss.muted)
            .lineLimit(2, reservesSpace: true)
            .truncationMode(.head)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Swapped, not crossfaded: two lines of text over each other can't be read.
            .contentTransition(.identity)
        }
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(open ? "Hide the steps" : "Show every step")
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .glassEffect(.regular.tint(Swiss.canvas.opacity(0.75)), in: .rect(cornerRadius: 22))
    .animation(.smooth(duration: 0.3), value: open)
  }

  private struct Stage { var title: String; var state: WorkSteps.State }

  private var reading: Bool { if case .reading = writer.phase { true } else { false } }
  private var engine: WrittenStory.Engine? { if case .writing(let engine) = writer.phase { engine } else { nil } }
  private var full: [Int] {
    writer.sources.indices.filter { writer.article(for: writer.sources[$0])?.isFull == true }.map { $0 + 1 }
  }
  private var words: Int { WorkSteps.words(writer.story) }
  private var writing: Bool { engine != nil }
  private var done: Bool { !writer.isWorking && writer.story != nil }

  private var stages: [Stage] {
    if done {
      let full = writer.story?.sources.filter(\.isFull).count ?? full.count
      return [Stage(title: "Read \(full)/\(writer.sources.count)", state: .done), Stage(title: "\(words) words", state: .done)]
    }
    let read = reading ? "Reading \(writer.sources.filter { writer.article(for: $0) != nil || writer.failures.contains($0.url) }.count)/\(writer.sources.count)" : "Read \(full.count)/\(writer.sources.count)"
    var stages = [Stage(title: read, state: reading ? .running : .done)]
    if engine == .cloud || writer.handedOver {
      stages.append(Stage(title: "Cloud", state: writer.handedOver ? .skipped : .running))
    }
    stages.append(Stage(title: writing && words > 0 ? "\(words) words" : "Write", state: writing ? .running : .waiting))
    return stages
  }

  /// The line being worked on: the article being read, or the brief's newest words.
  private var detail: String {
    if done, let story = writer.story {
      let count = "\(story.sources.count) \(story.sources.count == 1 ? "article" : "articles")"
      let engine = story.engine == .cloud ? "Private Cloud Compute" : "Apple Intelligence on this iPhone"
      if let seconds = writer.tookSeconds {
        return "Written by \(engine) from \(count) in \(Int(seconds.rounded())) s."
      }
      return "Written ahead by \(engine) from \(count), \(story.createdAt.shortAgo) ago."
    }
    if reading {
      let next = writer.sources.first { writer.article(for: $0) == nil && !writer.failures.contains($0.url) }
      return next.map { "\($0.outlet): \($0.title)" } ?? "Reading every outlet's article."
    }
    if let story = writer.story, let text = [story.keyPoints.last, story.paragraphs.last, story.short, story.headline].compactMap({ $0 }).first(where: { !$0.isEmpty }) {
      return CitedText.plain(text)
    }
    if engine == .cloud, !writer.handedOver { return "Private Cloud Compute is reading the articles." }
    return "Reading the articles' openings."
  }
}

/// The writer at work, step by step: each article read (with its length, or why only its
/// headline), Private Cloud Compute asked, then the brief with its words so far.
struct WorkSteps: View {
  let writer: StoryWriter
  var framed = true

  enum State { case waiting, running, done, skipped }

  var body: some View {
    VStack(alignment: .leading, spacing: Rhythm.beat) {
      step(reading ? .running : .done, reading ? "Reading \(writer.sources.count) \(plural("article", writer.sources.count))" : "Read \(readCount) of \(writer.sources.count) in full") {
        ForEach(Array(writer.sources.enumerated()), id: \.offset) { index, item in
          sourceLine(index + 1, item)
        }
      }
      if case .writing(let engine) = writer.phase {
        if engine == .cloud || writer.handedOver {
          step(writer.handedOver ? .skipped : .running,
               writer.handedOver ? "Private Cloud Compute declined: writing on this iPhone" : "Private Cloud Compute is reading every article whole") { EmptyView() }
        }
        writingStep
      }
    }
    .padding(framed ? 18 : 4)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(framed ? Swiss.quietFill : .clear, in: .rect(cornerRadius: 18))
    .animation(.smooth(duration: 0.25), value: writer.phase)
  }

  @ViewBuilder
  private var writingStep: some View {
    let words = Self.words(writer.story)
    step(.running, words > 0 ? "Writing the brief · \(words) words" : "Writing the brief from each article's opening") { EmptyView() }
  }

  private var reading: Bool { if case .reading = writer.phase { true } else { false } }

  /// Words written so far: the short version, key points and, in older stories, the article.
  static func words(_ story: WrittenStory?) -> Int {
    guard let story else { return 0 }
    return ([story.short ?? ""] + story.keyPoints + story.paragraphs).reduce(0) { $0 + $1.split(separator: " ").count }
  }

  private var readCount: Int { writer.sources.indices.filter { isFull($0 + 1) }.count }

  private func isFull(_ number: Int) -> Bool {
    writer.article(for: writer.sources[number - 1])?.isFull == true
  }

  private func plural(_ word: String, _ count: Int) -> String { count == 1 ? word : word + "s" }

  private func sourceLine(_ number: Int, _ item: ArticleItem) -> some View {
    let article = writer.article(for: item)
    let failed = writer.failures.contains(item.url)
    let detail: String = if let article, article.isFull {
      "\(article.wordCount.formatted()) words"
    } else if article != nil || failed {
      "headline only"
    } else {
      "reading…"
    }
    return HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text("\(number)").font(.caption2.monospacedDigit()).foregroundStyle(Swiss.muted).frame(minWidth: 14, alignment: .trailing)
      Text(item.outlet).font(.footnote.weight(.medium)).foregroundStyle(article?.isFull == true ? Swiss.ink : Swiss.muted)
      Text(detail).font(.footnote).foregroundStyle(Swiss.muted)
    }
    .lineLimit(1)
  }

  private func step<Content: View>(_ state: State, _ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: Rhythm.tight) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Self.indicator(state).frame(width: 14)
        Text(title).font(.subheadline.weight(.medium)).foregroundStyle(state == .waiting ? Swiss.muted : Swiss.ink)
          .contentTransition(.numericText())
      }
      content()
    }
  }

  struct Indicator: View {
    let state: State
    var body: some View { WorkSteps.indicator(state) }
  }

  @ViewBuilder
  static func indicator(_ state: State) -> some View {
    switch state {
    case .done: Image(systemName: "checkmark").font(.caption.weight(.medium)).foregroundStyle(Swiss.ink)
    case .skipped: Image(systemName: "arrow.turn.down.right").font(.caption).foregroundStyle(Swiss.muted)
    case .waiting: Circle().stroke(Swiss.muted, lineWidth: 1).frame(width: 7, height: 7)
    case .running: Circle().fill(Swiss.ink).frame(width: 7, height: 7).modifier(Pulse())
    }
  }
}

/// A slow breathing dot for the step that's running.
private struct Pulse: ViewModifier {
  @State private var dim = false
  func body(content: Content) -> some View {
    content
      .opacity(dim ? 0.25 : 1)
      .onAppear { withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { dim = true } }
  }
}
