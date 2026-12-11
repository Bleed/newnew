# newnew+: plan

A private version of newnew for one reader (the owner). Installed from Xcode or internal
TestFlight, never on the App Store. It drops the public app's copyright limits (full text,
AI-written articles, full-size pictures) and reads like a written news page with media, in
the way Perplexity Discover does.

Decided 2026-12-11: the name is **newnew+**; AI is **Apple Intelligence only** (no API key,
no paid AI); **iOS 27**, using its largest model (Private Cloud Compute) first; **no Mac helper**
for now; **YouTube and podcasts** come next.

## 1. Target and code layout

- **Second app target `NewnewPlus`** in `project.yml`: bundle ID `com.svein.newnew.plus`, home
  screen name "newnew+", its own icon (`PlusIcon`, from `Scripts/render-plus-icon.swift`: newnew's
  block-face NEW over NEW in the same place, the second line NEW+ condensed to the same width, all white), iOS 27, no CloudKit push, no App Store metadata. Its
  own SwiftData store, UserDefaults and Keychain (separate bundle ID), so nothing it does
  touches the public app's data.
- **Shared core by compiling the same files**, not a Swift package (yet). The target compiles
  `Newnew/` (minus `App/NewnewApp.swift`, the Info.plist and entitlements) plus `Plus/`, with
  the compilation condition `PLUS`. A package would need `public` on hundreds of declarations
  in the public app's code; same-file sharing changes no line the public app compiles.
- Where newnew+ differs inside shared code it says so in a short `#if PLUS`:
  `OutletRules` (no legal lists) and the story page the pager opens (`PlusStoryView`). The
  public build compiles the `#else` branch, today's code unchanged.
- `Plus/App/PlusApp.swift` is the app entry (still `struct NewnewApp`, which shared code names):
  no CloudKit, no push; prunes the newnew+ cache at launch.
- **Entitlement `com.apple.developer.private-cloud-compute`** (`Plus/App/NewnewPlus.entitlements`):
  without it Foundation Models stops the app with a fatalError the moment the PCC model is
  made. On a real device the capability may need switching on for the App ID first (not tried).
- newnew+'s own data (full texts, written stories) lives in a JSON file cache in Application
  Support/Plus/{articles,stories}, keyed by link or story, pruned after 7 days.

## 2. Screens

1. **Today**: the public app's feed, as is (later: photo-led layout, bigger pictures).
2. **Story page** (`PlusStoryView`):
   - lead picture full size (the article's og:image, else the feed's), meta, N SOURCES;
   - **the written story**: headline, dek, an article from every outlet's full text with
     numbered citations as superscripts; a citation opens that source in full;
   - key points, a timeline, where the outlets differ; a gallery of the articles' pictures;
   - sources: each outlet's article in full (`SourceReaderView`, pictures between
     paragraphs), "Open at outlet";
   - menu: Rewrite, Share, Follow/Mute.
3. **Signing in** to a paywalled site: the reader's paywall tile opens a web view (`SignInSheet`);
   its cookies go to the shared cookie store and the article is read again.
4. Next: **Media** (YouTube player in the story with a caption summary; podcast player with an
   on-device transcript via SpeechAnalyzer, chapters, "jump to").
5. Later: Ask (follow-up questions; PCC tool calling over today's stories), Briefings
   (morning/evening, read aloud), vision on the pictures, photo-led Today.

## 3. Data flow (story page)

```
StoryCluster (shared core: feeds → clusters → ranking)
  └─ open story → StoryWriter picks up to 8 articles, one per outlet, written ones first
  └─ ArticleExtractor (per link, in parallel)
        URLSession with the shared cookie store (logins from the sign-in web view)
        → JSON-LD articleBody, else the longest <article>'s <p>s, boilerplate dropped
        → og:image, figure pictures (largest in srcset), byline, date, paywall flag
        → cached 24 h (1 h when not full)
  └─ StoryAI.write
        1. Private Cloud Compute (`PrivateCloudComputeLanguageModel`, reasoning .moderate):
           every source in one prompt, cut to the context size; ~25 s.
        2. If PCC is off, over quota, offline or declines (it has no permissive guardrails,
           so war and crime can trip it): the on-device model with permissive guardrails,
           first 4–6 facts per source, then the story from those notes; ~20–30 s.
        Plain-text sections (HEADLINE / DEK / ARTICLE / KEY POINTS / TIMELINE / DISAGREE),
        parsed; citations past the last source dropped.
        → cached per story and source count
```

Paywalls: newnew+ reads what the owner's own logins let it read (cookies from signing in
inside the app). It never uses tricks to get past a paywall; a paywalled page with no login
gives what the page shows and says so.

Testing: launch with `-plus.deviceOnly YES` to skip PCC and write on the device.

## 4. Cost

Nothing per story: Apple Intelligence runs on the iPhone or on Apple's Private Cloud Compute,
which has a usage quota (`quotaUsage`); over quota, the device writes the story.

## 5. Build order

1. **First slice (done 2026-12-11)**: the target on the shared core; the story page with each
   outlet's full text and a cited written story (PCC, else the device); signing in.
2. **Media** (next): YouTube player in the story with a caption summary; podcast player with
   an on-device transcript, chapters, "jump to".
3. Ask: follow-up questions on a story and on today's news (PCC tool calling).
4. Briefings: morning and evening, written and read aloud.
5. Photo-led Today, galleries, vision on pictures.
