import SwiftUI
import WebKit

/// One outlet's article in full, as read from its page: pictures at full size, the whole text.
/// A page that gave only part of it (a paywall) offers to sign in with the owner's own account.
struct SourceReaderView: View {
  let item: ArticleItem
  let number: Int
  @State var article: ExtractedArticle?
  @State private var loading = false
  @State private var signingIn = false
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL

  init(item: ArticleItem, number: Int, initial: ExtractedArticle?) {
    self.item = item
    self.number = number
    _article = State(initialValue: initial)
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: Rhythm.beat) {
          if let picture = article?.leadPicture ?? item.imageURL {
            PlusPicture(url: picture, aspect: nil, radius: 16)
          }
          HStack(spacing: 8) {
            Text("\(number)").font(Swiss.smallFigure).frame(minWidth: 22, minHeight: 22).background(Swiss.quietFill, in: Circle())
            Text(item.outlet).font(.footnote.weight(.medium))
            Text((article?.publishedAt ?? item.publishedAt).shortAgo).font(Swiss.smallFigure)
          }
          .foregroundStyle(Swiss.muted)
          VStack(alignment: .leading, spacing: Rhythm.tight) {
            Text(article?.title ?? item.title)
              .font(Swiss.headline(30, relativeTo: .title))
              .foregroundStyle(Swiss.ink)
              .fixedSize(horizontal: false, vertical: true)
            if let byline = article?.byline {
              Text(byline).font(.footnote).foregroundStyle(Swiss.muted)
            }
          }
          if loading {
            DotChip("READING")
          }
          if let article, !article.paragraphs.isEmpty {
            articleBody(article)
          } else if !loading {
            Ingress(text: item.snippet)
          }
          if article.map({ !$0.isFull }) ?? true, !loading {
            paywallTile
          }
          Button {
            if let url = URL(string: item.url) { openURL(url) }
          } label: {
            Label("Open at \(item.outlet)", systemImage: "arrow.up.right")
          }
          .buttonStyle(.swissSecondary)
          .padding(.top, Rhythm.section - Rhythm.beat)
        }
        .frame(maxWidth: Reading.measure, alignment: .leading)
        .padding(.horizontal, Swiss.pageInset)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity)
      }
      .swissCanvas()
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Done", systemImage: "xmark") { dismiss() }
        }
      }
    }
    .environment(\.openURL, LinkOpener.action)
    .task {
      guard article == nil, let url = URL(string: item.url) else { return }
      await reload(url, refresh: false)
    }
    .sheet(isPresented: $signingIn) {
      if let url = URL(string: item.url) {
        SignInSheet(url: url) {
          Task { await reload(url, refresh: true) }
        }
      }
    }
  }

  /// Paragraphs with the page's other pictures set between them, a picture every few paragraphs.
  /// A short first paragraph is the page's own standfirst: set as the ingress.
  private func articleBody(_ article: ExtractedArticle) -> some View {
    let every = max(3, article.paragraphs.count / max(article.pictures.count + 1, 1))
    let standfirst = article.paragraphs.count > 2 && (article.paragraphs.first?.count ?? 0) <= 260
    return VStack(alignment: .leading, spacing: Reading.paragraphGap) {
      ForEach(Array(article.paragraphs.enumerated()), id: \.offset) { index, paragraph in
        Group {
          if index == 0, standfirst {
            Ingress(text: paragraph).padding(.bottom, Rhythm.tight)
          } else {
            Text(paragraph)
              .font(.body)
              .lineSpacing(Reading.bodyLeading)
              .foregroundStyle(Swiss.ink)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .textSelection(.enabled)
        let slot = (index + 1) / every - 1
        if (index + 1) % every == 0, article.pictures.indices.contains(slot) {
          let picture = article.pictures[slot]
          VStack(alignment: .leading, spacing: Rhythm.tight) {
            PlusPicture(url: picture.url, aspect: nil, radius: 14)
            if let caption = picture.caption {
              Text(caption).font(.caption).foregroundStyle(Swiss.muted)
            }
          }
        }
      }
    }
    .padding(.top, Rhythm.tight)
  }

  private var paywallTile: some View {
    VStack(alignment: .leading, spacing: Rhythm.beat) {
      Text(article?.isPaywalled == true ? "For subscribers" : "Only part of the page could be read")
        .font(.subheadline.weight(.medium))
      Text("Sign in to \(item.outlet) here once and newnew+ reads its articles with your own subscription.")
        .font(.subheadline)
        .foregroundStyle(Swiss.muted)
      Button("Sign in to \(item.outlet)") { signingIn = true }
        .buttonStyle(.swissPrimary)
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Swiss.tile, in: RoundedRectangle(cornerRadius: Swiss.tileRadius))
  }

  private func reload(_ url: URL, refresh: Bool) async {
    loading = true
    article = (try? await ArticleExtractor.article(at: url, refresh: refresh)) ?? article
    loading = false
  }
}

/// The publisher's page in a web view, for signing in with the owner's own account. When it
/// closes, the site's cookies are copied to the store newnew+ reads pages with.
struct SignInSheet: View {
  let url: URL
  var onDone: () -> Void
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      SignInWebView(url: url)
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle(url.host() ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .confirmationAction) {
            Button("Done") {
              Task {
                await Self.shareCookies()
                onDone()
                dismiss()
              }
            }
          }
        }
    }
  }

  /// The web view's cookies (where a login lives) into `HTTPCookieStorage.shared`, which
  /// `ArticleExtractor`'s requests use.
  static func shareCookies() async {
    let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
    for cookie in cookies { HTTPCookieStorage.shared.setCookie(cookie) }
  }
}

private struct SignInWebView: UIViewRepresentable {
  let url: URL

  func makeUIView(context: Context) -> WKWebView {
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .default()
    let view = WKWebView(frame: .zero, configuration: configuration)
    view.customUserAgent = ArticleExtractor.userAgent
    view.allowsBackForwardNavigationGestures = true
    view.load(URLRequest(url: url))
    return view
  }

  func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// A full-size picture from a publisher's page: decoded at the width shown (`ImagePipeline`'s
/// downsampling), no cropping limits. `aspect` nil keeps the picture's own shape.
struct PlusPicture: View {
  let url: String?
  var aspect: CGFloat?
  var radius: CGFloat = 14
  @State private var image: CGImage?
  @State private var failed = false

  var body: some View {
    Group {
      if let image {
        let picture = Image(decorative: image, scale: 1).resizable()
        if let aspect {
          Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay { picture.scaledToFill() }
            .clipped()
        } else {
          picture.scaledToFit()
        }
      } else if !failed {
        Swiss.tile.aspectRatio(aspect ?? 4 / 3, contentMode: .fit)
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: radius))
    .frame(maxWidth: .infinity)
    .task(id: url) {
      guard let url, let remote = URL(string: url), let data = await ImagePipeline.download(remote) else {
        failed = true
        return
      }
      image = ImagePipeline.downsample(data, maxPixel: 1600)
      failed = image == nil
    }
  }
}
