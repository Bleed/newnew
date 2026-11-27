import SwiftData
import SwiftUI

/// Topics you follow (raised to the top of the feed) and topics you mute (hidden), plus
/// feed time-window, alert settings, and publisher/privacy disclosures.
struct TopicsSheet: View {
  @Environment(FeedSyncPipeline.self) var pipeline
  @Environment(\.dismiss) var dismiss
  @Query(sort: \SemanticTopic.createdAt, order: .reverse) var topics: [SemanticTopic]
  @Query var clusters: [StoryCluster]
  @State var kind: TopicKind
  @State private var phrase = ""
  @State private var isAdding = false
  /// The topic being added and where it is.
  @State private var pending: String?
  @State private var step: TopicStep = .examples
  @FocusState private var fieldFocused: Bool

  init(kind: TopicKind = .follow) {
    _kind = State(initialValue: kind)
  }

  static let suggestions: [TopicKind: [String]] = [
    .follow: ["Climate", "Artificial intelligence", "Space", "Design", "Formula 1", "Architecture"],
    .mute: ["Celebrity gossip", "Football transfers", "Crypto", "Royal family", "Reality TV", "Horoscopes"],
  ]

  var shown: [SemanticTopic] { topics.filter { $0.kind == kind } }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          // One line, one colour: what this sheet is for.
          Text("Follow and mute topics")
            .font(.largeTitle.weight(.regular))
            .tracking(-0.6)
            .foregroundStyle(Swiss.ink)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, 4)

          Picker("Topics", selection: $kind.animation(.snappy(duration: 0.2))) {
            Text("Following").tag(TopicKind.follow)
            Text("Muted").tag(TopicKind.mute)
          }
          .pickerStyle(.segmented)
          .labelsHidden()

          field

          let unused = (Self.suggestions[kind] ?? []).filter { s in !topics.contains { $0.phrase.caseInsensitiveCompare(s) == .orderedSame } }
          if !unused.isEmpty {
            FlowLayout(spacing: 8) {
              ForEach(unused, id: \.self) { suggestion in
                Button {
                  Task { await add(suggestion) }
                } label: {
                  Label(suggestion, systemImage: "plus")
                }
                .buttonStyle(.swissSecondary)
                .disabled(isAdding)
              }
            }
          }

          if !shown.isEmpty || pending != nil {
            Eyebrow(kind == .follow ? "Following" : "Hidden now").padding(.top, 10)
            if let pending { PendingTopicRow(phrase: pending, step: step) }
            ForEach(shown) { topic in
              TopicRow(topic: topic, matches: matchCount(topic)) {
                withAnimation(.snappy) { pipeline.remove(topic) }
              }
            }
          }

          OutletSettings().padding(.top, 10)

          FeedWindowSettings().padding(.top, 10)

          LookSettings().padding(.top, 10)
          ReadStoriesSettings().padding(.top, 10)
          RankingSettings().padding(.top, 10)

          BackgroundRefreshSettings().padding(.top, 10)

          AlertSettings().padding(.top, 10)

          ICloudSettings().padding(.top, 10)

          Text(explanation)
            .font(.footnote)
            .foregroundStyle(Swiss.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)

          LegalFooterSection().padding(.top, 12)
        }
        .padding(.horizontal, Swiss.pageInset)
        .padding(.bottom, 32)
      }
      .swissCanvas()
      .swissNavigationTitle("Topics")
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done", systemImage: "checkmark") { dismiss() }
        }
      }
    }
    .tint(Swiss.ink)
  }

  var field: some View {
    HStack(spacing: 10) {
      TextField(kind == .follow ? "A topic, like “electric cars”" : "A topic, like “election polls”", text: $phrase)
        .font(.body)
        .focused($fieldFocused)
        .submitLabel(.done)
        .onSubmit { Task { await add(phrase) } }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Swiss.tile, in: Capsule())
      if isAdding {
        DotChip(step.chip, label: step.detail)
      } else {
        Button(kind == .follow ? "Follow" : "Mute") { Task { await add(phrase) } }
          .buttonStyle(.swissPrimary)
          .disabled(phrase.trimmingCharacters(in: .whitespaces).isEmpty)
      }
    }
  }

  func matchCount(_ topic: SemanticTopic) -> Int {
    clusters.filter { (topic.kind == .follow ? $0.followedBy : $0.mutedBy) == topic.phrase }.count
  }

  var explanation: String {
    let effect = kind == .follow ? "raised to the top of Today" : "hidden"
    let action = kind == .follow ? "follow" : "mute"
    return IntelligenceService.isAvailable
      ? "Each topic is turned into a few example headlines and telling words on this \(UIDevice.current.model). Stories that use those words and read like the examples are \(effect). Long-press a story to \(action) stories like it."
      : "\(IntelligenceService.unavailableReason), so topics match stories that use their own words. Long-press a story to \(action) stories like it."
  }

  func add(_ text: String) async {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !isAdding, !text.isEmpty else { return }
    fieldFocused = false
    withAnimation(.snappy) {
      isAdding = true
      pending = text
    }
    await pipeline.addTopic(text, kind: kind) { step = $0 }
    withAnimation(.snappy) {
      isAdding = false
      pending = nil
    }
    step = .examples
    phrase = ""
  }
}

