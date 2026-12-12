# Newnew

An iPhone news aggregator with $0 server cost: headlines and snippets from many outlets are grouped
into stories on the device, compared by Apple Intelligence on a tap, and always link out to the
publisher. We never store, rewrite or show full articles.

## Build

```bash
xcodegen generate
open Newnew.xcodeproj
```

iOS 26, Swift 6, default actor isolation `MainActor` (plain data types and pure math are marked
`nonisolated`). **Phone-first:** each iPhone fetches its chosen outlets' RSS feeds itself
(`FeedFetcher`); no news passes through a newnew server. `NEWNEW_FEED_URL` in `project.yml`
(https://newnew.news/index.json since build 65; builds ≤ 64 read https://bleed.github.io/newnew/,
so GitHub Pages keeps publishing outlets.json too; repo github.com/Bleed/newnew) only names the
folder that holds `outlets.json` (the outlets and their feed addresses). Both copies come from
`feeds.json` through `scripts/outlets.mjs`: the Action writes GitHub's, Cloudflare Pages' build
(`node ../scripts/build_site.mjs`) writes newnew.news's on every push. Set it empty to use
`Newnew/Resources/sample_news.json` instead (invented outlets; times moved up to "now").
Switching source clears stored articles (`storedSource` "phone-1" wiped what builds ≤ 32
downloaded). Feed health: https://bleed.github.io/newnew/status.json. Builds ≤ 32 read
index.json, which is no longer published: they show no new news.

## Release

```bash
Scripts/release.sh            # archive + export to build/release/iOS (nothing leaves the Mac)
Scripts/release.sh --upload   # the same, then upload to App Store Connect › TestFlight
```

Signs with the Apple Account in Xcode (team W533Y4V578, Mutiny AS). App Store Connect app:
"newnew: News, Grouped" (the name "newnew" was taken; the home-screen name is still newnew),
bundle ID com.svein.newnew, SKU newnew-ios. The build number lives in `project.yml`
(`CURRENT_PROJECT_VERSION`); `Newnew.xcodeproj` is generated and git-ignored, so a build number
or setting changed in Xcode is lost at the next `xcodegen generate` (which `release.sh` runs).
Builds 27 and 28 were archived from Xcode on 2026-10-25; bump past 28. Internal TestFlight
group "Team" gets every upload automatically. The icon must stay opaque (no alpha channel).

## newnew+ (private build)

