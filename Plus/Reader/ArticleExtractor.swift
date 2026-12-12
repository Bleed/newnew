import CryptoKit
import Foundation

/// One outlet's article as newnew+ reads it: the whole text and its pictures, taken from the
/// publisher's page on this iPhone. Kept on disk (`PlusCache`), never sent anywhere.
nonisolated struct ExtractedArticle: Codable, Sendable, Equatable {
  struct Picture: Codable, Sendable, Equatable, Hashable {
    var url: String
    var caption: String?
  }

  var url: String
  var title: String?
  var byline: String?
  var siteName: String?
  var publishedAt: Date?
  var paragraphs: [String]
  /// The page's own share picture (og:image), full size: the best lead picture.
  var leadPicture: String?
  var pictures: [Picture]
  /// The page says it's for subscribers, or gave too little text to be the whole article.
  var isPaywalled: Bool
  var fetchedAt: Date

  var wordCount: Int { paragraphs.reduce(0) { $0 + $1.split(separator: " ").count } }
  var text: String { paragraphs.joined(separator: "\n\n") }
  /// Enough text to be read as an article rather than a teaser.
  var isFull: Bool { wordCount >= 150 }
}

/// Reads a publisher's page and keeps the article: Readability-style, on the device.
///
/// 1. The page's JSON-LD (`articleBody`, `image`, `author`, `datePublished`,
///    `isAccessibleForFree`), which most news sites publish for search engines.
/// 2. Else, or when that is shorter, the paragraphs of the page's `<article>` (or its body),
///    without navigation, captions, sign-up boxes and the like.
///
/// Requests use the shared cookie store, so a site the owner signed in to inside newnew+
/// (`SignInSheet`) gives the article their subscription allows. Nothing gets around a paywall:
/// a page that doesn't give the text says so (`isPaywalled`).
nonisolated enum ArticleExtractor {
  enum Failure: Error { case notHTML, http(Int) }

  /// The article at `url`, from the cache when it was read in the last day.
  static func article(at url: URL, refresh: Bool = false) async throws -> ExtractedArticle {
    let key = url.absoluteString
    if !refresh, let cached: ExtractedArticle = PlusCache.load(.articles, key: key),
      Date.now.timeIntervalSince(cached.fetchedAt) < 24 * 3600, cached.isFull || Date.now.timeIntervalSince(cached.fetchedAt) < 3600
    {
      return cached
    }
    let article = try await fetch(url)
    PlusCache.save(article, .articles, key: key)
    return article
  }

  /// iPhone Safari: some publishers serve a bare page, or none, to unknown agents.
  static let userAgent =
    "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"

  @concurrent static func fetch(_ url: URL) async throws -> ExtractedArticle {
    var request = URLRequest(url: url, timeoutInterval: 20)
    request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
    request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
    request.httpShouldHandleCookies = true
    let (data, response) = try await URLSession.shared.data(for: request)
    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw Failure.http(http.statusCode) }
    guard let html = String(data: data.prefix(4_000_000), encoding: .utf8) ?? String(data: data.prefix(4_000_000), encoding: .isoLatin1)
    else { throw Failure.notHTML }
    return extract(html: html, url: response.url ?? url)
  }

  // MARK: - Extraction

  static func extract(html: String, url: URL) -> ExtractedArticle {
    let ld = jsonLD(html)
    var paragraphs = htmlParagraphs(html)
    if let body = ld.body {
      let fromLD = splitBody(body)
      // The longer of the two: JSON-LD bodies are sometimes only the first paragraphs.
      if words(fromLD) >= words(paragraphs) { paragraphs = fromLD }
    }
    paragraphs = dedupe(paragraphs)

    let og = meta(html, "og:image") ?? meta(html, "twitter:image")
    let lead = (og ?? ld.image).flatMap { absolute($0, base: url) }
    var pictures = figurePictures(html, base: url)
    if let lead { pictures.removeAll { sameImage($0.url, lead) } }

    let total = words(paragraphs)
    let paywalled = ld.isFree == false && total < 400 || total < 120 && hasPaywallSigns(html)
    return ExtractedArticle(
      url: url.absoluteString,
      title: (meta(html, "og:title") ?? ld.headline).map(clean),
      byline: ld.author ?? meta(html, "author").map(clean),
      siteName: meta(html, "og:site_name").map(clean),
      publishedAt: ld.published ?? meta(html, "article:published_time").flatMap(parseDate),
      paragraphs: paragraphs,
      leadPicture: lead,
      pictures: Array(pictures.prefix(8)),
      isPaywalled: paywalled,
      fetchedAt: .now
    )
  }

  // MARK: JSON-LD

  struct LinkedData {
    var body: String?
    var headline: String?
    var image: String?
    var author: String?
    var published: Date?
    var isFree: Bool?
  }

  static func jsonLD(_ html: String) -> LinkedData {
    var result = LinkedData()
    let scripts = html.matches(of: /(?is)<script[^>]*application\/ld\+json[^>]*>(.*?)<\/script>/)
    for script in scripts {
      let raw = String(script.output.1).trimmingCharacters(in: .whitespacesAndNewlines)
      guard let data = raw.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { continue }
      visit(json, into: &result)
    }
    return result
  }

  private static func visit(_ node: Any, into result: inout LinkedData) {
    if let array = node as? [Any] {
      for item in array { visit(item, into: &result) }
      return
    }
    guard let dict = node as? [String: Any] else { return }
    if let graph = dict["@graph"] { visit(graph, into: &result) }
    let types = (dict["@type"] as? String).map { [$0] } ?? (dict["@type"] as? [String]) ?? []
    let isArticle = types.contains { $0.hasSuffix("Article") || $0 == "BlogPosting" || $0 == "Report" || $0 == "LiveBlogPosting" }
    guard isArticle || dict["articleBody"] != nil else { return }
    if let body = dict["articleBody"] as? String, body.count > (result.body?.count ?? 0) { result.body = body }
    if result.headline == nil { result.headline = dict["headline"] as? String }
    if result.image == nil { result.image = imageURL(dict["image"]) }
    if result.author == nil { result.author = authorName(dict["author"]) }
    if result.published == nil, let date = dict["datePublished"] as? String { result.published = parseDate(date) }
    if let free = dict["isAccessibleForFree"] {
      if let bool = free as? Bool { result.isFree = bool }
      else if let text = free as? String { result.isFree = text.lowercased() == "true" }
    }
  }

  private static func imageURL(_ node: Any?) -> String? {
    if let string = node as? String { return string }
    if let array = node as? [Any] {
      // The widest offered.
      let candidates = array.compactMap { item -> (String, Int)? in
        if let s = item as? String { return (s, 0) }
        guard let d = item as? [String: Any], let u = d["url"] as? String else { return nil }
        return (u, (d["width"] as? Int) ?? Int(d["width"] as? String ?? "") ?? 0)
      }
      return candidates.max { $0.1 < $1.1 }?.0
    }
    if let dict = node as? [String: Any] { return dict["url"] as? String ?? dict["contentUrl"] as? String }
    return nil
  }

  private static func authorName(_ node: Any?) -> String? {
    if let string = node as? String { return string }
    if let dict = node as? [String: Any] { return dict["name"] as? String }
    if let array = node as? [Any] {
      let names = array.compactMap { authorName($0) }
      return names.isEmpty ? nil : ListFormatter.localizedString(byJoining: Array(names.prefix(3)))
    }
    return nil
  }

  /// A body given as one block: its own line breaks, else three sentences a paragraph.
  static func splitBody(_ body: String) -> [String] {
    let decoded = clean(body)
    let byLines = body.components(separatedBy: .newlines).map(clean).filter { $0.count > 1 }
    if byLines.count > 2 { return byLines }
    var sentences: [String] = []
    decoded.enumerateSubstrings(in: decoded.startIndex..., options: .bySentences) { sub, _, _, _ in
      if let sub { sentences.append(sub.trimmingCharacters(in: .whitespaces)) }
    }
    return stride(from: 0, to: sentences.count, by: 3).map { sentences[$0..<min($0 + 3, sentences.count)].joined(separator: " ") }
  }

  // MARK: HTML

  /// The article's paragraphs: from the longest `<article>` when there is one, else the page.
  static func htmlParagraphs(_ html: String) -> [String] {
    var region = html
    // Out first: whatever is never the article.
    for tag in ["script", "style", "noscript", "svg", "nav", "header", "footer", "aside", "form", "figcaption", "button"] {
      region = region.replacingOccurrences(of: "(?is)<\(tag)\\b.*?</\(tag)>", with: " ", options: .regularExpression)
    }
    let articles = region.matches(of: /(?is)<article\b[^>]*>(.*?)<\/article>/).map { String($0.output.1) }
    let candidates = articles.isEmpty ? [region] : articles
    let best = candidates.map { paragraphs(in: $0) }.max { words($0) < words($1) } ?? []
    // An <article> that's only a teaser among many (a front page): try the whole page too.
    if !articles.isEmpty, words(best) < 150 {
      let whole = paragraphs(in: region)
      if words(whole) > words(best) * 2 { return whole }
    }
    return best
  }

  /// Paragraphs in page order, with the page's own editorial breaks kept as markers: a subhead
  /// (`<h2>`, `<h3>`) as "## …", a quotation (`<blockquote>`, not an embedded post) as "> …".
  private static func paragraphs(in html: String) -> [String] {
    let blocks: [String] = html.matches(of: /(?is)<(p|h2|h3|blockquote)\b([^>]*)>(.*?)<\/\1>/).compactMap { match in
      let tag = match.output.1.lowercased()
      let text = clean(String(match.output.3))
      switch tag {
      case "h2", "h3":
        let lower = text.lowercased()
        guard (3...90).contains(text.count), !isBoilerplate(text),
              !notSubheads.contains(where: { lower.hasPrefix($0) }) else { return nil }
        return "## " + text
      case "blockquote":
        let attributes = match.output.2.lowercased()
        guard text.count >= 20, !["tweet", "instagram", "tiktok", "bluesky", "embed"].contains(where: { attributes.contains($0) }),
              !text.contains("pic.twitter.com") else { return nil }
        return "> " + text
      default:
        guard text.count >= 40 || (text.count >= 20 && ".!?”\"".contains(text.last ?? " ")) else { return nil }
        return isBoilerplate(text) ? nil : text
      }
    }
    // A subhead counts only before a paragraph: none at the start or end, only the last of a run.
    var kept: [String] = []
    for (index, block) in blocks.enumerated() {
      if block.hasPrefix("## ") {
        guard !kept.isEmpty, index + 1 < blocks.count, !blocks[index + 1].hasPrefix("## ") else { continue }
      }
      kept.append(block)
    }
    return kept
  }

  /// Page furniture set as subheads: never part of the article.
  static let notSubheads = [
    "related", "more on", "more from", "most read", "most popular", "most viewed", "advertisement", "share",
    "comment", "newsletter", "read more", "recommended", "explore more", "topics", "you may also", "what to read",
    "trending", "latest", "watch:", "listen:", "sign up", "about the author", "follow",
  ]

  static let boilerplate = [
    "sign up", "newsletter", "subscribe", "cookie", "all rights reserved", "advertisement", "read more:",
    "follow us", "download the app", "click here", "your browser", "enable javascript", "terms of service",
    "privacy policy", "copyright ©", "support our journalism", "already a subscriber", "log in", "sign in to",
    "earn a commission", "ethics statement", "affiliate link", "share this article", "listen to this article",
  ]

  private static func isBoilerplate(_ text: String) -> Bool {
    let lower = text.lowercased()
    return text.count < 220 && boilerplate.contains { lower.contains($0) }
  }

  private static func hasPaywallSigns(_ html: String) -> Bool {
    let lower = html.lowercased()
    return ["paywall", "subscriber-only", "subscribe to continue", "to continue reading", "premium-content", "meteredcontent"]
      .contains { lower.contains($0) }
  }

  /// Pictures in the article's `<figure>`s, the largest of each `srcset`, with their captions.
  static func figurePictures(_ html: String, base: URL) -> [ExtractedArticle.Picture] {
    var seen = Set<String>()
    return html.matches(of: /(?is)<figure\b[^>]*>(.*?)<\/figure>/).compactMap { match in
      let figure = String(match.output.1)
      guard let img = figure.firstMatch(of: /(?is)<img\b[^>]*>/).map({ String($0.output) }) else { return nil }
      let source = largestSrcset(attribute(img, "srcset") ?? attribute(img, "data-srcset")) ?? attribute(img, "data-src") ?? attribute(img, "src")
      guard let source, !source.hasPrefix("data:"), !source.lowercased().contains(".svg"),
        let url = absolute(source, base: base), seen.insert(url).inserted
      else { return nil }
      if let width = attribute(img, "width").flatMap(Int.init), width < 300 { return nil }
      let caption = figure.firstMatch(of: /(?is)<figcaption\b[^>]*>(.*?)<\/figcaption>/).map { clean(String($0.output.1)) }
        ?? attribute(img, "alt").map(clean)
      return ExtractedArticle.Picture(url: url, caption: caption.flatMap { $0.isEmpty ? nil : $0 })
    }
  }

  private static func largestSrcset(_ srcset: String?) -> String? {
    guard let srcset else { return nil }
    let entries = srcset.split(separator: ",").compactMap { entry -> (String, Double)? in
      let parts = entry.trimmingCharacters(in: .whitespaces).split(separator: " ")
      guard let url = parts.first else { return nil }
      let size = parts.dropFirst().first.map { Double($0.dropLast()) ?? 0 } ?? 0
      return (String(url), size)
    }
    return entries.max { $0.1 < $1.1 }?.0
  }

  static func attribute(_ tag: String, _ name: String) -> String? {
    let pattern = "(?i)\\s\(NSRegularExpression.escapedPattern(for: name))\\s*=\\s*(\"([^\"]*)\"|'([^']*)')"
    guard let regex = try? NSRegularExpression(pattern: pattern),
      let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag))
    else { return nil }
    for group in [2, 3] {
      if let range = Range(match.range(at: group), in: tag) { return decodeEntities(String(tag[range])) }
    }
    return nil
  }

  /// `<meta property="og:image" content="…">`, attributes in either order.
  static func meta(_ html: String, _ name: String) -> String? {
    for tag in html.matches(of: /(?is)<meta\b[^>]*>/) {
      let tag = String(tag.output)
      let key = attribute(tag, "property") ?? attribute(tag, "name")
      if key?.lowercased() == name, let content = attribute(tag, "content"), !content.isEmpty { return content }
    }
    return nil
  }

  // MARK: Text

  /// Tags out, entities decoded, whitespace collapsed.
  static func clean(_ html: String) -> String {
    let noTags = html.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
    return decodeEntities(noTags)
      .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
      .replacingOccurrences(of: #" ([,.;:!?])"#, with: "$1", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func decodeEntities(_ text: String) -> String {
    guard text.contains("&") else { return text }
    var out = IntelligenceService.cleanHTML(text)
    for (entity, char) in ["&lt;": "<", "&gt;": ">", "&#x27;": "'", "&lsquo;": "‘", "&laquo;": "«", "&raquo;": "»"] {
      out = out.replacingOccurrences(of: entity, with: char)
    }
    return out.replacing(/&#(x?)([0-9A-Fa-f]+);/) { match in
      let value = UInt32(match.output.2, radix: match.output.1.isEmpty ? 10 : 16)
      return value.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? String(match.output.0)
    }
  }

  static func words(_ paragraphs: [String]) -> Int { paragraphs.reduce(0) { $0 + $1.split(separator: " ").count } }

  private static func dedupe(_ paragraphs: [String]) -> [String] {
    var seen = Set<String>()
    return paragraphs.filter { seen.insert($0).inserted }
  }

  static func absolute(_ string: String, base: URL) -> String? {
    let trimmed = string.trimmingCharacters(in: .whitespaces)
    let fixed = trimmed.hasPrefix("//") ? "https:" + trimmed : trimmed
    return URL(string: fixed, relativeTo: base)?.absoluteURL.absoluteString
  }

  private static func sameImage(_ a: String, _ b: String) -> Bool {
    func stem(_ s: String) -> String { URL(string: s)?.lastPathComponent ?? s }
    return a == b || stem(a) == stem(b)
  }

  static func parseDate(_ text: String) -> Date? {
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = iso.date(from: text) { return date }
    iso.formatOptions = [.withInternetDateTime]
    return iso.date(from: text)
  }
}