/// A topic being added: shown at once, with what's happening, so the wait reads as work.
struct PendingTopicRow: View {
  let phrase: String
  let step: TopicStep

  var body: some View {
    HStack(alignment: .center, spacing: 12) {
      VStack(alignment: .leading, spacing: 4) {
        Text(phrase).font(.body.weight(.medium)).lineLimit(2)
        Text(step.detail)
          .font(.footnote)
          .tileSecondary()
          .contentTransition(.opacity)
          .animation(.easeOut(duration: 0.2), value: step.detail)
      }
      Spacer(minLength: 0)
      ProgressView().tint(Swiss.ink)
    }
    .padding(14)
    .tile(.plain, radius: 16)
    .transition(.opacity.combined(with: .move(edge: .top)))
    .accessibilityElement(children: .combine)
  }
}

struct TopicRow: View {
  let topic: SemanticTopic
  let matches: Int
  var remove: () -> Void

  var summary: String {
    switch (topic.kind, matches) {
    case (.follow, 0): "Nothing today yet"
    case (.follow, _): "\(matches) \(matches == 1 ? "story" : "stories") today"
    case (.mute, 0): "Nothing hidden today"
    case (.mute, _): "Hides \(matches) \(matches == 1 ? "story" : "stories")"
    }
  }

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      VStack(alignment: .leading, spacing: 4) {
        Text(topic.phrase).font(.body.weight(.medium)).lineLimit(2)
        Text(summary)
          .font(.footnote)
          .tileSecondary()
        if !topic.keywords.isEmpty {
          Text(topic.keywords.joined(separator: " · "))
            .font(.caption)
            .tileSecondary()
            .lineLimit(1)
        }
      }
      // One item: "Climate, 5 stories today, storm surge, coastal erosion"; Remove stays apart.
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(([topic.phrase, summary] + topic.keywords).joined(separator: ", "))
      Spacer(minLength: 0)
      Button("Remove \(topic.phrase)", systemImage: "xmark", action: remove)
        .buttonStyle(.roundIcon)
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .tile(.plain, radius: 16)
  }
}