A second target, `NewnewPlus` ("newnew+", "newnew plus" on the home screen, `com.svein.newnew.plus`, iOS 27), for the owner only:
never on the App Store (Xcode or internal TestFlight). It compiles the same `Newnew/` files
(minus `App/NewnewApp.swift`) plus `Plus/`, with the condition `PLUS`; differences sit in short
`#if PLUS` blocks (`OutletRules`, the pager's story page) and the public build compiles the
`#else` branch unchanged. Its story page reads every outlet's full text (`ArticleExtractor`,
the owner's own logins through a sign-in web view, never paywall tricks) and Apple
Intelligence writes one cited brief (`StoryWriter`, since 2026-12-12: headline, a 2–3 sentence short version, a verified quote, 3–5 key points, where outlets differ; no whole article or timeline, which made the phone warm. The device reads each article's opening, up to 2,400 characters shared out, in one pass, no note pass first; ~10 s in the Simulator: Private Cloud Compute first, which needs
the `com.apple.developer.private-cloud-compute` entitlement or the app crashes; the team's App ID
doesn't have it yet, so only Simulator builds carry it and compile `PCC`, devices write on the iPhone; else the
device model with permissive guardrails; `-plus.deviceOnly YES` forces the device). Speed: while it works a card floats at the foot of the page (`WorkCard`, nothing on the page moves; once written, or on opening a story written ahead, it says so for 6 s, then goes; a tap opens every step, `WorkSteps`: each article read and its length, Private Cloud Compute asked or declined, the story's word count); until the brief arrives the page shows the feeds' own words (the lead's intro where the short version goes, up to four other outlets' headlines and intros, repeats from sister sites left out, where the key points go); the answer streams onto the page as it's written; `StoryDesk` keeps one
writer per story for the visit and writes ahead, one at a time and after the story on screen:
the top two stories after each foreground sync and the next one in the pager, only on a cool
phone (`thermalState` nominal) outside Low Power Mode. More details (a tap below the brief, `StoryAnalyst`, not while the brief writes): one more pass over the articles' text (3,000 characters each on the device; live pages keep the paragraphs that share two words with the headlines) for each outlet's angle (news serif), what they agree on and where they differ (a tile), background, a timeline and what isn't known (grey), under the coverage spectrum; ~10–13 s in the Simulator, shown in the floating card as it goes (`AnalysisCard`: angles, agree, context, timeline, then how long it took), kept in `PlusCache` `.analyses`. The page also has the story's videos and episodes (`MediaFold`), the lead's `HeadlineCredit` and a "Read at <outlet>" pill, and a tapped picture opens the pictures full screen. This is newnew+ only: the public app keeps Rule 2. A sideways strip in a story
sets `PagerLock` so the pager doesn't turn the page. Plan:
docs/desk-plan.md. Build: `xcodebuild -scheme NewnewPlus`.

On the home screen it is "newnew plus", with newnew's icon in negative (black on white,
`Scripts/render-plus-icon.swift` inverts AppIcon's PNG). It shares newnew's iCloud key-value
store (`com.apple.developer.ubiquity-kvstore-identifier` = the team prefix + com.svein.newnew, in
`Plus/App/NewnewPlus-Device.entitlements` and the Simulator's entitlements), so `CloudSync`
keeps both apps on the same outlets, own feeds, categories, topics, reads and look. Its first
join (`cloud.joined.newnew`, under `#if PLUS`) lets newnew's outlets, own feeds and topics
replace newnew+'s own instead of merging them. No CloudKit or pushes. Internal TestFlight: `Scripts/release.sh --plus --upload`
(needs its own App Store Connect record, bundle ID com.svein.newnew.plus).

## Layout

| Path | What |
| --- | --- |
| `Newnew/Design` | Atelier CRM's look, copied: `Swiss` tokens and tiles, the 5×7 `DotMatrix` face, `Rebus` sentence top |
| `Newnew/Models` | SwiftData `ArticleItem`, `StoryCluster`, `SemanticTopic` (followed or muted); feed DTOs; `ClusterPerspectiveBrief` |
| `Newnew/Services` | `OnDeviceVectorEngine` (embeddings), `StoryClusterer`, `FeedSyncPipeline`, `IntelligenceService` (FoundationModels), `ImagePipeline` |
| `Newnew/Views` | Feed, story card, story detail with the brief, mute sheet, hero image |
| `github-scraper/` | Node job → `public/outlets.json`, `status.json`, `privacy.html`, breaking pushes; feeds in `feeds.json` |
| `.github/workflows/update_feed.yml` | Runs the job at :07 and :37 and deploys `public/` to GitHub Pages |

## Reading feeds (on the iPhone)

- `FeedFetcher` reads the chosen outlets' feeds (`OutletStore.chosenFeeds`), 12 at a time, each
  up to 1.5 MB (podcast feeds run to 20 MB; the newest episodes come first) and at most 60
  items, through a URLSession whose cache revalidates (ETag / Last-Modified). Same rules the
  server had: last 48 h (charts 14 days), 30 per news feed, 8 per light-pillar feed, 15 per
  light category with outlets taking turns (Technology uncapped), deduped by link and by outlet
  + headline, snippets ≤ 150 characters at a word, tracking parameters stripped, the feed's
  own picture as sent (no larger rendition swapped in: BBC's 976, Science X's 800 and YouTube's
  maxresdefault were dropped 2026-11-17), YouTube titles without channel tags, the channel
  feed's own thumbnail (`hqdefault`),
  podcasts with audio and length and no picture, for 7 days (most are weekly; the store keeps
  episodes 7 days too). Megaphone episodes have no page: their audio URL is the link. Items with
  no picture in the feed have none (nothing is taken from the article page since 2026-11-17).
- Measured in the Simulator: 95+ default feeds answer in ~6 s. Podcasts are off by default
  (each chosen on its own); without them a full refresh is a few MB.
- `FeedParser` (in Outlets.swift) is shared with own feeds (`CustomFeedReader`).
- Own feeds can be Bluesky and Mastodon accounts (`CustomFeedReader.socialFeed`): a profile
  link, "@name@instance", "instance/@name", "@name.bsky.social" or a custom-domain handle
  ("@nytimes.com", tried on Bluesky first, then as a YouTube handle) becomes the account's
  public RSS feed (bsky.app/profile/<handle>/rss, <instance>/@<name>.rss). Posts have no
  title: the first sentence stands in (`postTitle`: links dropped, "U.S."/"Dr." not taken as
  ends, cut near 110 characters). They keep the account's name ("@nytimes.com - The New York
  Times" → "The New York Times") and are never renamed after their site (`isSocial`).
  TikTok, Instagram and Threads have no public feeds; a reader can paste an RSS bridge's
  address like any feed.
- Own feeds are named after the site their articles link to (`CustomFeedReader.named`): the
  feed's title, or its part, when it names that site ("World | The Guardian" → "The Guardian",
  "NYT > Top Stories" → "NYT", initials count: "Financial Times" for ft.com); else the site's
  page name (og:site_name, application-name, the page title's part, never a bot-check page's)
  when it names the site or agrees with the feed's title ("Hacker News"); else the domain,
  capitalised ("ft.com" → "FT", "bbc.co.uk" → "BBC", "x.substack.com" → "X"). Existing feeds
  are checked once per launch when the outlet list refreshes.
- Podcasts: Listen (card, in brief, the story page's episodes) opens the episode in Apple
  Podcasts when the app is there: `PodcastLinks` finds the show by name in the iTunes Search
  API and the episode by its audio file's name (redirects stripped) or title, then opens
  podcasts.apple.com/podcast/id…?i=… as a universal link; otherwise it plays in newnew.
- Dot chips use pitch 1.4, the board's small size.
- `lastSyncAt` (UserDefaults) drives `hasALotToLoad` (nothing stored, or > 3 h since).
- Background refresh (`BackgroundRefresh`, Settings › Background refresh): Wi-Fi (default),
  Always, Off. The BGAppRefresh task (`Alerts.refreshTaskID`, every ≥ 30 min, iOS decides) and
  the sync a breaking push triggers both check `BackgroundRefresh.allowedNow()`: not Off, a
  network, not Low Data Mode, and not an expensive (mobile/hotspot) path unless Always.
  Estimate: a few MB a refresh with podcasts off, ~10–40 MB a day on Always.

## Server job (github-scraper)

- Publishes only `outlets.json` (each outlet: categories, kinds, `feeds` [url, category, kind,
  country, front], `front`), `status.json` (each feed's health), `importance.json` (the day's
  stories as words, link fingerprints and counts, scripts/importance.mjs) and `privacy.html`. No
  news. Node isn't installed on the Mac: the scripts can be tested with macOS's JavaScriptCore
  (`/System/Library/Frameworks/JavaScriptCore.framework/Versions/Current/Helpers/jsc`, imports
  and exports stripped, `readFile` for input).
- Breaking push: reads the news feeds' headlines in memory (not light pillars, videos or
  podcasts), finds stories many outlets report (alerts.mjs) and sends them via CloudKit. No
  publisher's headline leaves the job (2026-11-17): the record's `headline` field holds the
  story's three most telling words and the outlet count (`subject`, "Ukraine, Crimean, bridge ·
  7 outlets"). The iPhone may rewrite it (Alerts, push C).
  `alerts.json` keeps only the pushed stories' keywords and times (`PREVIOUS_ALERTS_URL`).
- After changing `feeds.json`, copy `public/outlets.json` to `Newnew/Resources/outlets.json`
  (pretty-printed) so a first launch offline has it. The app ignores a published list without
  feed addresses.

## Matching: measured, not the brief's numbers

The original brief said cosine 0.75 to cluster, 0.72 to mute and 0.80 for duplicates on
mean-pooled `NLContextualEmbedding` vectors. Measured on the sample, that doesn't work: any two
headlines score ≥ 0.89 raw, so everything would merge. What the code does instead:

- **Vectors are centred** (corpus mean subtracted, then normalised) before any comparison. Stored
  vectors are raw; `Vec.centred` is applied at use.
- **Clustering** (`StoryClusterer`): 0.9 × TF-IDF over lemmas (names from `NLTagger` count double)
  + 0.1 × centred embedding, pairs from the same outlet at half weight, average linkage,
  threshold **0.12**, 36 h window. A pair is only compared when it shares **2 telling words**
  (words ≤ 1.5 % of the day's articles use; a name counts as its words): one rare word had
  paired Dezeen's Dutch Design Week with a Dutch researcher's electric planes, and two common
  ones ("police", "dies") unrelated crime stories. On the 2026-10-25 feed (1,027 articles)
  that cut small stray groups from ~40 of 101 to a handful; requiring 3 words lost real
  stories (Musk/Starlink, the MotoGP washout). Tuned on a real run (897 articles): 161 multi-outlet stories,
  almost all single events. At 0.08 broad themes chained into 40-article blobs. The tiny sample
  splits one story at 0.12; that's expected. On the Mac it takes 0.6 s for 900 articles;
  embedding them takes ~9 s (first sync only).
- **Topics** (`SemanticTopic`, kind follow or mute): Apple Intelligence turns the phrase into 4
  example headlines + keywords, once, when it's added. What the person typed decides: all its
  words (less broad ones like "news", plural s optional) must appear, and in the headline that
  alone is a match. The model's keywords are close to random ("device, service, forum" for
  "Apple news", "jordan" for Space, invented drivers for F1), so one counts only as a name the
  feed ties to the typed words (capitalised mid-sentence in snippets, and used in articles that
  also use the typed words): it matches in the headline with cosine > 0.22. Either one only in
  the snippet needs cosine > 0.38 (passing mentions); cosine > 0.55 alone (contextual model)
  also matches. Meaning is a weak signal against the model's examples: real Apple stories
  scored −0.1 to 0.4, an unrelated Jordan story 0.37. A story matches when ≥ ⅓ of its
  articles do; muting wins over following. Tested with a temporary launch-argument probe on
  the live feed (Apple news, Space, electric cars, Ukraine).
- **Pillars** (`Pillar`, from the feed's category), in filter-bar order: Briefing (World,
  Science, Politics, US, Local, Data, news podcasts) 17 %, Business 8 %, Sports ("Sport") 11 %,
  Tech & Gear 13 %, Health 8 %, Entertainment 8 %, Music 6 %, Fashion & Style 8 %, Art & Design (art,
  design and architecture; "Art & Design") 8 %, Travel 7 %, Gaming 8 %, Lifestyle & Food 7 %.
  Sports, Health, Travel and Art & Design were added 2026-11-16 with new feeds (Skift, The
  Points Guy, STAT, Medical Xpress, Sky Sports, Yahoo Sports, CBS Sports, ArchDaily,
  designboom, The Art Newspaper, Hyperallergic, Colossal, Artnet News, Wallpaper*, and
  sections of The Guardian, BBC News, NYT and NPR); Dezeen, AD, It's Nice That, Design Milk and
  99% Invisible moved to Art & Design, Condé Nast Traveler to Travel. Travel and Art & Design
  are light categories in `FeedFetcher`; Sports and Health are news (kept whole). Music was
  added 2026-11-17 (a light category; its read compares coverage, like Entertainment): Guardian Music, NPR Music,
  Stereogum, NME, Consequence, Billboard, The Quietus; Pitchfork and Switched on Pop moved there
  (Rolling Stone's music feed has no pictures, BrooklynVegan and FACT had gone quiet). The
  scraper's `LIGHT_CATEGORIES` (kept out of breaking pushes) has every light category. Business
  was split from Briefing 2026-11-17 (its feeds: BBC, Guardian, NPR and NYT business, CNBC,
  MarketWatch, Bloomberg and CNBC videos; added Fortune, Forbes, Financial Times). It is hard
  news like Briefing (`Pillar.isHardNews`): several outlets to reach the top on All, can be
  breaking, kept whole by `FeedFetcher`, MARKETS lens in the spectrum. Outlets new
  to the list are never switched on for anyone (since 2026-11-17; before, they were switched on
  once for readers who had chosen): they wait, unchecked, in Settings › Outlets. After the Pillars
  comes the Podcasts & Video filter (`FeedFilter.media`): stories with an episode or a video,
  newest first, all as cards. A story's pillar is its articles'
  majority. On All, top stories are the pillars interleaved by share (smooth weighted
  round-robin, `FeedSections.balanced`), most important first within each; breaking news
  (`Alerts.isBreaking`) leads regardless. News reaches the top only with several outlets; a
  lighter pillar's single-outlet piece counts. Asked for "balanced by importance" over a strict
  round-robin (2026-10-25), since the user earlier wanted importance order. Fashion pictures
  are 4:5, cropped from the top; one picture per item, no galleries (removed, and the
  phone no longer collects gallery pictures, 2026-11-17). The story
  page's Apple Intelligence read follows `Pillar.briefMode`: perspective (news, needs several
  outlets), verdict (tech, entertainment, gaming: praised / criticised) or trend (fashion,
  lifestyle: the shift, names, why it matters, takeaways); the last two also run on one
  outlet, where "why it matters" can be the model's guess. `FeedFetcher` caps the lighter
  pillars (8 per feed; 15 per category, outlets taking turns; Technology uncapped by category)
  and leaves news whole, because the clusterer needs every outlet. The brief's suggested
  0.72 cosine clustering threshold was not adopted: the tuned 0.12 linkage above is stricter.
- **Outlets** (legal basis: the reader picks the sources; newnew shows headlines and short
  extracts and links out). First launch shows onboarding (`OnboardingView`, Figma page
  Onboarding · editorial, sketch B): calm and classic, the app's own parts, no lines. The
  loading board (`MiniDotBoard` via `RollingBoard`, "new" over "new" rolling in like the launch
  board) is the masthead: large on the welcome, small and still beside the progress dots on
  the steps. Each step: a serif headline (`OnboardingHeadline`, the news serif) and a grey
  line (`OnboardingDeck`). Welcome (three points in one tile, Begin); choose outlets (grouped
  by pillar, nothing checked to start (2026-11-17: the reader picks every outlet; Continue waits
  for one), a group's "All"/"None"; rows in a tile
  apart by space, no dividers, here and in Settings › Outlets); your own feed (`AddFeedPanel`
  without its hint); topics to follow (`OnboardingTopics`: the Topics sheet's suggestions as
  pills, + to follow, outlined with a tick once followed, or typed); how Today begins
  (Blocks or Dots, their real tops in small); staying up to date
  (background refresh and alerts, the Settings tiles); then the first edition
  (`FirstEdition`: the board large, looping until the first sync is done and at least 2.5 s,
  "Your first edition is being made."), and only then `finishOnboarding`. `OutletStore` keeps the choice (`outlets.chosen`,
  nil = not chosen yet = nothing is read; a reader onboarded before choices were stored keeps
  every outlet but the podcasts). No sync runs before onboarding's outlet choice: "Start
  reading" starts the first one and own feeds (`outlets.custom`) in UserDefaults.
  The catalog is `outlets.json` (each outlet's categories, kinds and feeds), with a bundled
  copy in Resources for an offline first launch. Only chosen outlets' feeds are fetched;
  `applyOutletChoice` deletes articles of outlets dropped and syncs when outlets were added.
  A whole category can be switched off in the same picker (a switch by each pillar's heading,
  onboarding and Settings; at least one stays on): `OutletStore.hiddenPillars`
  ("outlets.hiddenPillars", synced through iCloud) drops its feeds from `chosenFeeds` (from
  every outlet, e.g. The Guardian's sport), `applyOutletChoice` deletes its stored articles (own
  feeds kept), Today has no pill for it, and Top 10 doesn't name it QUIET. Own feeds are found and
  read on the iPhone (`CustomFeedReader`: a site's `<link rel="alternate">` or the usual
  paths; RSS and Atom), like every feed. Settings › Outlets has the same picker and the
  add-your-own panel. YouTube channels too: their feed's `yt:videoId` makes the items videos
  (Watch, play mark, `hqdefault` thumbnail), Shorts are skipped. In the EU YouTube puts a
  cookie-consent page before channel pages, so an @handle can't be looked up from the phone;
  newnew doesn't answer it, it asks for the channel ID (`UC…`, or a /channel/ link) and builds
  `feeds/videos.xml?channel_id=` from that. Each group in the picker suggests a few YouTube
  channels (`YouTubeSuggestions`, IDs checked 2026-10-29); checking one adds it as an own feed.
  Links open the publisher's app first (`LinkOpener`: universal links only, so YouTube, NYT,
  Guardian…), falling back to Safari inside newnew, never the Safari app: the root sets
  `LinkOpener.action` as the `openURL` handler (`presentInApp` shows an SFSafariViewController
  over whatever is up, sheets and the Top 10 reel included); the story page keeps its own
  in-window browser. Breaking push still covers all news outlets (the server job doesn't
  know a reader's choice).
- **Regions** (`RegionTagger`): a word list of places, people and institutions per region
  (Europe, US, Middle East, Asia). A story is in a region when ≥ ⅓ of its articles are. The
  filter bar is All, the pillars, then the topics you follow (`FeedFilter`, pinned while
  scrolling); choosing Briefing shows a row of regions, which narrow the news. A topic filter
  shows the stories that topic raised. There is no Local region (removed on request);
  local-news outlets still carry `country` from feeds.json.
- **Top edge of Today**: a page-coloured strip covers the status bar and toolbar area at every
  scroll position (scroll edge effect is off), so nothing shows behind the clock or buttons.
- **Filters on Today**: changing filter while the bar is pinned scrolls to `topHeight + 12` a
  frame later (and again 120 ms on if the bar didn't pin: the top's height changes with the
  filter), so the filter starts at its first story (ScrollPosition offsets count from the
  page top; scrolling to the pinned header itself is a no-op). The pill row keeps the chosen
  pill centred with `scrollPosition(id:)`, so its ForEach ids must be the filters' `raw`
  strings. A sideways swipe between filters was tried (2026-10-29) and removed: it didn't feel
  like the story pager, and measuring pill positions for it made the bar redraw endlessly.
- **Adding a topic** shows at once as a pending row ("Writing example headlines…", "Reading
  the examples…", "Matching today's stories…") while the field's dot chip rolls THINKING →
  LEARNING → MATCHING (`TopicStep`); matching holds the main actor, so the step is drawn first.
- **"Already read"** comes from cluster membership (`readAt`, `newSinceRead`), not a 0.80 cutoff.
- In the Simulator `NLContextualEmbedding` fails to compile its model (sandbox), so the engine
  falls back to `NLEmbedding.sentenceEmbedding`. Real devices use the contextual model.

## Ranking, media and the dot boards

- Top stories are ordered by `FeedSections.importance` (2026-11-27, signals in
  `ImportanceSignals`, Services/Importance.swift): breadth log(1 + general desks + ½ specialist
  outlets) (+0.15 when both; a general desk has a World/Politics/US/Local feed, `isGeneral`),
  or the server list's breadth × 0.9 when it sees the story wider; + 0.5·log(1 + front), the sum
  of each outlet's best front-page place (1 at the top of a feed in the editors' order, down to
  0.2 by the 13th; 0.6 for any place on a top-stories list sorted by time); + 0.6·log(1 + outlets
  in the last 2 h); + 0.25·log(articles per outlet, ≤ 3); + up to 0.2 for staying power (≥ 6 h
  and 2+ outlets in the last 6 h); times freshness (6 h half-life, floor 25 %), × 0.4 once read
  with nothing new, × 0.6–1.5 for Apple Intelligence's 1–5 when on. One order for all
  stories, followed or not (a followed story only keeps its topic label); "In brief" is newest
  first. News reaches the top (and the Top 10) with 2+ own outlets or a server-list match
  (`isWidelyCovered`). On All, breaking news and then the most important stories, 3 in all
  (`FeedSections.leadCount`), lead before the pillars take turns (2026-11-27: with the pillars
  taking turns from the first card, the better ranking hardly showed).
- Front pages: feeds.json entries with `"kind": "front"` (BBC News top stories, ABC News, CBC,
  DW, NPR, The Japan Times) go to `outlets.json` as the outlet's `front` (older builds never see
  them as feeds), and `"front": true` marks feeds already listed in the editors' order (CNBC,
  Times of India, MarketWatch, ESPN, CBS Sports, BBC Sport). The phone reads the chosen
  outlets' (`OutletStore.chosenFronts`, `FeedFetcher.frontWeights`) alongside each sync.
  Checked 2026-11-27: those were the curated ones; most outlets' "top" feeds are just newest
  first. No NO_MINING outlet's front page is used.
- The server's list (importance.json on GitHub Pages, `ImportanceSignals.listURL`, override
  `NEWNEW_IMPORTANCE_URL`): the day's stories from 3 outlets up, grouped around a centre
  article (`coherentStories`: an article joins only when it shares 3 rare words, or 2 in both
  headlines, with the centre; union-find over a day chained Spain's election, the EU budget and
  an airline's bankruptcy into one), each with its rare words, link fingerprints (SHA-256, 12 hex),
  outlets, general desks and front sum. No headlines. The phone matches a story by 2 shared
  links, or 1 and 2 words, else 3 of its 6 rarest words within 36 h; each server story boosts
  only its best match here (`prepare`: the phone had kept Nvidia's pieces apart and all four
  climbed). Measured on the live feed with 5 outlets: Zelensky's Trump–Putin remark (1 outlet
  here, 8 desks there) went from 9th to 1st.