/// newnew+'s own files: extracted articles and written stories, in Application Support (not
/// the shared SwiftData store, so the public app's schema never changes for them).
nonisolated enum PlusCache {
  enum Kind: String { case articles, stories, facts, analyses }

  static func directory(_ kind: Kind) -> URL {
    let url = URL.applicationSupportDirectory.appending(path: "Plus/\(kind.rawValue)", directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  static func file(_ kind: Kind, key: String) -> URL {
    let hash = SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    return directory(kind).appending(path: "\(hash).json")
  }

  static func load<T: Decodable>(_ kind: Kind, key: String) -> T? {
    guard let data = try? Data(contentsOf: file(kind, key: key)) else { return nil }
    return try? JSONDecoder().decode(T.self, from: data)
  }

  static func save<T: Encodable>(_ value: T, _ kind: Kind, key: String) {
    guard let data = try? JSONEncoder().encode(value) else { return }
    try? data.write(to: file(kind, key: key), options: .atomic)
  }

  static func exists(_ kind: Kind, key: String) -> Bool {
    FileManager.default.fileExists(atPath: file(kind, key: key).path)
  }

  static func remove(_ kind: Kind, key: String) {
    try? FileManager.default.removeItem(at: file(kind, key: key))
  }

  /// Files not touched in a week go (run at launch).
  static func prune() {
    for kind in [Kind.articles, .stories, .facts, .analyses] {
      let dir = directory(kind)
      let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
      for file in files {
        let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        if Date.now.timeIntervalSince(date) > 7 * 24 * 3600 { try? FileManager.default.removeItem(at: file) }
      }
    }
  }
}