/// Outlets: how many are read, the full choice in a sheet, and your own feeds right here.
struct OutletSettings: View {
  @Environment(FeedSyncPipeline.self) var pipeline
  @State private var choosing = false
  var store = OutletStore.shared

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Eyebrow("Outlets")
      VStack(alignment: .leading, spacing: 12) {
        VStack(alignment: .leading, spacing: 3) {
          Text("Reading \(store.selection.count) of \(store.catalog.count) outlets").font(.body.weight(.medium))
          if !store.hiddenPillars.isEmpty {
            // Categories switched off, in filter-bar order.
            Text("Off: " + Pillar.allCases.filter { !store.shows($0) }.map(\.title).joined(separator: ", "))
              .font(.footnote.weight(.medium))
              .foregroundStyle(Swiss.ink)
          }
          Text("Change which outlets and categories newnew reads at any time. Removing one clears its articles from this \(UIDevice.current.model).")
            .font(.footnote)
            .tileSecondary()
            .fixedSize(horizontal: false, vertical: true)
        }
        Button("Choose outlets and categories") { choosing = true }.buttonStyle(.swissSecondary)
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .tile(.plain, radius: 16)
      AddFeedPanel { added in
        Task { await pipeline.applyOutletChoice(added: added) }
      }
      .padding(.top, 6)
    }
    .sheet(isPresented: $choosing) { OutletsSettingsView() }
  }
}

/// Read stories: they leave Today (default) or stay in place, greyed out.
struct ReadStoriesSettings: View {
  @AppStorage(ReadStories.key) private var readStoriesRaw = ReadStories.disappear.rawValue

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Eyebrow("Read stories")
      VStack(alignment: .leading, spacing: 12) {
        VStack(alignment: .leading, spacing: 3) {
          Text("After you've read a story").font(.body.weight(.medium))
          Text(readStoriesRaw == ReadStories.stay.rawValue
            ? "It stays where it is, greyed out, until new coverage makes it new again."
            : "It leaves Today until there's new coverage. The Read pill shows them again.")
            .font(.footnote)
            .tileSecondary()
            .fixedSize(horizontal: false, vertical: true)
        }

        HStack(spacing: 8) {
          ForEach(ReadStories.allCases) { option in
            let isSelected = readStoriesRaw == option.rawValue
            Button(option.label) {
              withAnimation(.snappy(duration: 0.2)) { readStoriesRaw = option.rawValue }
            }
            .buttonStyle(SelectablePillStyle(isOn: isSelected, fillsWidth: true))
            // Rebuilt when chosen: the style alone didn't always redraw its outline.
            .id(isSelected)
          }
        }
      }
      .padding(14)
      .tile(.plain, radius: 16)
    }
  }
}

/// Whether Apple Intelligence helps rank the news (`ImportanceSignals.ranksWithAI`): on by
/// default where it runs; the ranking works without it.
struct RankingSettings: View {
  @AppStorage(ImportanceSignals.aiKey) private var rankWithAI = true
  @Environment(\.modelContext) private var context

