import SwiftUI

/// newnew+'s story page, in place of `StoryDetailView`: the story written as one article from
/// every outlet's full text, with numbered citations, then key points, a timeline, where the
/// outlets differ, the pictures, and each source in full.
struct PlusStoryView: View {
  let cluster: StoryCluster
  @Environment(FeedSyncPipeline.self) var pipeline
  @State private var writer = StoryWriter()
  /// The source open in the reader.
  @State private var reading: ReaderItem?

  private var lead: ArticleItem? { cluster.lead }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Rhythm.beat) {
        leadSection
        statusSection
        if let story = writer.story {
          articleSection(story)
          pointsSection(story)
          timelineSection(story)
          disagreeSection(story)
        }
        picturesSection
        sourcesSection
      }
      .padding(.horizontal, Swiss.pageInset)
      .padding(.bottom, 32)
    }
    .swissCanvas()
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
            Task { await writer.run(cluster, rewrite: true) }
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
    .task(id: cluster.id) { await writer.run(cluster) }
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
        Text(NewsTop.age(cluster.updatedAt)).font(Swiss.smallFigure)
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
        if let dek = writer.story?.dek {
          CitedText(dek, font: .title3, color: Swiss.muted)
        }
      }
    }
  }

  @ViewBuilder
  private var statusSection: some View {
    switch writer.phase {
    case .reading(let done, let total):
      status(chip: "READING \(done)/\(total)", text: "Reading every outlet's article in full.")
    case .writing(let engine):
      status(chip: "WRITING", text: "\(engine.label) is writing the story from \(writer.sources.count) \(writer.sources.count == 1 ? "article" : "articles").")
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

  private func articleSection(_ story: WrittenStory) -> some View {
    VStack(alignment: .leading, spacing: Rhythm.row) {
      ForEach(Array(story.paragraphs.enumerated()), id: \.offset) { _, paragraph in
        CitedText(paragraph, font: .body, color: Swiss.ink)
      }
      Text(credit(story))
        .font(.footnote)
        .foregroundStyle(Swiss.muted)
    }
    .padding(.top, Rhythm.section - Rhythm.beat)
  }

  private func credit(_ story: WrittenStory) -> String {
    let full = story.sources.filter(\.isFull).count
    var line = "Written by \(story.engine.label) from \(story.sources.count) \(story.sources.count == 1 ? "article" : "articles")"
    if full < story.sources.count { line += " (\(full) in full)" }
    if let note = story.note { line += ". \(note)" }
    return line + "."
  }

  @ViewBuilder
  private func pointsSection(_ story: WrittenStory) -> some View {
    if !story.keyPoints.isEmpty {
      section("Key points") {
        ForEach(story.keyPoints, id: \.self) { point in
          HStack(alignment: .firstTextBaseline, spacing: 10) {
            BulletDot(color: Swiss.ink, textStyle: .body)
            CitedText(point, font: .body, color: Swiss.ink)
          }
        }
      }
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
            CitedText(moment.what, font: .subheadline, color: Swiss.ink)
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
            CitedText(line, font: .body, color: Swiss.ink)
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

/// Text with its citations ("[2][3]") as small numbers that open the source.
struct CitedText: View {
  let text: String
  var font: Font = .body
  var color: Color = Swiss.ink

  init(_ text: String, font: Font = .body, color: Color = Swiss.ink) {
    self.text = text
    self.font = font
    self.color = color
  }

  var body: some View {
    Text(Self.attributed(text, color: color))
      .font(font)
      .foregroundStyle(color)
      .lineSpacing(3)
      .fixedSize(horizontal: false, vertical: true)
      .tint(Swiss.muted)
  }

  static func attributed(_ text: String, color: Color) -> AttributedString {
    var out = AttributedString()
    var rest = Substring(text)
    while let match = rest.firstMatch(of: /\s?\[(\d+)\]/) {
      out += AttributedString(String(rest[..<match.range.lowerBound]))
      let number = String(match.output.1)
      var marker = AttributedString("\u{2009}\(number)")
      marker.font = .caption2.monospaced()
      marker.baselineOffset = 6
      marker.foregroundColor = Swiss.muted
      marker.link = URL(string: "plus-cite://\(number)")
      out += marker
      rest = rest[match.range.upperBound...]
    }
    out += AttributedString(String(rest))
    return out
  }
}

extension String {
  var nilIfEmpty: String? { isEmpty ? nil : self }
}
