import CloudKit
import CryptoKit
import Foundation
import Observation
import SwiftData

/// What the reader chose, kept the same on their iPhone and iPad through iCloud's key-value store
/// (`NSUbiquitousKeyValueStore`): the outlets and own feeds, the topics followed or muted, what's
/// been read, and the look. The news itself isn't synced: each device reads the feeds and groups
/// the stories on its own, so a read story is shared by its articles' links, not by the story.
/// Alerts and background refresh stay per device.
///
/// Each change is written to iCloud as it's made; changes from another device arrive as
/// `didChangeExternallyNotification` and are applied here. Without iCloud nothing syncs and
/// everything works as before.
@MainActor @Observable final class CloudSync {
  static let shared = CloudSync()

  @ObservationIgnored private let cloud = NSUbiquitousKeyValueStore.default
  @ObservationIgnored private weak var pipeline: FeedSyncPipeline?

  /// Another device's choice waiting in iCloud while this one isn't set up yet: onboarding offers
  /// it ("Use them") instead of taking it over the reader's head or writing over it.
  private(set) var waiting: (outlets: Int, topics: Int)?
  /// The iCloud account's status from CloudKit, once asked (not in the Simulator, where
  /// CloudKit isn't safe to touch: see `Alerts.isCloudKitAvailable`).
  private(set) var accountAvailable: Bool?
  /// Signed in to iCloud on this device. iCloud Drive's token alone said no on a device with
  /// iCloud Drive off, though the key-value store (what syncs here) works without it.
  var isAvailable: Bool {
    accountAvailable ?? (FileManager.default.ubiquityIdentityToken != nil || !cloud.dictionaryRepresentation.isEmpty)
  }

  func refreshAccount() async {
    guard let id = Alerts.cloudKitContainer, Alerts.isCloudKitAvailable else { return }
    accountAvailable = (try? await CKContainer(identifier: id).accountStatus()) == .available
  }
  /// The outlet keys, held back until this device is set up (onboarding), both ways.
  static let outletKeys: Set<String> = [chosenKey, customKey, onboardedKey, hiddenKey]
  private var isSetUp: Bool { UserDefaults.standard.bool(forKey: Self.onboardedKey) }

  /// Kept as they are on both devices.
  static let settingKeys = ["topLook", "readStories", "newsWindowHours", "rankWithAI"]
  static let chosenKey = "outlets.chosen"
  static let customKey = "outlets.custom"
  static let onboardedKey = "outlets.onboarded"
  static let hiddenKey = OutletStore.hiddenKey
  static var mirroredKeys: [String] { settingKeys + [chosenKey, customKey, onboardedKey, hiddenKey] }
  /// Read articles: a short fingerprint of each link → when it was read.
  static let readKey = "cloud.read"
  static let topicsKey = "cloud.topics"
  /// This device has joined what's in iCloud once (its own choices merged in, not overwritten).
  #if PLUS
  /// newnew+ reads newnew's own store (same team, its entitlements). The first time, newnew's
  /// outlets, own feeds and topics replace newnew+'s own, which never go up over them. A key of
  /// its own: newnew+ had joined an empty store of its own before.
  private static let joinedKey = "cloud.joined.newnew"
  #else
  private static let joinedKey = "cloud.joined"
  #endif
  /// Reads older than this are let go (articles go after 72 hours).
  static let keepReads: TimeInterval = 4 * 24 * 3600

  /// Link → fingerprint, so stored articles aren't hashed again on every change.
  @ObservationIgnored private var fingerprints: [String: String] = [:]
  /// Each synced setting as this device last wrote it to, or took it from, iCloud (missing: none).
  /// Only a setting that differs from this was changed here and is written; any other difference
  /// is news from another device waiting to be applied, never something to write over.
  @ObservationIgnored private var known: [String: Any] = [:]
  /// True while settings from iCloud are being written here. `UserDefaults.didChangeNotification`
  /// arrives inside each `set`, so without it the first setting taken made `pushSettings` write
  /// this device's old values of the rest back over the ones that had just arrived.
  @ObservationIgnored private var applying = false
  @ObservationIgnored private var wasSetUp = false

