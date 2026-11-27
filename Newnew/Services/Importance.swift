import CryptoKit
import Foundation
import SwiftData

/// The server's list of the day's stories across every outlet in the catalog (importance.json,
/// from github-scraper/scripts/importance.mjs): each story's rare words, fingerprints of its
/// links, how many outlets and general news desks cover it, and how high it sits on their front
/// pages. No headlines.
nonisolated struct ImportanceList: Codable, Sendable {
  var generatedAt: Date
  var stories: [Story]

  struct Story: Codable, Sendable, Hashable {
    var keywords: [String]
    var links: [String]
    var outlets: Int
    var general: Int
    var front: Double
    var newest: Date
  }
}

/// What ranks a story beyond the reader's own articles (`FeedSections.importance`):
///
/// 1. Front pages: where the chosen outlets' editors put it (their top-stories feeds, and feeds
///    in the editors' order).
/// 2. The server's list: how widely every outlet in the catalog covers it, so a reader with a few
///    outlets still sees what's big.
/// 3. Apple Intelligence's rating, 1–5, of the top 20 news stories after a sync, written on this
///    iPhone (optional: Settings › Ranking, `ranksWithAI`).
///
/// Kept in Application Support between launches.
@MainActor @Observable final class ImportanceSignals {
  static let shared = ImportanceSignals()

  /// Published by the scraper's GitHub Action every 30 minutes, with status.json.
  static let listURL = URL(string: ProcessInfo.processInfo.environment["NEWNEW_IMPORTANCE_URL"] ?? "https://bleed.github.io/newnew/importance.json")!
  static let aiKey = "rankWithAI"
  /// On unless switched off (only where Apple Intelligence runs).
  static var ranksWithAI: Bool { UserDefaults.standard.object(forKey: aiKey) as? Bool ?? true }
  /// How many news stories Apple Intelligence rates after a sync.
  static let rated = 20

  struct Rating: Codable, Sendable {
    var score: Int
    /// The story's outlets when rated.
    var outlets: Int
    var at: Date
  }

  /// The last time Apple Intelligence rated: when, how many stories it was asked about, and how
  /// many it rated. Shown under the switch in Settings.
  struct Run: Codable, Sendable {
    var at: Date
    var asked: Int
    var rated: Int
  }

  private struct Stored: Codable {
    var fronts: [String: [String: Double]]
    var list: ImportanceList?
    var ratings: [String: Rating]
    var lastRun: Run?
  }

  /// Outlet → link → how high it sits on that outlet's front page (0–1).
  private(set) var fronts: [String: [String: Double]] = [:]
  private(set) var list: ImportanceList?
  /// Story id → Apple Intelligence's rating.
  private(set) var ratings: [String: Rating] = [:]
  /// Apple Intelligence is rating stories now.
  private(set) var isRating = false
  private(set) var lastRun: Run?
  /// Bumped when ranking with Apple Intelligence is switched, so the feed re-ranks.
  private var switched = 0

  /// Ranking with Apple Intelligence was switched on or off (Settings › Ranking).
  func setRanksWithAI(_ on: Bool, context: ModelContext) {
    UserDefaults.standard.set(on, forKey: Self.aiKey)
    switched += 1
    if on { Task { await rateTopStories(in: context) } }
  }

  @ObservationIgnored private var storyByLink: [String: Int] = [:]
  @ObservationIgnored private var fingerprints: [String: String] = [:]
  @ObservationIgnored private var matches: [UUID: (articles: Int, story: Int?, strength: Int)] = [:]
  /// Server story → the one story here it boosts: the one sharing most of its links (then most
  /// outlets). Several stories here can match one there (the phone kept Nvidia's pieces apart);
  /// only one may climb on it.
  @ObservationIgnored private var owners: [Int: UUID] = [:]
  @ObservationIgnored private var general: (catalog: Int, outlets: Set<String>) = (-1, [])

  private static var fileURL: URL {
    URL.applicationSupportDirectory.appending(path: "importance.json")
  }

  init() {
    if let data = try? Data(contentsOf: Self.fileURL), let stored = try? Self.decoder.decode(Stored.self, from: data) {
      fronts = stored.fronts
      list = stored.list
      ratings = stored.ratings
      lastRun = stored.lastRun
      reindex()
    }
  }

  // MARK: Reading the signals