- Apple Intelligence rates the top 20 news stories 1–5 after a sync with the app open
  (`ImportanceSignals.rateTopStories`, `IntelligenceService.importance`; kept 3 h unless coverage
  grows by half; one line per story from an outlet that allows AI), when Settings › Ranking ›
  "Rank with Apple Intelligence" (`rankWithAI`, on by default, synced through iCloud) is on; a
  line under the switch says how many are rated and when (`RankingStatus`). The model answers
  two plain questions, the story's kind (war … sport, `StoryKind`) and how far its consequences
  reach (`StoryReach`), and the app turns them into 1–5 (`GeneratedStoryTraits.importance`).
  Tried first, 2026-11-27 in the Simulator (Apple Intelligence runs there on this Mac): a direct
  1–5 gave nearly every story a 4; comparing 20 at once put a migrant-boat probe above Spain's
  election. Typed answers are refused for hard news even with the permissive guardrails, so it
  falls back to plain text ("KIND: … REACH: …"), parsed; 16 of 20 rated, about 4 declined.
- Feeds can be `"kind": "video"` (YouTube channel feed: `videoID`, HD thumbnail, Shorts
  skipped), `"podcast"` (`audioURL`, `audioSeconds`, no picture) or `"chart"` (`isChart`: shown
  whole on white, kept 14 days). Cards get "Listen · n min" (AudioPlayer, background audio, Lock
  Screen) and "Watch · outlet" (opens YouTube) pills. Lead article prefers written articles.
  On a story's page videos/episodes are always folded into one row under the headline
  ("4 videos, 1 podcast episode · On YouTube… · Show", `MediaFold`); opened, each links
  out. No in-page player.
