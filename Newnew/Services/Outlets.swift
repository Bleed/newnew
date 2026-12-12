import Foundation

/// One outlet the reader can choose, from the scraper's `outlets.json` (a copy ships in the app
/// for a first launch offline).
nonisolated struct OutletInfo: Codable, Hashable, Identifiable, Sendable {
  var outlet: String
  var categories: [String]
  var kinds: [String]
  /// The outlet's feeds, which each iPhone reads itself (`FeedFetcher`).
  var feeds: [FeedSource]?
  /// The outlet's front page (its editors' top stories), read only for where stories sit on it
  /// (`ImportanceSignals`), never for articles.
  var front: [String]?
  var id: String { outlet }

  /// A general news desk (the BBC, NPR, CBC…) rather than the specialist press (CNBC, STAT,
  /// ESPN): it has a world, politics, US or local feed. A story general desks cover ranks higher.
  var isGeneral: Bool { categories.contains { ["World", "Politics", "US", "Local"].contains($0) } }

  /// A podcast and nothing else: listed under its category's podcasts, off until chosen
  /// (podcast feeds are large).
  var isPodcast: Bool { kinds == ["podcast"] }

  /// Where it's listed when choosing: its first category's pillar (podcasts too, under the
  /// pillar's podcasts), or Video for outlets that only have videos.
  var group: OutletGroup {
    let category = categories.first(where: { $0 != "Data" }) ?? categories.first
    // Listed with its news when it has any (BBC News has videos too).
    if kinds.contains("article") || kinds.contains("chart") || isPodcast { return .pillar(Pillar(category: category)) }
    if kinds.contains("video") { return .video }
    return .pillar(Pillar(category: category))
  }
}

/// One feed of an outlet: its address, its category and its kind (nil: articles; "video",
/// "podcast", "chart").
nonisolated struct FeedSource: Codable, Hashable, Sendable {
  var url: String
  var category: String?
  var kind: String?
  /// Local-news feeds: the outlet's country.
  var country: String?
  /// The feed lists stories in its editors' order, like a front page (CNBC's top news, ESPN).
  var front: Bool?
}

nonisolated enum OutletGroup: Hashable, Identifiable, Sendable {
  case pillar(Pillar)
  case video

  var id: String { title }
  var title: String {
    switch self {
    case .pillar(let pillar): pillar.title
    case .video: "Video"
    }
  }

  static let all: [OutletGroup] = Pillar.allCases.map { .pillar($0) } + [.video]
}

/// A feed the reader added: read on this iPhone only, never by the scraper.
nonisolated struct CustomFeed: Codable, Hashable, Identifiable, Sendable {
  var url: String
  var title: String
  /// Named by the reader: never renamed after its site.
  var named: Bool?
  var id: String { url }
}

/// YouTube channels suggested in each group of the outlet picker, read like the reader's own
/// feeds (on the iPhone). Active channels with few Shorts, checked 2026-10-29. A channel that
/// shares an outlet's name is "· YouTube", so its videos stay apart from the outlet's articles.
nonisolated enum YouTubeSuggestions {
  static func feed(_ title: String, _ id: String) -> CustomFeed {
    CustomFeed(url: "https://www.youtube.com/feeds/videos.xml?channel_id=\(id)", title: title)
  }

  static func channels(in group: OutletGroup) -> [CustomFeed] {
    switch group {
    case .pillar(.briefing):
      [feed("Vox", "UCLXo7UDZvByw2ixzpQCufnA"), feed("TLDR News Global", "UC-uhvujip5deVcEtLxnW8qg"),
       feed("Kurzgesagt", "UCsXVk37bltHxD1rDPwtNM8Q"), feed("Wendover Productions", "UC9RM-iSvTu1uPJb8X5yp3EQ")]
    case .pillar(.tech):
      [feed("Marques Brownlee", "UCBJycsmduvYEL83R_U4JriQ"), feed("Linus Tech Tips", "UCXuqSBlHAE6Xw-yeJA0Tunw"),
       feed("Dave2D", "UCVYamHliCI9rw1tHR1xbkfw"), feed("Mrwhosetheboss", "UCMiJRAwDNSNzuYeN2uWa0pA")]
    case .pillar(.fashion):
      [feed("Vogue · YouTube", "UCRXiA3h1no_PFkb1JCP0yMA"), feed("Highsnobiety · YouTube", "UCNe161YMUykW264kFe5PWxA")]
    case .pillar(.entertainment):
      [feed("Vanity Fair", "UCIsbLox_y9dCIMLd8tdC6qg"), feed("Nerdwriter", "UCJkMlOu7faDgqh4PfzbpLdg")]
    case .pillar(.music):
      [feed("Pitchfork · YouTube", "UC7kI8WjpCfFoMSNDuRh_4lA")]
    case .pillar(.gaming):
      [feed("IGN", "UCKy1dAqELo0zrOtPkf0eTMw"), feed("Game Maker's Toolkit", "UCqJ-Xo29CKyLTjn6z2XwYAw"),
       feed("Noclip", "UC0fDG3byEcMtbOqPMymDNbw")]
    case .pillar(.lifestyle):
      [feed("Bon Appétit · YouTube", "UCbpMy0Fg74eXXkvxJrtEn3w"), feed("Joshua Weissman", "UChBEbMKI1eCcejTtmI32UEw")]
    case .pillar(.design):
      [feed("Dezeen · YouTube", "UCsWG9ANbrmgR0z-eFk_A3YQ")]
    default: []
    }
  }
}