  /// A general news desk (the BBC, NPR…), not the specialist press or an own feed.
  func isGeneral(_ outlet: String) -> Bool {
    let catalog = OutletStore.shared.catalog
    if general.catalog != catalog.count { general = (catalog.count, Set(catalog.filter(\.isGeneral).map(\.outlet))) }
    return general.outlets.contains(outlet)
  }

  /// Each outlet's best place on its front page, summed: 3 outlets leading with it make 3.
  func front(for cluster: StoryCluster) -> Double {
    var best: [String: Double] = [:]
    for article in cluster.articles {
      if let weight = fronts[article.outlet]?[article.url] { best[article.outlet] = max(best[article.outlet] ?? 0, weight) }
    }
    return best.values.reduce(0, +)
  }

  /// Works out which story here each server story boosts, before the stories are ranked.
  func prepare(_ clusters: [StoryCluster]) {
    guard list != nil else { return }
    var best: [Int: (UUID, Int)] = [:]
    for cluster in clusters {
      let match = self.match(cluster)
      guard let story = match.story else { continue }
      if match.strength > best[story]?.1 ?? -1 { best[story] = (cluster.id, match.strength) }
    }
    owners = best.mapValues(\.0)
  }

  /// The server's story this one is, when it's the story here that server story boosts
  /// (`prepare`).
  func wide(for cluster: StoryCluster) -> ImportanceList.Story? {
    guard let list, let story = match(cluster).story, owners[story] == cluster.id else { return nil }
    return list.stories[story]
  }

  /// The server's story this one is: two of its links in common, or one and two of its words;
  /// else (links differ between the server and the phone now and then) three of its six rarest
  /// words, from the same day. Worked out once per story and number of articles.
  private func match(_ cluster: StoryCluster) -> (story: Int?, strength: Int) {
    guard let list, !list.stories.isEmpty else { return (nil, 0) }
    let articles = cluster.articles
    if let known = matches[cluster.id], known.articles == articles.count { return (known.story, known.strength) }
    var hits: [Int: Int] = [:]
    for article in articles { if let story = storyByLink[fingerprint(article.url)] { hits[story, default: 0] += 1 } }
    let words = Set(articles.flatMap { Self.words("\($0.title) \($0.snippet)") })
    func shared(_ story: ImportanceList.Story) -> Int { story.keywords.prefix(6).filter(words.contains).count }
    var found: Int?
    var strength = 0
    let outlets = Set(articles.map(\.outlet)).count
    if let (story, count) = hits.max(by: { $0.value < $1.value }), count >= 2 || shared(list.stories[story]) >= 2 {
      found = story
      strength = count * 100 + outlets
    } else {
      let day: TimeInterval = 36 * 3600
      found = list.stories.indices
        .filter { abs(list.stories[$0].newest.timeIntervalSince(cluster.updatedAt)) < day }
        .map { ($0, shared(list.stories[$0])) }
        .filter { $0.1 >= 3 }
        .max { $0.1 < $1.1 }?.0
      strength = outlets
    }
    matches[cluster.id] = (articles.count, found, strength)
    return (found, strength)
  }

  /// How many of the stories now shown Apple Intelligence has rated.
  var ratedNow: Int { ratings.count }

  /// Apple Intelligence's rating, when ranking with it is on.
  func rating(for cluster: StoryCluster) -> Int? {
    _ = switched
    guard Self.ranksWithAI else { return nil }
    return ratings[cluster.id.uuidString]?.score
  }

  // MARK: Refreshing

  /// The chosen outlets' front pages and the server's list, alongside a sync.
  func refresh() async {
    async let weights = FeedFetcher.frontWeights(OutletStore.shared.chosenFronts)
    async let server = Self.download()
    let (newFronts, newList) = await (weights, server)
    // A front page that didn't answer keeps what it said last time.
    fronts = fronts.filter { OutletStore.shared.reads($0.key) }.merging(newFronts.filter { !$0.value.isEmpty }) { $1 }
    if let newList { list = newList }
    reindex()
    save()
  }

  private static func download() async -> ImportanceList? {
    var request = URLRequest(url: listURL)
    request.setValue(FeedFetcher.userAgent, forHTTPHeaderField: "User-Agent")
    guard let (data, response) = try? await FeedFetcher.session.data(for: request),
      (response as? HTTPURLResponse)?.statusCode ?? 200 < 400
    else { return nil }
    return try? decoder.decode(ImportanceList.self, from: data)
  }