- Hero images are 5:4. The small pills on a card share one height (`pillHeight()`).
- Launch and pull to refresh share one animation (`WordLoop`, `StackedWords`): a fine 4 pt dot
  board with a small "new" over "new"; first line rolls in, then the second, then they roll out
  in the same order, looping until loaded, always ending with both in. Pull to refresh
  (`dotRefreshable`) replaces the system spinner; for any sync the page opens a blank 96 pt band
  at its top with the small board 20 pt above its middle, and closes it after. The sentence top
  is lifted into the bar row (date level with the button's middle, `headerTop` −37) and drops
  below the band while it shows; 28 pt between it and the filters. The
  sentence top sits below the bar (figure 44 pt, words 17 pt). The launch
  sync waits until the launch board is gone; the board's dot field is an Equatable `DotGrid`
  drawn in two fills. Regions are tagged only for new articles (main-actor time).
  Keep loop state in an object: a ViewModifier's @State written from a task it started never
  reached the screen.

## Top 10 reel

- Replaces the Catchup reel (Figma page "Top 15 · sketch", sections "Top 15 reel · v5" to
  "v8"; v8 is what's built, then made Top 10 on 2026-11-16). Opened by the toolbar's story
  button (iPhone and iPad) and by the dot board's TOP 10 message; there is no filter pill. A cut, not
  the cover's slide up (`openTop`, `disablesAnimations`): the slide hid the entrances. Light or
  dark with the system. Code: `TopTenReel.swift` (`TopTen`, `TopTenReel`).
- `TopTen.make` builds the deck when it opens, from every story whatever the filter: the last
  36 h, not muted, no chart or media-only leads, at least 2 outlets, not read with nothing
  new. A pillar takes part only when one of its stories has 3+ outlets in the last 24 h; the
  others are named QUIET on the cover. Breaking first, then `FeedSections.importance` across
  pillars (no balancing), 10 at most. Each story's facts (outlets, breaking) are worked out
  once: `isBreaking` in the sort comparator re-sorted SwiftData articles thousands of times and
  took seconds. A story read before with news since comes back as "Back · N new" and shows
  what's new instead of "How it's told". Updates: podcast episodes (3), YouTube videos (2)
  and own-feed posts (3) since the reel was last finished (`top10.finishedAt`), a day at most.
- Pages: cover, stories, new episodes, videos and posts, Done. Cover and Done are Today's
  header at the same sizes (rebus 19 pt, `BlockRebusLine` delays 0 / 0.3 / 0.45 / 0.6):
  TOP10TOP10 flaps in from NEWNEW, DONEDONE from TOP10TOP10 (`BlockText.rollsFrom`, the same
  split-flap roll as Today's loader landing). Rebus numbers are mono in ink pills.
- A story slide is a front page: the publisher's picture across the full width and up to the
  top edge (the safe area + 200 to 360 pt; it gives up height only when the words need it),
  with a progressive blur (`TopBlur`: half of (the top safe area + 84 pt), full for its first
  half, then fading out; it ends near the Dynamic Island's bottom; material and a little page tint) only under the dot timer and the top line, the photo sharp below them (01/10 in a dot chip on ink, "Top 10 · Mon 16 Nov" in regular
  SF, close on glass); then the card's meta line (category, mono age, Developing or
  Back, the N SOURCES dot chip), Times 34 headline with its `HeadlineCredit`, the extract (2
  lines), `OutletPills`, two other outlets' headlines in columns 28 pt apart (no rules; one
  alone takes the width), and the More on this bar, a grey tile. Legal note: the picture
  covers at most about 40 % of the screen, never all of it. The blur is on a slide, not in a
  list row. The lead article is shared from More on this (`ShareLink` at the top right, on
  the PAUSED line) and from the story page's ••• menu, never from the slides (on request).
  Spacing follows `Rhythm` (see Look).
- The timer sits just under the Dynamic Island (the status bar is hidden), the top line 6 pt
  below the safe area. The timer is the dot face's own dots (`DotTimer`: pitch 1.4 snapped to whole pixels, like
  `DotText`): one run of dots per story and update page, two dots apart; the running page
  lights dot by dot, the next dot fading up with the time, the rest at 20 %. Its time lives in
  `ReelClock`, which only the timer reads: kept in the reel's state, it redrew every page 33
  times a second and stalled the entrances. A story stays 6 s plus a little for long text,
  10 s at most (`Entry.seconds`), updates 8 s. Tap right 65 % next, left back (on Done too),
  hold to pause, swipe up for More on this, down to close. Showing a story marks it read.