/// Care for particular outlets, from their published terms (docs/feed-terms-review-2026-11-17.md).
/// The server's breaking detection keeps its own copy of `noAI` (alerts.mjs, `NO_MINING`).
nonisolated enum OutletRules {
  #if PLUS
    // newnew+ is the owner's private reader, never distributed: none of the public app's
    // per-outlet limits apply there. The public app compiles the lists below.
    static let verbatim: Set<String> = []
    static let noAI: Set<String> = []
    static let noPictures: Set<String> = []
    static let safariHosts: [String] = []
  #else
  /// RSS terms that let a reader show the feed but not modify it: no description, since a cut
  /// one would be modified (Fox News, ESPN, ScienceDaily, Yahoo, TechCrunch).
  static let verbatim: Set<String> = [
    "Fox News", "ESPN", "ScienceDaily", "Yahoo Sports", "Engadget", "TechCrunch", "The Washington Post",
  ]
  /// Terms that reserve AI use or text and data mining: left out of what Apple Intelligence
  /// reads (story reads, breaking-alert lines). Their headlines still show, and still group.
  static let noAI: Set<String> = [
    "The Guardian", "Today in Focus", "France 24", "Al Jazeera", "The New York Times", "The Daily", "Hard Fork",
    "South China Morning Post", "Skift", "The Points Guy", "PC Gamer", "Wallpaper*",
    // Read in a browser 2026-11-17: Condé Nast, Penske, Hearst, Vox, Politico, Sky, Nexstar, New
    // Scientist and the FT reserve AI use or data mining.
    "Vogue", "GQ", "Wired", "Pitchfork", "Architectural Digest", "Bon Appétit", "Condé Nast Traveler", "Ars Technica",
    "Variety", "WWD", "IndieWire", "The Hollywood Reporter", "Billboard", "Harper's Bazaar",
    "The Verge", "Polygon", "Eater", "The Cut", "Decoder with Nilay Patel", "The Vergecast",
    "Politico", "Politico Europe", "Sky News", "Sky Sports", "The Hill", "New Scientist", "Financial Times",
  ]
  /// RSS terms that leave pictures out: their items show none (their YouTube videos keep theirs).
  /// (The Washington Post allows 60 × 60 at most, too small for any card: none.)
  static let noPictures: Set<String> = ["BBC News", "BBC Sport", "ScienceDaily", "The Washington Post"]
  /// Terms against showing their pages inside another app: links open in Safari (or their app).
  static let safariHosts: [String] = ["aljazeera.com"]
  #endif

  static func allowsAI(_ outlet: String) -> Bool { !noAI.contains(outlet) }
  static func opensInSafari(_ url: URL) -> Bool {
    guard let host = url.host()?.lowercased() else { return false }
    return safariHosts.contains { host == $0 || host.hasSuffix("." + $0) }
  }
}

/// Which outlets newnew reads: the reader's choice (onboarding, Settings › Outlets) and their
/// own feeds. Articles from an outlet not chosen are never stored. Kept in UserDefaults.
@MainActor @Observable final class OutletStore {
  static let shared = OutletStore()

  private static let chosenKey = "outlets.chosen"
  private static let onboardedKey = "outlets.onboarded"
  private static let customKey = "outlets.custom"
  /// Every outlet the reader has had in the list, so an outlet new to it can be switched on.
  private static let seenKey = "outlets.seen"
  /// Categories the reader turned off (`Pillar` raw values): their feeds aren't read, from any
  /// outlet, and their filter pill goes.
  static let hiddenKey = "outlets.hiddenPillars"

  private(set) var catalog: [OutletInfo]
  /// Nil until the reader has chosen. Nothing is read meanwhile: the reader picks every outlet
  /// (2026-11-17, so newnew reads only what the reader chose, like any RSS reader).
  private(set) var chosen: Set<String>?
  private(set) var customFeeds: [CustomFeed]
  private(set) var hasOnboarded: Bool
  private(set) var hiddenPillars: Set<Pillar>