  /// Apple Intelligence rates today's top 20 news stories, after a sync with the app open, one
  /// short call each (`IntelligenceService.importance`).
  func rateTopStories(in context: ModelContext) async {
    guard Self.ranksWithAI, !isRating else { return }
    IntelligenceService.refreshAvailability()
    guard IntelligenceService.isAvailable else { return }
    isRating = true
    defer { isRating = false }
    let now = Date.now
    let window: TimeInterval = 36 * 3600
    let clusters = ((try? context.fetch(FetchDescriptor<StoryCluster>())) ?? []).filter {
      now.timeIntervalSince($0.updatedAt) < window && !$0.isMuted && !$0.leadIsChart && $0.storedPillar.isHardNews
    }
    prepare(clusters)
    // Today's top news stories by coverage, each as one line from an outlet that allows AI use.
    let candidates = clusters
      .map { ($0, Set($0.articles.map(\.outlet)).count) }
      .filter { FeedSections.isWidelyCovered($0.0, outlets: $0.1) }
      .map { ($0.0, $0.1, FeedSections.importance($0.0, outlets: $0.1, now: now, sinksRead: false, ai: false)) }
      .sorted { $0.2 > $1.2 }
      .compactMap { cluster, outlets, _ -> (StoryCluster, Int, String)? in
        guard let lead = cluster.sortedArticles.first(where: { OutletRules.allowsAI($0.outlet) && !$0.isMedia }) else { return nil }
        let snippet = FeedFetcher.truncate(IntelligenceService.cleanHTML(lead.snippet), 90)
        return (cluster, outlets, snippet.isEmpty ? lead.title : "\(lead.title). \(snippet)")
      }
      .prefix(Self.rated)
    var rated: [String: Rating] = [:]
    var asked = 0
    for (cluster, outlets, line) in candidates {
      // Rated in the last 3 hours, and coverage hasn't grown by half since: kept.
      if let known = ratings[cluster.id.uuidString], now.timeIntervalSince(known.at) < 3 * 3600,
        Double(outlets) < Double(known.outlets) * 1.5 { continue }
      asked += 1
      if let score = await IntelligenceService.importance(of: line) {
        rated[cluster.id.uuidString] = Rating(score: score, outlets: outlets, at: .now)
      }
    }
    if asked > 0 { lastRun = Run(at: .now, asked: asked, rated: rated.count) }
    // A story out of today's top 20 keeps its rating a day.
    let ids = Set(clusters.map(\.id.uuidString))
    ratings = ratings.filter { ids.contains($0.key) && now.timeIntervalSince($0.value.at) < 24 * 3600 }.merging(rated) { $1 }
    save()
  }

  // MARK: Helpers

  private func reindex() {
    storyByLink = [:]
    for (index, story) in (list?.stories ?? []).enumerated() {
      for link in story.links where storyByLink[link] == nil { storyByLink[link] = index }
    }
    matches = [:]
    owners = [:]
  }

  private func save() {
    let stored = Stored(fronts: fronts, list: list, ratings: ratings, lastRun: lastRun)
    guard let data = try? Self.encoder.encode(stored) else { return }
    try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
    try? data.write(to: Self.fileURL, options: .atomic)
  }

  /// A link's fingerprint as the server writes it: SHA-256's first 12 hex digits.
  private func fingerprint(_ url: String) -> String {
    if let known = fingerprints[url] { return known }
    let hex = SHA256.hash(data: Data(url.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    fingerprints[url] = hex
    return hex
  }

  /// Words as the server splits them: lower case, letters and digits.
  nonisolated static func words(_ text: String) -> [String] {
    text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 4 }
  }

  /// Dates as JavaScript writes them ("2026-11-27T10:04:05.123Z").
  private static let decoder: JSONDecoder = {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .custom { decoder in
      let text = try decoder.singleValueContainer().decode(String.self)
      let formatter = ISO8601DateFormatter()
      formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      if let date = formatter.date(from: text) { return date }
      formatter.formatOptions = [.withInternetDateTime]
      if let date = formatter.date(from: text) { return date }
      throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a date: \(text)"))
    }
    return decoder
  }()

  private static let encoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .custom { date, encoder in
      let formatter = ISO8601DateFormatter()
      formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      var container = encoder.singleValueContainer()
      try container.encode(formatter.string(from: date))
    }
    return encoder
  }()
}