- More on this (a sheet; the timer waits): a quiet PAUSED dot chip; the read starts when the sheet
  opens (opening it is the tap Rule 2 asks for; cached after): the writing chip while it
  writes, then `BriefPanel`; the headline preview without Apple Intelligence or if it fails.
  The coverage spectrum sits above the read (a lens tapped narrows the outlet list); every
  outlet's headline with time and credit, Watch/Listen, then Continue, "Read at
  <lead outlet> ↗" (`LinkOpener`); Share at the top right. No Full story button: the sheet holds what the story page
  had. Done's still-developing rows still open the story page.
- Each page's contents arrive a beat after the page (`Arrives`), so the clock-timed entrances
  start on screen; then its parts rise in one after another (`entrance`, 0.07 s apart) and
  every dot-face chip plays its departures-board entrance (each page is a new view,
  `.id(index)`).
- Entrance timers (`BlockText`, `BlockRebusLine`, `DotText`, `BoardRollText`) end only when
  their sleep runs out: a cancelled `try? await Task.sleep` used to fall through and end the
  animation at once, which is why the reel showed TOP10TOP10 and its dot faces already landed.

## Loading board and alerts

- The full-screen loader waits for the sync, with its progress bar, on a first launch and on a
  big catch-up: the newest stored feed piece older than 3 h (`FeedSyncPipeline.hasALotToLoad`),
  at launch or on returning to the app. Otherwise it plays once and the sync runs behind the
  pull-down band. Test: launch with `-feedLastChunk <old run ID>` (argument domain).