  private static func storedHidden() -> Set<Pillar> {
    Set((UserDefaults.standard.stringArray(forKey: hiddenKey) ?? []).compactMap(Pillar.init(rawValue:)))
  }

  init() {
    let defaults = UserDefaults.standard
    hiddenPillars = Self.storedHidden()
    catalog = Self.bundledCatalog()
    chosen = (defaults.array(forKey: Self.chosenKey) as? [String]).map(Set.init)
    hasOnboarded = defaults.bool(forKey: Self.onboardedKey)
    customFeeds = (defaults.data(forKey: Self.customKey)).flatMap { try? JSONDecoder().decode([CustomFeed].self, from: $0) } ?? []
    adoptNewOutlets()
  }

  /// Notes every outlet the reader has had in the list. Outlets new to the list are no longer
  /// switched on for anyone (2026-11-17): they wait, unchecked, in Settings › Outlets.
  func adoptNewOutlets() {
    let defaults = UserDefaults.standard
    let seen = Set(defaults.stringArray(forKey: Self.seenKey) ?? [])
    defaults.set(Array(seen.union(catalog.map(\.outlet))).sorted(), forKey: Self.seenKey)
  }

  /// After iCloud brought another device's choice (`CloudSync`).
  func reload() {
    let defaults = UserDefaults.standard
    chosen = (defaults.array(forKey: Self.chosenKey) as? [String]).map(Set.init)
    hasOnboarded = defaults.bool(forKey: Self.onboardedKey)
    customFeeds = (defaults.data(forKey: Self.customKey)).flatMap { try? JSONDecoder().decode([CustomFeed].self, from: $0) } ?? []
    hiddenPillars = Self.storedHidden()
  }

  private static func bundledCatalog() -> [OutletInfo] {
    guard let url = Bundle.main.url(forResource: "outlets", withExtension: "json"),
      let data = try? Data(contentsOf: url),
      let list = try? JSONDecoder().decode(Catalog.self, from: data)
    else { return [] }
    return list.outlets
  }

  private struct Catalog: Decodable { var outlets: [OutletInfo] }

  /// The published list, next to the feed's index; keeps the bundled one if it can't be read.
  func refreshCatalog() async {
    await renameGenericFeeds()
    guard let base = FeedSyncPipeline.feedURL?.deletingLastPathComponent() else { return }
    guard let (data, _) = try? await URLSession.shared.data(from: base.appending(path: "outlets.json")),
      let list = try? JSONDecoder().decode(Catalog.self, from: data), !list.outlets.isEmpty,
      // A list from before the feeds were read on the iPhone has no addresses: the bundled one.
      list.outlets.allSatisfy({ !($0.feeds ?? []).isEmpty })
    else { return }
    catalog = list.outlets
    adoptNewOutlets()
  }

  func outlets(in group: OutletGroup) -> [OutletInfo] { catalog.filter { $0.group == group } }

  /// Whether articles from this outlet are read. Own feeds always are.
  func reads(_ outlet: String) -> Bool {
    if customFeeds.contains(where: { $0.title == outlet }) { return true }
    return selection.contains(outlet)
  }

  /// The selection being edited: nothing until the reader has chosen. A reader onboarded before
  /// choices were stored keeps what it meant then: every outlet but the podcasts.
  var selection: Set<String> {
    if let chosen { return chosen }
    return hasOnboarded ? Set(catalog.filter { !$0.isPodcast }.map(\.outlet)) : []
  }

  /// The chosen outlets' feeds, for `FeedFetcher`; none from a category turned off.
  var chosenFeeds: [(outlet: String, feed: FeedSource)] {
    catalog.filter { selection.contains($0.outlet) }.flatMap { info in
      (info.feeds ?? []).filter { shows(Pillar(category: $0.category)) }.map { (info.outlet, $0) }
    }
  }

  /// The chosen outlets' front pages: their top-stories feeds, and their feeds that list stories
  /// in the editors' order. Read for ranking only (`ImportanceSignals`).
  var chosenFronts: [(outlet: String, url: String)] {
    catalog.filter { selection.contains($0.outlet) }.flatMap { info in
      (info.front ?? []).map { (info.outlet, $0) }
        + (info.feeds ?? []).filter { $0.front == true && shows(Pillar(category: $0.category)) }.map { (info.outlet, $0.url) }
    }
  }

  /// General news desks by name, for ranking. Own feeds count as specialist.
  var generalOutlets: Set<String> { Set(catalog.filter(\.isGeneral).map(\.outlet)) }

  /// Whether the category is read (not turned off in the outlet picker).
  func shows(_ pillar: Pillar) -> Bool { !hiddenPillars.contains(pillar) }

  func setHidden(_ pillars: Set<Pillar>) {
    hiddenPillars = pillars
    UserDefaults.standard.set(pillars.map(\.rawValue).sorted(), forKey: Self.hiddenKey)
  }