  var body: some View {
    let available = IntelligenceService.isAvailable
    VStack(alignment: .leading, spacing: 10) {
      Eyebrow("Ranking")
      Toggle(isOn: Binding(get: { rankWithAI && available }, set: { on in
        rankWithAI = on
        ImportanceSignals.shared.setRanksWithAI(on, context: context)
      })) {
        VStack(alignment: .leading, spacing: 3) {
          Text("Rank with Apple Intelligence").font(.body.weight(.medium))
          Text(available
            ? "After each refresh, Apple Intelligence on this \(UIDevice.current.model) judges how much the top news stories matter and moves them up or down. Without it, stories are ranked by how widely and how prominently they're covered."
            : "Needs Apple Intelligence. Stories are ranked by how widely and how prominently they're covered.")
            .font(.footnote)
            .tileSecondary()
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .toggleStyle(.swiss)
      .disabled(!available)
      .padding(14)
      .tile(.plain, radius: 16)
      if available && rankWithAI { RankingStatus() }
    }
  }
}

/// Whether Apple Intelligence has rated: "Rating the top stories…", "Rated 14 stories · 4 min
/// ago", or why not.
struct RankingStatus: View {
  var body: some View {
    let signals = ImportanceSignals.shared
    Group {
      if signals.isRating {
        Text("Rating the top stories…")
      } else if let run = signals.lastRun {
        if run.rated == 0 {
          Text("Apple Intelligence declined the latest stories, \(run.at.formatted(.relative(presentation: .named))). They're ranked by coverage.")
        } else {
          Text("\(signals.ratedNow) top \(signals.ratedNow == 1 ? "story" : "stories") rated, the latest \(run.at.formatted(.relative(presentation: .named))).")
        }
      } else {
        Text("Not rated yet: it runs after the next refresh.")
      }
    }
    .font(.footnote)
    .foregroundStyle(Swiss.muted)
    .fixedSize(horizontal: false, vertical: true)
    .padding(.horizontal, 14)
  }
}

/// Reading the news while the app is closed: Wi-Fi only (the default), Wi-Fi and mobile, or off.
/// Whether newnew keeps this device the same as the reader's others (`CloudSync`).
struct ICloudSettings: View {
  var body: some View {
    let on = CloudSync.shared.isAvailable
    VStack(alignment: .leading, spacing: 10) {
      Eyebrow("iCloud")
      VStack(alignment: .leading, spacing: 3) {
        Text(on ? "Same on every iPhone and iPad" : "Only on this \(UIDevice.current.model)").font(.body.weight(.medium))
        Text(on
          ? "Your outlets, own feeds, categories, topics, what you've read and the look follow you to every device signed in to your Apple Account."
          : "Sign in to iCloud in the Settings app to keep newnew the same on your iPhone and iPad.")
          .font(.footnote)
          .tileSecondary()
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .tile(.plain, radius: 16)
    }
  }
}

struct BackgroundRefreshSettings: View {
  // Own state, saved by hand: @AppStorage with this dotted key ("refresh.background") left the
  // pills out of date after a tap.
  @State private var raw = BackgroundRefresh.current.rawValue
  var setting: BackgroundRefresh { BackgroundRefresh(rawValue: raw) ?? .wifi }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Eyebrow("Background refresh")
      VStack(alignment: .leading, spacing: 12) {
        VStack(alignment: .leading, spacing: 3) {
          Text("Read the news while closed").font(.body.weight(.medium))
          Text(setting.detail)
            .font(.footnote)
            .tileSecondary()
            .fixedSize(horizontal: false, vertical: true)
        }
        HStack(spacing: 8) {
          ForEach(BackgroundRefresh.allCases) { option in
            let isSelected = raw == option.rawValue
            Button(option.label) {
              withAnimation(.snappy(duration: 0.2)) { raw = option.rawValue }
            }
            .buttonStyle(SelectablePillStyle(isOn: isSelected, fillsWidth: true))
            // Rebuilt when chosen: the style alone didn't always redraw its outline.
            .id(isSelected)
          }
        }
      }
      .padding(14)
      .tile(.plain, radius: 16)
    }
    // Re-plan the background task after the choice has landed, not inside the tap.
    .onChange(of: raw) {
      UserDefaults.standard.set(raw, forKey: BackgroundRefresh.key)
      Alerts.scheduleRefresh()
    }
  }
}

/// Edition window setting: how far back news is served in the feed (12h, 24h default, 48h, or 72h).
struct FeedWindowSettings: View {
  @AppStorage("newsWindowHours") private var newsWindowHours: Int = NewsWindow.h24.rawValue

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Eyebrow("Edition window")
      VStack(alignment: .leading, spacing: 12) {
        VStack(alignment: .leading, spacing: 3) {
          Text("News time span").font(.body.weight(.medium))
          Text("How far back stories are shown in Today. Weekly charts stay for two weeks.")
            .font(.footnote)
            .tileSecondary()
            .fixedSize(horizontal: false, vertical: true)
        }

        HStack(spacing: 8) {
          ForEach(NewsWindow.allCases) { option in
            let isSelected = newsWindowHours == option.rawValue
            Button(option.shortLabel) {
              withAnimation(.snappy(duration: 0.2)) { newsWindowHours = option.rawValue }
            }
            .buttonStyle(SelectablePillStyle(isOn: isSelected, fillsWidth: true))
            // Rebuilt when chosen: the style alone didn't always redraw its outline.
            .id(isSelected)
            .accessibilityLabel(option.menuLabel)
          }
        }
      }
      .padding(14)
      .tile(.plain, radius: 16)
    }
  }
}