- `LoadingBoard` (Design/DotMatrix.swift; Figma › Loading animation) replaces the launch board on
  every launch: a 28-column dot board with "new" over "new" rolling in. With stories stored it
  fades after 2 s (the launch sync waits 2.4 s so it can't hold the board up). On a first launch
  it shows `FeedSyncPipeline.phase`: outlets, then articles read, then stories, with the bottom
  row of dots as progress.
- Alerts (Services/Alerts.swift), off until switched on in Topics:
  1. Background refresh (`BGAppRefreshTask` "com.svein.newnew.refresh"): sync, then a local
     alert for new stories on followed topics, and for breaking stories while push isn't set
     up. Seen stories never alert; ≤ 3 per check, ≤ 8 a day.
  2. Breaking push: the scraper (scripts/alerts.mjs) finds stories from ≥ 5 outlets with ≥ 3
     articles in 45 min and writes a `Breaking` record to the CloudKit public database; the app's
     subscription makes Apple push it. ≤ 2 per run, 6 a day; state in public/alerts.json.
     The push carries words, not a headline (A). When it wakes the app (content-available), the
     app syncs if allowed, finds the story (its lead link, else most of the words) and replaces
     the delivered alert, quietly, with Apple Intelligence's line from the headlines this iPhone
     read (`IntelligenceService.alertSubject`), else its own lead headline
     (`Alerts.rewriteBreaking`, push C, 2026-11-17). One alert per story (2026-11-18, after a
     second push about Nvidia arrived as bare words): the server skips a story that shares two
     keywords, any article, or two of its subject words with the wider vocabulary (`context`) of
     one sent in 36 h (`sentBefore`); the iPhone drops a push whose story holds an article it
     alerted in the last day (`breaking.alertedLinks`). A push whose story this iPhone doesn't
     have becomes a short label from its words (`IntelligenceService.alertTopic`: every word
     kept, ≤ 6 words, no verb), else stays as sent. Rewriting works on devices (seen 2026-11-18);
     the Simulator can't run CloudKit pushes (Apple Intelligence does run there on this Mac, seen 2026-11-27).
- Push is on (set up 2026-10-24): container iCloud.com.svein.newnew (team W533Y4V578), the app
  builds with Newnew/App/Newnew-CloudKit.entitlements; `Breaking` (headline String, url String,
  outlets Int64) is deployed to Production. The scraper signs with a Production
  server-to-server key ("newnew scraper (GitHub Action)"; private key at
  ~/.newnew-cloudkit/eckey.pem, never committed), via GitHub variables `CLOUDKIT_CONTAINER`,
  `CLOUDKIT_ENVIRONMENT=production` and secrets `CLOUDKIT_KEY_ID`, `CLOUDKIT_PRIVATE_KEY`.
  Server keys belong to one environment: a Development test needs its own key.
- Breaking push first worked on 2026-10-28 (build 30). CloudKit refused every Production
  subscription with CKError 12 "attempting to create a subscription in a production container"
  until the subscription had been created once in **Development** (a Debug build run on a
  device from Xcode) and the schema was deployed again, even with "0 changes"; see Apple's
  CKSubscription docs. A Queryable index on `Breaking.recordName` was added on the way (harmless).
  Any new subscription type needs the same Development-first step. The app shows CloudKit's
  reason under the Breaking switch if a subscription fails (`Alerts.pushStatusKey`).
- iCloud sync (`CloudSync`, key-value store): a device not yet set up neither takes nor writes
  the outlet keys (chosen, own feeds, categories, onboarded); onboarding's welcome offers what
  another device left ("Your choices are in iCloud: N outlets…", "Use them" →
  `adoptFromCloud`, which also takes topics, reads and the look and skips onboarding).
  Settings and onboarding's last step show an iCloud tile (`ICloudSettings`); whether iCloud is
  on comes from CloudKit's account status (iCloud Drive's token said no with Drive off), or in
  the Simulator from the store having data. Tested 2026-11-17 on a fresh iPad install.
  Fixed 2026-11-22 (sync "didn't work" between set-up devices): `UserDefaults.didChangeNotification`
  fires inside each `set`, so while `received` applied the first incoming setting, `pushSettings`
  wrote this device's old values of the rest back over iCloud, reverting the other device too.
  Now `applying` mutes pushes while iCloud's values are written, and `known` (each setting as last
  written to or taken from iCloud) means only a setting changed here is pushed. A missing value in
  iCloud never empties a setting or the topics here; reads another device's write dropped are put
  back (`keepOwnReads`); `foreground()` re-checks the store on every return to the app. Checked
  with a harness and a Simulator launch only: the Simulators aren't signed in to iCloud, so
  cross-device sync still needs two real devices.
- SwiftData stays local (`ModelConfiguration(cloudKitDatabase: .none)`): with the iCloud
  entitlement it would otherwise try to sync and crash on launch (unique attributes).
- Feed performance: `FeedSections` works the sections out once per render. Computed
  properties re-run on every read froze the main thread for seconds with 400+ stories.

## Rules

1. No paid cloud or AI APIs. Apple frameworks only (`NaturalLanguage`, `Accelerate`,
   `FoundationModels`, `SwiftData`, `ImageIO`).
2. Bulk work (every article) uses only `NaturalLanguage` + `Accelerate`. `FoundationModels` runs
   on a tap, for one story or one topic, and its result is cached (`cachedPerspectiveBriefJSON`).
   Exceptions: a breaking alert's line (≤ 6 a day), written when the push wakes the app; and
   the ranking's 1–5 for the top 20 news stories after a sync, optional (Settings › Ranking).
3. Apple's default guardrails refuse much hard news ("May contain sensitive content" on riots,
   war). Briefs then retry with `.permissiveContentTransformations` (plain text in a SUMMARY/
   AGREE/DIFFER/ANGLE line format, parsed), and only then fall back to the headline preview with
   a note. Never show the raw model error.
4. Never read `SystemLanguageModel.default.availability` from a view body: it caused a redraw
   loop that froze the UI. Use `IntelligenceService.isAvailable` (cached, refreshed on foreground).