  func setChosen(_ outlets: Set<String>) {
    chosen = outlets
    UserDefaults.standard.set(Array(outlets).sorted(), forKey: Self.chosenKey)
  }

  func finishOnboarding() {
    if chosen == nil { setChosen(selection) }
    hasOnboarded = true
    UserDefaults.standard.set(true, forKey: Self.onboardedKey)
  }

  func add(_ feed: CustomFeed) {
    guard !customFeeds.contains(where: { $0.url == feed.url }) else { return }
    customFeeds.append(feed)
    saveCustom()
  }

  /// Own feeds added under a title that doesn't name their site (a section, "International
  /// homepage") get the site's name, by the same rule as when they are added. Their stored
  /// articles keep the old name until the next sync replaces them.
  func renameGenericFeeds() async {
    for feed in customFeeds where !feed.url.contains("youtube.com") && !CustomFeedReader.isSocial(feed.url) && feed.named != true && !namesChecked.contains(feed.url) {
      namesChecked.insert(feed.url)
      guard let url = URL(string: feed.url), let host = url.host() else { continue }
      if let label = CustomFeedReader.siteLabel(url), CustomFeedReader.names(feed.title, label) { continue }
      let found = await CustomFeedReader.Found(feed: feed, articles: CustomFeedReader.articles(feed))
      let renamed = await CustomFeedReader.named(found, site: URL(string: "https://\(host)")!)
      guard renamed.feed.title != feed.title, let index = customFeeds.firstIndex(where: { $0.url == feed.url }) else { continue }
      customFeeds[index].title = renamed.feed.title
      saveCustom()
    }
  }

  /// Own feeds whose name was checked this launch.
  @ObservationIgnored private var namesChecked: Set<String> = []

  /// The reader's own name for a feed; nil when it is empty or taken by another outlet.
  @discardableResult func rename(_ feed: CustomFeed, to name: String) -> String? {
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, name != feed.title, let index = customFeeds.firstIndex(where: { $0.url == feed.url }),
      !customFeeds.contains(where: { $0.title == name }), !catalog.contains(where: { $0.outlet == name })
    else { return nil }
    customFeeds[index].title = name
    customFeeds[index].named = true
    saveCustom()
    return name
  }

  func remove(_ feed: CustomFeed) {
    customFeeds.removeAll { $0.url == feed.url }
    saveCustom()
  }

  private func saveCustom() {
    UserDefaults.standard.set(try? JSONEncoder().encode(customFeeds), forKey: Self.customKey)
  }
}