  func start(_ pipeline: FeedSyncPipeline) {
    self.pipeline = pipeline
    let center = NotificationCenter.default
    center.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: cloud, queue: .main) { note in
      let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
      MainActor.assumeIsolated { CloudSync.shared.received(keys) }
    }
    center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
      MainActor.assumeIsolated { CloudSync.shared.pushSettings() }
    }
    cloud.synchronize()
    wasSetUp = isSetUp
    join()
    remember(Self.mirroredKeys)
    refreshWaiting()
    Task { await refreshAccount() }
  }

  /// Back in the app: what changed elsewhere while it was away, in case its notice was missed.
  func foreground() {
    guard pipeline != nil else { return }
    cloud.synchronize()
    received(Self.mirroredKeys + [Self.readKey, Self.topicsKey])
    Task { await refreshAccount() }
  }

  /// Notes the settings as they are here as what iCloud and this device agree on.
  private func remember(_ keys: [String]) {
    let defaults = UserDefaults.standard
    for key in keys { known[key] = defaults.object(forKey: key) }
  }

  /// What another device left in iCloud, counted for onboarding's offer.
  func refreshWaiting() {
    guard !isSetUp, cloud.bool(forKey: Self.onboardedKey),
      let chosen = cloud.array(forKey: Self.chosenKey) as? [String], !chosen.isEmpty
    else { waiting = nil; return }
    waiting = (chosen.count, Self.topics(cloud.data(forKey: Self.topicsKey)).count)
  }

  /// Onboarding's "Use them": this device takes the outlets, own feeds, categories, topics, look
  /// and reads from iCloud, and is set up.
  func adoptFromCloud() {
    let defaults = UserDefaults.standard
    applying = true
    for key in Self.mirroredKeys {
      if let value = cloud.object(forKey: key) { defaults.set(value, forKey: key) }
    }
    applying = false
    remember(Self.mirroredKeys)
    wasSetUp = isSetUp
    waiting = nil
    if let pipeline { pipeline.replaceTopics(with: Self.topics(cloud.data(forKey: Self.topicsKey))) }
    outletsArrived(force: true)
    applyReads()
  }

  // MARK: Joining

  /// The first time on this device: what's in iCloud and what's here are put together, then
  /// written back, so neither device loses what it had.
  private func join() {
    let defaults = UserDefaults.standard
    guard !defaults.bool(forKey: Self.joinedKey) else {
      received(Self.mirroredKeys + [Self.readKey, Self.topicsKey])
      return
    }
    // Settings and outlets: iCloud's when it has them (another device came first), else this
    // device's. Own feeds from both.
    var outletsChanged = false
    applying = true
    for key in Self.mirroredKeys {
      // Not set up yet: outlets wait for onboarding's offer.
      if !isSetUp, Self.outletKeys.contains(key) { continue }
      #if PLUS
      // newnew's own feeds replace newnew+'s (below, with the other settings).
      let mergesFeeds = false
      #else
      let mergesFeeds = true
      #endif
      if key == Self.customKey, mergesFeeds {
        let merged = Self.feeds(cloud.data(forKey: key)) + Self.feeds(defaults.data(forKey: key))
        var seen = Set<String>()
        let union = merged.filter { seen.insert($0.url).inserted }
        let data = try? JSONEncoder().encode(union)
        if union.count != Self.feeds(defaults.data(forKey: key)).count { outletsChanged = true }
        defaults.set(data, forKey: key)
        cloud.set(data, forKey: key)
      } else if let value = cloud.object(forKey: key) {
        if key == Self.onboardedKey, defaults.bool(forKey: key) { continue }
        if !Self.same(value, defaults.object(forKey: key)) {
          defaults.set(value, forKey: key)
          if key == Self.chosenKey || key == Self.onboardedKey || key == Self.hiddenKey { outletsChanged = true }
        }
      } else if let local = defaults.object(forKey: key) {
        cloud.set(local, forKey: key)
      }
    }
    applying = false
    if outletsChanged { outletsArrived() }
    // Reads and topics: both devices'.
    var reads = cloudReads()
    for (url, time) in ReadLedger.seenTimes { reads[fingerprint(url)] = max(reads[fingerprint(url)] ?? 0, time) }
    writeReads(reads)
    applyReads()
    if let pipeline {
      #if PLUS
      if let data = cloud.data(forKey: Self.topicsKey) {
        pipeline.replaceTopics(with: Self.topics(data))
      } else {
        pushTopics()
      }
      #else
      let remote = Self.topics(cloud.data(forKey: Self.topicsKey))
      pipeline.mergeTopics(remote)
      pushTopics()
      #endif
    }
    defaults.set(true, forKey: Self.joinedKey)
  }

  // MARK: From this device

  /// After any setting changed here: the synced ones changed here go to iCloud.
  func pushSettings() {
    guard !applying else { return }
    let defaults = UserDefaults.standard
    let setUp = isSetUp
    // Onboarding just finished: this device's choice goes up whole.
    let justSetUp = setUp && !wasSetUp
    wasSetUp = setUp
    for key in Self.mirroredKeys {
      // Not set up yet: nothing chosen here may write over another device's choice.
      if !setUp, Self.outletKeys.contains(key) { continue }
      let local = defaults.object(forKey: key)
      let changedHere = !Self.same(local, known[key]) || (justSetUp && Self.outletKeys.contains(key))
      known[key] = local
      guard changedHere, !Self.same(local, cloud.object(forKey: key)) else { continue }
      if let local { cloud.set(local, forKey: key) } else { cloud.removeObject(forKey: key) }
    }
  }

  /// Articles read here (a story opened, swiped past in Catchup).
  func read(_ urls: [String], at time: Date = .now) {
    guard !urls.isEmpty else { return }
    var reads = cloudReads()
    let stamp = time.timeIntervalSince1970
    for url in urls { reads[fingerprint(url)] = max(reads[fingerprint(url)] ?? 0, stamp) }
    writeReads(reads)
  }

  /// The topics as they are here, after one was added or removed.
  func pushTopics() {
    guard let pipeline else { return }
    let topics = ((try? pipeline.context.fetch(FetchDescriptor<SemanticTopic>(sortBy: [SortDescriptor(\.createdAt)]))) ?? [])
      .map { SyncedTopic(phrase: $0.phrase, kind: $0.kindRaw, examples: $0.exampleHeadlines, keywords: $0.keywords, created: $0.createdAt) }
    cloud.set(try? JSONEncoder().encode(topics), forKey: Self.topicsKey)
  }

  // MARK: From another device

  private func received(_ keys: [String]) {
    let defaults = UserDefaults.standard
    var outletsChanged = false
    applying = true
    for key in keys where Self.mirroredKeys.contains(key) {
      // Not set up yet: onboarding offers them instead (`waiting`).
      if !isSetUp, Self.outletKeys.contains(key) { continue }
      // Nothing in iCloud (signed out, another account, not downloaded yet) never empties a
      // setting here: no outlets chosen would mean nothing is read.
      guard let value = cloud.object(forKey: key) else { continue }
      // A device that has been set up stays set up.
      if key == Self.onboardedKey, value as? Bool != true { continue }
      known[key] = value
      guard !Self.same(value, defaults.object(forKey: key)) else { continue }
      defaults.set(value, forKey: key)
      if Self.outletKeys.contains(key) { outletsChanged = true }
    }
    applying = false
    if outletsChanged { outletsArrived() }
    refreshWaiting()
    if keys.contains(Self.readKey) {
      applyReads()
      keepOwnReads()
    }
    // No topics in iCloud yet is not "every topic removed".
    if keys.contains(Self.topicsKey), let pipeline, let data = cloud.data(forKey: Self.topicsKey) {
      pipeline.replaceTopics(with: Self.topics(data))
    }
  }

  /// Reads are one value in iCloud, and the last device to write it wins: reads made here that
  /// another device's write left out go back in.
  private func keepOwnReads() {
    let cutoff = Date.now.timeIntervalSince1970 - Self.keepReads
    var reads = cloudReads()
    var missing = false
    for (url, time) in ReadLedger.seenTimes where time > cutoff {
      let key = fingerprint(url)
      if (reads[key] ?? 0) < time { reads[key] = time; missing = true }
    }
    if missing { writeReads(reads) }
  }

  private func outletsArrived(force: Bool = false) {
    let store = OutletStore.shared
    let before = store.selection.union(store.customFeeds.map(\.title))
    let hiddenBefore = store.hiddenPillars
    store.reload()
    let after = store.selection.union(store.customFeeds.map(\.title))
    guard force || before != after || hiddenBefore != store.hiddenPillars, let pipeline else { return }
    if force { Task { await pipeline.applyOutletChoice(added: true) }; return }
    let added = !after.subtracting(before).isEmpty || !hiddenBefore.subtracting(store.hiddenPillars).isEmpty
    Task { await pipeline.applyOutletChoice(added: added) }
  }

  /// What's been read on any device, applied to the articles stored here; also after each sync,
  /// for articles this device has only now fetched.
  func applyReads() {
    guard let pipeline else { return }
    let reads = cloudReads()
    guard !reads.isEmpty else { return }
    let articles = (try? pipeline.context.fetch(FetchDescriptor<ArticleItem>(predicate: #Predicate { !$0.isRead }))) ?? []
    var times: [String: Double] = [:]
    for article in articles {
      if let time = reads[fingerprint(article.url)] { times[article.url] = time }
    }
    guard !times.isEmpty else { return }
    pipeline.markRead(times)
  }

  // MARK: Storage

  private func cloudReads() -> [String: Double] {
    (cloud.dictionary(forKey: Self.readKey) as? [String: Double]) ?? [:]
  }

  private func writeReads(_ reads: [String: Double]) {
    let cutoff = Date.now.timeIntervalSince1970 - Self.keepReads
    cloud.set(reads.filter { $0.value > cutoff }, forKey: Self.readKey)
  }

  /// The first 9 bytes of the link's SHA-256, as 12 characters: a week of reading stays well
  /// under iCloud's 1 MB for the whole store.
  private func fingerprint(_ url: String) -> String {
    if let known = fingerprints[url] { return known }
    let digest = SHA256.hash(data: Data(url.utf8))
    let short = Data(digest.prefix(9)).base64EncodedString()
    fingerprints[url] = short
    return short
  }

  private static func feeds(_ data: Data?) -> [CustomFeed] {
    data.flatMap { try? JSONDecoder().decode([CustomFeed].self, from: $0) } ?? []
  }

  private static func topics(_ data: Data?) -> [SyncedTopic] {
    data.flatMap { try? JSONDecoder().decode([SyncedTopic].self, from: $0) } ?? []
  }

  private static func same(_ a: Any?, _ b: Any?) -> Bool {
    switch (a, b) {
    case (nil, nil): true
    case (let a?, let b?): (a as AnyObject).isEqual(b)
    default: false
    }
  }
}

/// A followed or muted topic as iCloud keeps it; its vectors are made again on each device.
nonisolated struct SyncedTopic: Codable, Hashable, Sendable {
  var phrase: String
  var kind: String
  var examples: [String]
  var keywords: [String]
  var created: Date

  var key: String { kind + "|" + phrase }
}