5. Wrap FoundationModels in `#if canImport(FoundationModels)` with the plain preview fallback.
6. News pictures go through `ImagePipeline` (`CGImageSourceCreateThumbnailAtIndex` at the shown
   size), never `AsyncImage` or `UIImage(data:)`. No blurs, shadows or live blend modes in rows.
   A picture that would be blown up more than 2.5× to fill its frame (read from its header,
   `ImagePipeline.maxUpscale`) is skipped and the card has no picture. Only the feed's own
   picture, as sent (2026-11-17, from the feed-terms review in docs/): no larger rendition, no
   picture from the article page. A picture stays with its own headline: a story is fronted by
   the newest article whose feed says its picture is at least 440 px wide (or doesn't say,
   `ArticleItem.hasGoodPicture`, `imageWidth` from media:content / media:thumbnail), never by
   another outlet's photo under the lead's headline (the Top 10 reel uses the lead's only).

## Legal care (review 2026-10-29; not legal advice)

- Per-outlet care from the feed-terms review (docs/feed-terms-review-2026-11-17.md), in
  `OutletRules` (Outlets.swift), 2026-11-17: `verbatim` outlets (Fox News, ESPN, ScienceDaily,
  Yahoo Sports, Engadget, TechCrunch, the Washington Post; their RSS terms forbid modifying the
  feed) show no description rather than a cut one; `noAI` outlets (Guardian, France 24, Al
  Jazeera, NYT and its podcasts, SCMP, Skift, The Points Guy, Future, Condé Nast, Penske,
  Hearst, Vox, Politico, Sky, The Hill, New Scientist, FT: 39 names) are left out of what Apple
  Intelligence reads (a story with only those gets the headline preview) and, as `NO_MINING`
  in alerts.mjs, out of the server's breaking detection; `noPictures` (BBC News, BBC Sport,
  ScienceDaily, the Washington Post) show no feed picture (their YouTube videos keep theirs); Al Jazeera links open
  in its app or Safari, never inside newnew (`safariHosts`). Keep the two lists in step.
- The privacy page (github-scraper/site/privacy.html) has a "For publishers" section: removal
  within 48 hours of a request to publishers@newnew.news, through `feeds.json`.

- newnew publishes no news: each iPhone reads the publishers' public feeds itself, like any RSS
  reader, and keeps extracts to 150 characters. Pictures are the publisher's own files.
- Photos are never full screen: the Top 10 reel's picture runs full width at the top of a story
  but covers at most about 40 % of the screen.
- The AI read is written on the reader's iPhone, never published by newnew; it is labelled as
  Apple Intelligence and can be hidden. A report option was tried and removed (2026-10-29).
- Coverage-spectrum badges describe, not judge: SPECIALIST PRESS, GENERAL NEWS, MANY DESKS.
- Privacy policy: lives at https://newnew.news/privacypolicy (the app links there, and so
  should App Store Connect). The text is github-scraper/site/privacy.html, also published with
  the outlet list at https://bleed.github.io/newnew/privacy.html as a copy.
- newnew.news (registered at GoDaddy; DNS on Cloudflare since 2026-11-18, nameservers
  elle/marvin.ns.cloudflare.com) is the Cloudflare Pages project "newnew-site", built from
  `github-scraper/site` (no build step) on every push to main: index.html (coming soon, Figma
  page "Website · newnew.news"), support.html (the App Store support URL, newnew.news/support),
  privacy.html, style.css, site.js (the NEWNEW block logo from `BlockFont`, its roll-in, the
  dot-face clock) and `_redirects` (/privacypolicy → privacy). The build writes `outlets.json`
  from `feeds.json` (git-ignored in site/). index.html shows Apple's App Store badge
  (hosted by Apple, toolbox.marketingtools.apple.com, never faded or recoloured) as a non-link with "Coming
  soon" (hover on desktop, tap on a phone: an ink board of its size shows COMING / SOON in the dot face, rolling in); at release wrap it in a link to apps.apple.com/app/id6826606642 and drop the "Coming soon".
- Mailboxes the app names: feedback@newnew.news, publishers@newnew.news.

## Look (from Atelier CRM)

- The name is lower case: "newnew" (home screen, prompts, accessibility). On the web
  (newnew.news, the privacy page) it is always NEWNEW, in capitals (2026-11-18); addresses
  stay lower case. The tab icon is favicon.svg: NEW over NEW in the block face, no frame, on
  transparent, ink in light mode and near-white in dark (its own prefers-color-scheme);
  favicon-32.png / favicon.ico are its dark-ink fallback; apple-touch-icon is the app icon.
- Icon: "new" over "new" in the dot face, reversed (near-white dots on black), from
  `Scripts/render-app-icon.swift`.
- Near-white page (#FAFAFA), grey tiles (#F1F1F1), black in dark mode; type carries contrast.
- Today's top is a small departures board (`NewsTop`, Figma: Explorations · header, C): one quiet
  tile with three dot-face rows, unlit dots at 7 %: the date (muted), the figure (every article
  on the page) and what's new ("18 NEW IN 17 STORIES"). Rows arrive as a departures board 0.12 s
  apart and changed values roll; the tile stops growing at xxxLarge text so rows fit. Under a
  dotted rule, inside the tile, `BoardMessageRows` shows the tap-through messages (TOP with the
  age in grey, TOP 10, read hidden, hidden by topics) in a small dot face (pitch 1.4) on two
  rows wrapped at words, with an ink arrow; they take turns every 7 s. Each message arrives as
  one departures board read left to right across both rows (`decodesOnChange` replays the
  entrance on new text; `decodeIndexOffset` lets row 2 and the grey age carry on row 1's cell
  count, so the line settles strictly in order). Note: DotText plays its entrance only once
  per view, so views inserted later skip it; keep the views and change their text instead.
  `DotFont.boardText` makes headlines drawable (accents, curly quotes, dashes). The one-sentence top (`OneSentenceTop`) is still used by the read
  summary at the end of a swipe run.
- iPad (universal app; iPad in every orientation, iPhone portrait only): with a regular width
  Today is a front page (`FrontPageView`, Figma: iPad & Duo › Front page with stories in an
  overlay): the top across two columns, the filter bar, then waterfall columns (three in
  landscape, two in portrait; each story goes to the shortest column by an estimated height,
  each column a `LazyVStack`), In brief at the top of the last. A story opens over the page in
  an overlay (about 90 % of the screen, up to 1120 × 1180 so portrait uses its height; the
  page colour to the sheet's edges, `presentationBackground`, no grey bands; the front page
  ghosts to 25 % behind it and behind the Top 10 card) holding `StoryPagerView`, which on
  iPad has Close, previous and next buttons and the arrow keys; the toolbar's Top 10 button opens
  the reel as a centred portrait card (a sheet, 430 wide, up to 900 tall; the reel gives its
  timer 22 pt of room when it has no top safe area), and a reel story opens in the overlay. The story page is two equal halves on wide windows, as on the open Duo (Figma: iPad & Duo · v2): the story on the left (picture, headline, updates, videos and episodes), how it's covered on the right (coverage spectrum, the read, the coverage list), each scrolling on its own, no rule between them; a lens tapped in the spectrum filters the list, hovering an angle highlights its
  outlet, and a publisher's page opens full width in the same window.
- The Apple Intelligence brief decodes HTML entities first, retries a declined story with the
  permissive guardrails (structured, then plain text with a forgiving parser) before the
  headlines-only preview, and always has each outlet's angle (its headline when the model
  gives none).