/// Reads a feed the reader added, on this iPhone: finds the feed behind a site address (its
/// `<link rel="alternate">`, then the usual paths) and turns RSS or Atom items into articles.
nonisolated enum CustomFeedReader {
  struct Found: Sendable {
    var feed: CustomFeed
    var articles: [FeedArticleDTO]
  }

  enum Failure: LocalizedError {
    case badAddress, noFeed, youTubeConsent
    var errorDescription: String? {
      switch self {
      case .badAddress: "That doesn't look like a web address."
      case .noFeed: "No RSS or Atom feed was found there."
      case .youTubeConsent:
        "YouTube asks for cookie consent before it shows channel pages here, so newnew can't look up that name. Paste the channel's ID instead: in YouTube, open the channel, tap its description, then Share channel › Copy channel ID."
      }
    }
  }

  /// A site, feed or YouTube channel address (or just "@name") → the feed and its articles.
  static func find(_ input: String) async throws -> Found {
    var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
    // Bluesky and Mastodon accounts: each has a public RSS feed of its posts.
    if let social = socialFeed(text) {
      if let found = try? await read(social) { return socialNamed(found) }
      // "@name.tld" can be a YouTube handle too: tried below when Bluesky has no such account.
      if !(text.hasPrefix("@") && !text.dropFirst().contains("@") && !text.contains("/")) { throw Failure.noFeed }
    }
    // A YouTube handle on its own: the channel page names its feed.
    if text.hasPrefix("@"), !text.contains("/") { text = "https://www.youtube.com/" + text }
    // A bare channel ID ("UC…", 24 characters) or a /channel/UC… link: YouTube's feed by ID.
    if let id = text.firstMatch(of: /(?:^|channel\/)(UC[A-Za-z0-9_-]{22})/)?.output.1 {
      return try await read(URL(string: "https://www.youtube.com/feeds/videos.xml?channel_id=\(id)")!)
    }
    if !text.contains("://") { text = "https://" + text }
    guard let url = URL(string: text), url.host() != nil else { throw Failure.badAddress }
    let root = URL(string: "\(url.scheme ?? "https")://\(url.host() ?? "")")!
    if let found = try? await read(url) { return await named(found, site: root) }
    // A web page: the feed it names, then the usual addresses.
    var candidates: [URL] = []
    var pageName: String?
    if let (data, response) = try? await fetch(url), let html = String(data: data, encoding: .utf8) {
      // In the EU, YouTube puts its cookie-consent page in front of channel pages. newnew
      // doesn't answer it for the reader; it asks for the channel's ID instead.
      if response.url?.host()?.hasPrefix("consent.") == true { throw Failure.youTubeConsent }
      candidates += alternateLinks(html, base: response.url ?? url)
      pageName = siteName(html)
    }
    candidates += ["feed", "rss", "rss.xml", "feed.xml", "atom.xml", "index.xml"].map { root.appending(path: $0) }
    for candidate in candidates {
      if let found = try? await read(candidate) { return await named(found, site: root, known: pageName) }
    }
    throw Failure.noFeed
  }

  /// A Bluesky or Mastodon account's RSS feed, from what the reader typed: a profile link
  /// ("bsky.app/profile/nytimes.com", "mastodon.social/@Mastodon"), a full Mastodon address
  /// ("@Mastodon@mastodon.social"), or a Bluesky handle ("@name.bsky.social", "@nytimes.com").
  static func socialFeed(_ text: String) -> URL? {
    let trimmed = text.replacingOccurrences(of: #"^https?://"#, with: "", options: .regularExpression)
    if let handle = trimmed.firstMatch(of: /^bsky\.app\/profile\/([^\/?#]+)/)?.output.1 {
      return URL(string: "https://bsky.app/profile/\(handle)/rss")
    }
    if let match = trimmed.firstMatch(of: /^@?([A-Za-z0-9_]+)@([A-Za-z0-9.-]+\.[A-Za-z]{2,})$/) {
      return URL(string: "https://\(match.output.2)/@\(match.output.1).rss")
    }
    if !trimmed.contains("youtube.com"), let match = trimmed.firstMatch(of: /^([A-Za-z0-9.-]+\.[A-Za-z]{2,})\/@([A-Za-z0-9_]+)\/?$/) {
      return URL(string: "https://\(match.output.1)/@\(match.output.2).rss")
    }
    if let handle = trimmed.firstMatch(of: /^@?([A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+)$/)?.output.1,
      trimmed.hasPrefix("@") || handle.hasSuffix(".bsky.social") {
      return URL(string: "https://bsky.app/profile/\(handle)/rss")
    }
    return nil
  }

  /// A Bluesky or Mastodon account's feed: named after the account, never after its site.
  static func isSocial(_ url: String) -> Bool {
    url.contains("bsky.app/profile/") || url.firstMatch(of: /\/@[A-Za-z0-9_]+\.rss$/) != nil
  }

  /// A social account keeps its own name: Bluesky's "@nytimes.com - The New York Times" →
  /// "The New York Times"; Mastodon's feed is titled with the display name already.
  static func socialNamed(_ found: Found) -> Found {
    let title = found.feed.title
    guard title.hasPrefix("@"), let range = title.range(of: " - ") else { return found }
    let name = String(title[range.upperBound...]).trimmingCharacters(in: .whitespaces)
    return name.isEmpty ? found : rename(found, name)
  }

  /// A post's headline: its first sentence (links left out), cut at a word near 110 characters.
  static func postTitle(_ text: String) -> String {
    let words = text.split(separator: " ").filter { !$0.hasPrefix("http") && $0.firstMatch(of: /^[\w.-]+\.[a-z]{2,}\/\S*$/) == nil }
    let clean = words.joined(separator: " ")
    var sentence = clean
    // The first full stop that ends a sentence: not one in "U.S." or after "Dr".
    for end in clean.matches(of: /[.!?](\s|$)/) where clean.distance(from: clean.startIndex, to: end.range.lowerBound) >= 20 {
      let before = clean[..<end.range.lowerBound]
      let word = before.split(separator: " ").last.map(String.init) ?? ""
      if word.firstMatch(of: /(^|\.)[A-Z]$/) != nil || ["Mr", "Mrs", "Ms", "Dr", "St", "Jr", "vs", "No"].contains(word) { continue }
      sentence = String(clean[..<end.range.upperBound]).trimmingCharacters(in: .whitespaces)
      break
    }
    guard sentence.count > 110 else { return sentence }
    let cut = sentence.prefix(110)
    return (cut.range(of: " ", options: .backwards).map { String(cut[..<$0.lowerBound]) } ?? String(cut)) + "…"
  }

  /// A feed's own title is often a section, not the publication ("International homepage" for
  /// the Financial Times, "World", "Top stories"). The title is kept only when it names the site
  /// its articles link to ("World | The Guardian" → "The Guardian"); otherwise the site's own
  /// name from its page (og:site_name, application-name, the title before " | ") when that names
  /// the site or agrees with the feed; otherwise the domain, "ft.com" → "FT".
  static func named(_ found: Found, site: URL, known: String? = nil) async -> Found {
    guard !site.absoluteString.contains("youtube.com") else { return found }
    let site = articleSite(found) ?? site
    guard let label = siteLabel(site) else { return found }
    if let part = titleParts(found.feed.title).first(where: { names($0, label) }) { return rename(found, part) }
    var page = known
    if page == nil, let root = URL(string: "https://\(site.host() ?? "")"),
      let (data, _) = try? await fetch(root), let html = String(data: data, encoding: .utf8) {
      page = siteName(html)
    }
    if let page, names(page, label) || (!isGeneric(found.feed.title) && page.lowercased() == found.feed.title.lowercased()) {
      return rename(found, page)
    }
    return domainName(site).map { rename(found, $0) } ?? found
  }

  private static func rename(_ found: Found, _ name: String) -> Found {
    guard name != found.feed.title else { return found }
    var renamed = found
    renamed.feed.title = name
    renamed.articles = found.articles.map { var article = $0; article.outlet = name; return article }
    return renamed
  }

  /// Where the articles live: a feed on feeds.…, feedburner or a CDN links to the publisher.
  static func articleSite(_ found: Found) -> URL? {
    let hosts = found.articles.compactMap { URL(string: $0.url)?.host() }
    guard let host = Dictionary(grouping: hosts, by: { $0 }).max(by: { $0.value.count < $1.value.count })?.key else { return nil }
    return URL(string: "https://\(host)")
  }

  /// "World | The Guardian", "NYT > Top Stories": each part, then the whole; "Le Monde.fr" →
  /// "Le Monde".
  static func titleParts(_ title: String) -> [String] {
    var parts = [title]
    for separator in [" | ", " - ", " – ", " — ", " · ", " :: ", " > ", ": "] {
      parts = parts.flatMap { $0.components(separatedBy: separator) }
    }
    return (parts + [title]).map {
      $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"\.[a-z]{2,3}$"#, with: "", options: .regularExpression)
    }.filter { !$0.isEmpty && !isGeneric($0) }
  }

  /// Whether a name is the site's: "The Guardian" for theguardian.com, "Financial Times" for
  /// ft.com, "The New York Times" for nytimes.com.
  static func names(_ name: String, _ label: String) -> Bool {
    let plain = String(name.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    if plain == label || (label.count >= 4 && plain.contains(label)) || (plain.count >= 5 && label.contains(plain))
      || (plain.count >= 3 && label.hasPrefix(plain)) { return true }
    let words = name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
      .filter { !["the", "of", "and", "a"].contains($0) }
    if words.contains(label) { return true }
    let initials = String(words.compactMap(\.first))
    return initials.count >= 2 && label.hasPrefix(initials)
  }

  /// The part of a host that names the site: "www.bbc.co.uk" → "bbc", "x.substack.com" → "x".
  static func siteLabel(_ site: URL) -> String? {
    guard let host = site.host()?.lowercased() else { return nil }
    var parts = host.split(separator: ".").map(String.init).filter { !["www", "feeds", "rss", "m", "amp"].contains($0) }
    guard parts.count >= 2 else { return nil }
    parts.removeLast()
    // Second-level country domains: co.uk, com.au, or.jp.
    if parts.count >= 2, ["co", "com", "org", "net", "ac", "gov", "or", "ne"].contains(parts.last!) { parts.removeLast() }
    // Hosted blogs are named by their subdomain.
    if parts.count >= 2, ["substack", "medium", "wordpress", "blogspot", "tumblr", "ghost", "github", "bearblog"].contains(parts.last!) {
      return parts[parts.count - 2]
    }
    return parts.last
  }

  /// Titles that name a section or the feed itself rather than the publication.
  static func isGeneric(_ title: String) -> Bool {
    let lower = title.lowercased().trimmingCharacters(in: .whitespaces)
    if lower.count < 3 { return true }
    let words = ["homepage", "home page", "rss", "feed", "top stories", "latest", "headlines", "all articles", "all stories", "front page", "news feed"]
    return words.contains { lower.contains($0) } || ["home", "news", "articles", "blog", "posts", "stories"].contains(lower)
  }

  /// "ft.com" → "FT", "kottke.org" → "Kottke", "www.bbc.co.uk" → "BBC", "x.substack.com" → "X".
  static func domainName(_ site: URL) -> String? {
    guard let label = siteLabel(site) else { return nil }
    return label.count <= 3 ? label.uppercased() : label.prefix(1).uppercased() + label.dropFirst()
  }

  /// Pages a bot check or an error puts in front of a site: never a name.
  static func isChallenge(_ text: String) -> Bool {
    let lower = text.lowercased()
    return ["security verification", "just a moment", "access denied", "attention required", "are you a robot",
            "verify you are human", "captcha", "403", "404", "not found", "forbidden", "error"].contains { lower.contains($0) }
  }

  /// The publication's name from its page.
  static func siteName(_ html: String) -> String? {
    if let range = html.range(of: #"<title[^>]*>([^<]+)</title>"#, options: [.regularExpression, .caseInsensitive]),
      isChallenge(String(html[range])) { return nil }
    for key in ["og:site_name", "application-name", "apple-mobile-web-app-title"] {
      let pattern = #"<meta[^>]+(?:property|name)=["']"# + NSRegularExpression.escapedPattern(for: key) + #"["'][^>]*content=["']([^"']+)["']"#
      let reversed = #"<meta[^>]+content=["']([^"']+)["'][^>]*(?:property|name)=["']"# + NSRegularExpression.escapedPattern(for: key) + #"["']"#
      for p in [pattern, reversed] {
        if let range = html.range(of: p, options: [.regularExpression, .caseInsensitive]),
          let inner = html[range].range(of: #"content=["']([^"']+)["']"#, options: .regularExpression) {
          let value = html[inner].dropFirst(9).dropLast()
          let name = plain(String(value))
          if !name.isEmpty && !isGeneric(name) { return name }
        }
      }
    }
    if let range = html.range(of: #"<title[^>]*>([^<]+)</title>"#, options: [.regularExpression, .caseInsensitive]) {
      let raw = plain(String(html[range]).replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression))
      // "Home - Financial Times", "Latest news | The Verge": the part that names the site.
      var parts = [raw]
      for separator in [" | ", " - ", " – ", " — ", " · ", " :: "] {
        parts = parts.flatMap { $0.components(separatedBy: separator) }
      }
      let names = parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !isGeneric($0) && $0.count <= 40 }
      if let best = names.last { return best }
    }
    return nil
  }

  /// The articles of a feed added before.
  static func articles(_ feed: CustomFeed) async -> [FeedArticleDTO] {
    guard let url = URL(string: feed.url), let found = try? await read(url) else { return [] }
    return found.articles.map { var article = $0; article.outlet = feed.title; return article }
  }

  private static func fetch(_ url: URL) async throws -> (Data, URLResponse) {
    var request = URLRequest(url: url, timeoutInterval: 10)
    request.setValue("newnew/1.0 (RSS reader on iPhone)", forHTTPHeaderField: "User-Agent")
    return try await URLSession.shared.data(for: request)
  }

  private static func read(_ url: URL) async throws -> Found {
    let (data, response) = try await fetch(url)
    let parser = FeedParser()
    let xml = XMLParser(data: data)
    xml.delegate = parser
    // Stopped at the parser's `limit` reads as a failed parse; the items are whole.
    xml.parse()
    guard parser.isFeed, !parser.items.isEmpty else { throw Failure.noFeed }
    let title = parser.title.isEmpty ? (url.host() ?? "My feed").replacingOccurrences(of: "www.", with: "") : parser.title
    let feedURL = (response.url ?? url).absoluteString
    let cutoff = Date.now.addingTimeInterval(-72 * 3600)  // FeedSyncPipeline.retention
    let articles = parser.items.compactMap { item -> FeedArticleDTO? in
      guard !item.link.isEmpty else { return nil }
      // Posts (Bluesky, Mastodon) have no title: their first sentence stands in.
      let headline = item.title.isEmpty ? postTitle(plain(item.summary)) : plain(item.title)
      guard !headline.isEmpty else { return nil }
      // YouTube Shorts are vertical and fleeting: not news videos.
      guard !item.link.contains("/shorts/") else { return nil }
      let date = item.date ?? .now
      guard date > cutoff else { return nil }
      // A YouTube channel's videos are videos: Watch opens YouTube, the card shows a play mark.
      let image = item.videoID.map { "https://i.ytimg.com/vi/\($0)/hqdefault.jpg" } ?? item.image ?? item.inlineImage
      return FeedArticleDTO(
        title: headline, snippet: FeedFetcher.truncate(plain(item.summary), FeedFetcher.snippetLength), outlet: title, url: item.link,
        imageURL: image, publishedAt: min(date, .now), category: nil, country: nil, videoID: item.videoID,
        audioURL: nil, audioSeconds: nil, isChart: nil)
    }
    return Found(feed: CustomFeed(url: feedURL, title: title), articles: Array(articles.prefix(40)))
  }

  static func alternateLinks(_ html: String, base: URL) -> [URL] {
    let tags = html.matches(of: /<link\b[^>]*>/.ignoresCase()).map { String($0.output) }
    return tags.compactMap { tag in
      guard tag.range(of: #"application/(rss|atom)\+xml"#, options: .regularExpression) != nil,
        let href = tag.firstMatch(of: /href=["']([^"']+)["']/)?.output.1
      else { return nil }
      return URL(string: String(href), relativeTo: base)?.absoluteURL
    }
  }

  /// Text from a feed's HTML summary: tags gone, common entities decoded, whitespace collapsed.
  static func plain(_ html: String) -> String {
    var text = html.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
    for (entity, char) in ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&nbsp;": " "] {
      text = text.replacingOccurrences(of: entity, with: char)
    }
    // Numbered entities, in feeds that encode them twice ("Google&#8217;s", "&#x2019;").
    text = text.replacing(/&#(x?)([0-9A-Fa-f]+);/) { match in
      let value = UInt32(match.output.2, radix: match.output.1.isEmpty ? 10 : 16)
      return value.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? String(match.output.0)
    }
    return text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
  }
}

/// RSS 2.0 and Atom, the parts newnew shows. Items stop at `limit`; a feed cut off mid-way
/// (`FeedFetcher` reads at most 1.5 MB) still gives the items before the cut.
nonisolated final class FeedParser: NSObject, XMLParserDelegate, @unchecked Sendable {
  struct Item {
    var title = "", link = "", summary = "", image: String?, date: Date?
    /// The widest picture offered so far (`media:content width`).
    var imageWidth = 0
    /// YouTube's `<yt:videoId>`.
    var videoID: String?
    /// A podcast episode's audio and its length.
    var audio: String?
    var seconds: Int?
    /// The first picture in the item's HTML, if it offers no other.
    var inlineImage: String?
    var guid = ""
  }

  var limit = 60

  var isFeed = false
  var title = ""
  var items: [Item] = []
  private var current: Item?
  private var text = ""

  func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
    text = ""
    switch name {
    case "rss", "feed", "rdf:RDF": isFeed = true
    case "item", "entry": current = Item()
    case "link" where current != nil:
      // Atom: <link href="…" rel="alternate"/>.
      if let href = attributes["href"], (attributes["rel"] ?? "alternate") == "alternate" { current?.link = href }
    case "enclosure" where current != nil:
      guard let url = attributes["url"] else { break }
      let type = attributes["type"] ?? ""
      if type.hasPrefix("audio") || url.hasSuffix(".mp3") || url.hasSuffix(".m4a") {
        current?.audio = url
      } else if current?.image == nil, type.isEmpty || type.hasPrefix("image") {
        current?.image = url
      }
    case "media:content", "media:thumbnail":
      guard current != nil, let url = attributes["url"] else { break }
      if let medium = attributes["medium"], medium != "image" { break }
      if let type = attributes["type"], !type.hasPrefix("image") { break }
      let width = Int(attributes["width"] ?? "") ?? 0
      if current?.image == nil || width > current?.imageWidth ?? 0 {
        current?.image = url
        current?.imageWidth = width
      }
    default: break
    }
  }

  func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

  func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
    text += String(data: CDATABlock, encoding: .utf8) ?? ""
  }

  func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if current == nil {
      if name == "title", title.isEmpty { title = CustomFeedReader.plain(value) }
      return
    }
    switch name {
    case "title": current?.title = CustomFeedReader.plain(value)
    case "link": if current?.link.isEmpty == true { current?.link = value }
    case "description", "summary", "content:encoded", "media:description", "content":
      if current?.inlineImage == nil, let src = value.firstMatch(of: /<img[^>]+src=["']([^"']+)["']/)?.output.1 {
        current?.inlineImage = String(src)
      }
      if current?.summary.isEmpty == true || (name == "description" && current?.summary.hasPrefix("<") == true) {
        current?.summary = value
      }
    case "itunes:duration": current?.seconds = Self.seconds(value)
    case "yt:videoId": current?.videoID = value
    case "pubDate", "published", "updated", "dc:date": if current?.date == nil { current?.date = Self.date(value) }
    case "guid", "id": current?.guid = value
    case "item", "entry":
      // Some feeds give the link only as a permalink guid.
      if let guid = current?.guid, guid.hasPrefix("http"), current?.link.isEmpty == true { current?.link = guid }
      if let current { items.append(current) }
      current = nil
      if items.count >= limit { parser.abortParsing() }
    default: break
    }
  }

  /// "938", "15:38" or "1:02:03" → seconds.
  static func seconds(_ text: String) -> Int? {
    let parts = text.split(separator: ":").map { Int($0) }
    guard !parts.isEmpty, !parts.contains(nil) else { return nil }
    return parts.reduce(0) { $0 * 60 + $1! }
  }

  static func date(_ text: String) -> Date? {
    if let date = try? Date(text, strategy: .iso8601) { return date }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    for format in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz", "dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm Z", "dd MMM yyyy HH:mm Z"] {
      formatter.dateFormat = format
      if let date = formatter.date(from: text) { return date }
    }
    return nil
  }
}