/// Alerts: breaking news and new stories on followed topics. Both off until switched on; the
/// first one switched on asks for permission.
struct AlertSettings: View {
  /// Off in onboarding, whose step has its own heading.
  var showsHeading = true
  @AppStorage(Alerts.breakingKey) var breaking = false
  @AppStorage(Alerts.followingKey) var following = false
  @AppStorage(Alerts.pushStatusKey) var pushStatus: String?
  @State private var denied = false

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if showsHeading { Eyebrow("Alerts") }
      row("Breaking news", detail: "A story five or more outlets are covering within the hour. A few a day at most.", isOn: $breaking)
      if breaking, let pushStatus, !pushStatus.hasPrefix("on:") {
        // Why push isn't working, in CloudKit's words; selectable so it can be copied.
        Text(pushStatus)
          .font(.footnote)
          .foregroundStyle(Swiss.alert)
          .textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
      }
      row("Topics you follow", detail: "A new story on something you follow. Decided on this \(UIDevice.current.model); your topics stay on your devices and in your iCloud.", isOn: $following)
      if denied {
        Text("Notifications are off for newnew. Turn them on in Settings › Notifications.")
          .font(.footnote)
          .foregroundStyle(Swiss.alert)
      }
    }
  }

  func row(_ title: String, detail: String, isOn: Binding<Bool>) -> some View {
    Toggle(isOn: Binding(get: { isOn.wrappedValue }, set: { on in
      isOn.wrappedValue = on
      Task { await apply(on, isOn: isOn) }
    })) {
      VStack(alignment: .leading, spacing: 3) {
        Text(title).font(.body.weight(.medium))
        Text(detail).font(.footnote).tileSecondary().fixedSize(horizontal: false, vertical: true)
      }
    }
    .toggleStyle(.swiss)
    .padding(14)
    .tile(.plain, radius: 16)
  }

  func apply(_ on: Bool, isOn: Binding<Bool>) async {
    if on, !(await Alerts.requestPermission()) {
      isOn.wrappedValue = false
      denied = true
      return
    }
    denied = false
    Alerts.scheduleRefresh()
    await Alerts.updateSubscriptions()
  }
}

/// Publisher attribution, on-device privacy disclosure, and RSS opt-out notice.
struct LegalFooterSection: View {
  @Environment(\.openURL) private var openURL

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Eyebrow("Publishers & privacy")
      VStack(alignment: .leading, spacing: 8) {
        Text("newnew reads public RSS feeds, shows each outlet's headline with a very short extract, and links to the publisher for the full story. Headlines, pictures and names belong to their publishers.")
          .font(.caption)
          .tileSecondary()
          .fixedSize(horizontal: false, vertical: true)

        Text("Your topics, reading history and own feeds stay on your devices and in your own iCloud; Apple Intelligence reads stay on this \(UIDevice.current.model). newnew collects nothing about you.")
          .font(.caption)
          .tileSecondary()
          .fixedSize(horizontal: false, vertical: true)

        Button {
          if let url = URL(string: "https://newnew.news/privacypolicy") { openURL(url) }
        } label: {
          HStack(spacing: 4) {
            Text("Privacy policy")
            Image(systemName: "arrow.up.right")
          }
          .font(.caption.weight(.medium))
          .foregroundStyle(Swiss.ink)
        }
        .buttonStyle(.plain)
        .padding(.top, 2)

        Button {
          if let url = URL(string: "mailto:publishers@newnew.news?subject=Publisher%20RSS%20Inquiry") {
            openURL(url)
          }
        } label: {
          HStack(spacing: 4) {
            Text("Publisher inquiry or feed opt-out")
            Image(systemName: "arrow.up.right")
          }
          .font(.caption.weight(.medium))
          .foregroundStyle(Swiss.ink)
        }
        .buttonStyle(.plain)
        .padding(.top, 2)
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .tile(.plain, radius: 16)
    }
  }
}