- Zen mode (Figma page Zen mode; Settings › Today, `TodayMode`, key "todayMode"): Today opens
  as an edition instead of the feed (`EditionView`). `Edition` makes one at 07:00 and 18:00
  (`Edition.slot`), once the feed has been read: the most covered stories since the previous
  edition (an hour's overlap), ranked by how many outlets have them, at least two, at most
  three per section, muted topics, charts and media-only stories out, capped at
  `editionSize` (5/10/15, default 10). A story you've read comes back only with three or more
  new articles since ("Back"). It's kept in UserDefaults ("edition.current") with your place,
  so it doesn't change while you read. Cover ("Ten stories, then you're done.", the first four
  listed), one story at a time (`EditionReader`: progress dots, a "3 OF 10" dot chip, the story
  card, Next story / Read, swipe; each counts as read when you move on), then `EditionEnd`
  ("You're caught up." and when the next edition comes). "Show everything instead" shows the
  feed for this visit. "Edition ready" schedules local notifications at both times; breaking
  alerts are off while Today opens as an edition (`Alerts.breakingOn`).
- Settings › Look (`TopLook`, key "topLook", in TopFaces.swift) picks Today's top: Rebus or Dots (`TopLook.offered`; labels only, the stored values
  stay "blocks" and "mixed", so the code still says Blocks and Mixed;
  Dots, the board above, is kept in code but no longer offered, and a stored "dots" or "lcd"
  reads as Mixed, 2026-11-17). Mixed (`NewsTop.mixed`, Figma › Explorations · Dots top, B1: the block as in Blocks; the day
  and the time in grey as quiet dot chips over it, what it counts in a quiet chip and "219 IN
  ALL" in an ink chip under it, pitch 1.8; the Blocks messages in the board's message panel,
  `BoardMessageRows`, whose arrow hides for UPDATED) or Blocks (the default;
  every page with Today's kind of top follows the look through `LookTop`: the Top 10 cover and
  Done, and the full-screen loader; Mixed sets the first rebus line as quiet dot chips and
  the rest as small dot rows in one panel, like Today's message panel (a list such as QUIET
  in grey); Dots puts it all on one board tile, figure
  "TOP 10" / "DONE"; sketches for Dots with the Blocks messages and for the block with the dot
  face around it: Figma › Explorations · Dots top) (Figma V, with the rebus of AE: what's new, "32 NEWNEW" ("NEWNEW" when nothing arrived
  since you last looked; without articles DONE NEWNEW when all is read, GET NEWNEW while
  syncing, ZZZ NEWNEW otherwise), in `BlockText`, always the same full block (a third taller
  than "00 NEW" across a phone column, 50 % taller again across a wide iPad column; longer
  words condensed, shorter ones widened, slits kept one thickness), no tile; around it one-size SF Mono rebus lines, `BlockRebusLine`: FRI [30] (OCT)
  clock 20:24 above, IN (26) STORIES stack [39] under it, then `BlockMessageRow`: the speaking
  head, the message's words (numbers in filled pills, cut to two lines), the age in a corner
  bracket, the arrow pill; messages take turns every 7 s: the top story; the newest episode or
  video of the last day (headphones or play sign, the show, its length or age; a tap plays or
  opens it); and UPDATED [7M AGO] with the clock, no arrow. No catchup, nothing about what's
  hidden). Blocks arrive like the dot face: cells 0.025 s
  apart roll through random blocks every 0.06 s and settle left to right. The rebus lines
  arrive the same way, in reading order (day, block, count at 0.3 s, message at 0.6 s): each
  character rolls through 4 random ones, pills and glyphs pop in (0.6 → 1 over 0.18 s), the
  age's bracket draws itself, the arrow slides into its pill; a new message replays it at once.
- Feed titles and summaries go through `CustomFeedReader.plain`, which also decodes numbered
  entities some feeds encode twice ("Google&#8217;s"); stored titles are rewritten on the next sync.
- The story page's headline is plain text; the "Headline from X ↗" pill under it is the link
  (a headline button caught swipes).
- News headlines are Times New Roman (`Swiss.headline`), everywhere a headline appears; all
  other text stays SF.
- SF Mono for figures, only Light or Regular, never heavier.
- The 5×7 dot face only inside pills, chips and panels, never loose and never for warnings.
- All dot-face text (chips, pills, figures) arrives as a departures board, from Figma
  "Motion · Today board" (`DotText.pixelsIn`): unlit dots faintly visible (7 %), cells start
  0.025 s apart left to right, each rolls through random glyphs every 0.06 s for
  4 + 0.4 × index steps and settles, dot rows rippling 0.012 s apart; once on screen and after
  the launch board. Later value changes still roll. Not on the loading boards.
- Signals: mint pill = attention ("Developing", "2 new"), red dot and words = act now. Rare.
- Quiet grey pills for outlets (`Swiss.quietFill`: ink 7 % in light, white 15 % in dark, where
  7 % all but vanished; every quiet pill, chip and round button uses it); one black pill per
  screen for the main action.
- Type scale (design pass 2026-10-28): headlines 34 (story page, reel), 24 (cards, receipt),
  20 (brief and coverage rows). Text weights regular, medium for emphasis; no semibold or bold.
  Every size is a text style (scales with the text-size setting), mono at `.caption` or
  `.caption2` at the smallest, never a fixed point size.
- Spacing is four steps, `Rhythm` (Swiss.swift), everywhere: tight 6 inside a block (a
  headline and its credit, a meta line and its title), beat 12 between blocks (picture, meta,
  headline, extract, pills; tiles in a list), row 18 between items of a plain list, section
  28 between sections (Today's In brief, each part of the story page, the reel's parts). A
  card's Listen / Watch pills wrap on in the outlet pills' row (`OutletPills { … }`). Meta
  lines: the name in footnote medium, the age in `Swiss.smallFigure`.
- Controls: `.swissPrimary` / `.swissSecondary` for actions (the reel is dark, so its primary
  shows white). `SelectablePillStyle` for choices: an ink outline means "selected", never an
  action. `.roundIcon` for close and remove (32 pt circle, 44 pt touch area). Small pills use
  `pillHeight()`. Tile padding 14 for list tiles, 18 for content panels (AI read, receipt,
  coverage spectrum). List bullets are `BulletDot`, centred on the first line's x-height.
