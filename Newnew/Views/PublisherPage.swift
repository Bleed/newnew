import SwiftUI
import WebKit

/// The publisher's own page, inside the story window, as the publisher serves it (their ads,
/// paywall and analytics untouched). Its one addition is "Summarize": on a tap, Apple
/// Intelligence on this iPhone sums up the page being read. The summary is never stored and
/// never offered for outlets whose terms reserve AI use (`OutletRules.noAI`), nor once the
/// reader has followed a link off the article's site. Nothing is read ahead of time.
struct PublisherPageView: View {
  let url: URL
  /// The outlet whose article this is; nil when the link isn't one of the story's articles.
  let outlet: String?
  var onClose: () -> Void

  @State private var page = PageState()
  @State private var summary: [String]?
  @State private var summarizing = false
  @State private var failure: String?
  @State private var showsPanel = false

  var body: some View {
    WebPage(url: url, state: page)
      // The controls float over the page, which scrolls under them.
      .overlay(alignment: .top) { controls }
      .overlay(alignment: .bottom) {
        if showsPanel {
          panel
            .padding(.horizontal, Swiss.pageInset)
            .padding(.bottom, 12)
            .frame(maxWidth: 600)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
      }
      .animation(.smooth(duration: 0.3), value: showsPanel)
      // Another page in the view: the summary was of the last one.
      .onChange(of: page.url) { _, _ in
        summary = nil
        failure = nil
        showsPanel = false
      }
  }

  /// Whether this page may be summed up: an outlet that allows AI use, still on its site, with
  /// Apple Intelligence on.
  private var maySummarize: Bool {
    guard let outlet, OutletRules.allowsAI(outlet), IntelligenceService.isAvailable else { return false }
    return Self.sameSite(page.url ?? url, url)
  }

  /// "www.bbc.com" and "bbc.com" are one site; the last two parts of the host compared.
  static func sameSite(_ a: URL, _ b: URL) -> Bool {
    func base(_ url: URL) -> String {
      (url.host() ?? "").lowercased().split(separator: ".").suffix(2).joined(separator: ".")
    }
    return base(a) == base(b)
  }

  /// Two floating Liquid Glass buttons, like the app's own toolbar: close on the left, •••
  /// (Summarize, Share, Open in Safari) on the right. No bar, no title; a swipe from the edge
  /// goes back a page.
  private var controls: some View {
    let current = page.url ?? url
    return HStack(alignment: .top) {
      Button(action: onClose) { GlassIcon(symbol: "xmark") }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
      Spacer()
      Menu {
        if maySummarize {
          Button {
            if summary != nil || failure != nil {
              showsPanel = true
            } else {
              Task { await summarize() }
            }
          } label: {
            Label(summarizing ? "Summarizing…" : "Summarize", systemImage: "sparkles")
          }
          .disabled(summarizing)
          Divider()
        }
        ShareLink(item: current) { Label("Share", systemImage: "square.and.arrow.up") }
        Button("Open in Safari", systemImage: "safari") { UIApplication.shared.open(current) }
      } label: {
        GlassIcon(symbol: "ellipsis")
      }
      .buttonStyle(.plain)
      .accessibilityLabel("More")
    }
    .padding(.horizontal, Swiss.pageInset)
    .padding(.top, 4)
  }

  private var panel: some View {
    VStack(alignment: .leading, spacing: Rhythm.beat) {
      HStack(alignment: .center) {
        Text("This page, summed up").font(.footnote.weight(.medium)).foregroundStyle(Swiss.muted)
        Spacer()
        Button("Hide", systemImage: "chevron.down") { showsPanel = false }
          .labelStyle(.iconOnly)
          .font(.footnote.weight(.medium))
          .foregroundStyle(Swiss.muted)
          .frame(minWidth: 44, minHeight: 32)
      }
      if let summary {
        ScrollView {
          VStack(alignment: .leading, spacing: Rhythm.beat) {
            ForEach(summary, id: \.self) { line in
              HStack(alignment: .firstTextBaseline, spacing: 10) {
                BulletDot(color: Swiss.ink, textStyle: .body)
                Text(line).font(.body).foregroundStyle(Swiss.ink).fixedSize(horizontal: false, vertical: true)
              }
            }
          }
        }
        .frame(maxHeight: 320)
        .fixedSize(horizontal: false, vertical: true)
        .scrollBounceBehavior(.basedOnSize)
      } else if let failure {
        Text(failure).font(.subheadline).foregroundStyle(Swiss.muted).fixedSize(horizontal: false, vertical: true)
      } else {
        WritingChip().frame(height: 28)
      }
      Text("By Apple Intelligence on this \(UIDevice.current.model), from the page you're reading. Not saved; it can be wrong.")
        .font(.caption)
        .foregroundStyle(Swiss.muted)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(18)
    .frame(maxWidth: .infinity, alignment: .leading)
    .glassEffect(.regular.tint(Swiss.canvas.opacity(0.85)), in: .rect(cornerRadius: 22))
  }

  private func summarize() async {
    guard !summarizing, let webView = page.webView else { return }
    summarizing = true
    failure = nil
    showsPanel = true
    defer { summarizing = false }
    let text = (try? await webView.evaluateJavaScript(Self.readScript)) as? String ?? ""
    guard text.count > 300 else {
      failure = "There's too little text on this page to sum up; it may be behind a paywall."
      return
    }
    if let lines = await IntelligenceService.pageSummary(text), !lines.isEmpty {
      summary = lines
    } else {
      failure = "Apple Intelligence couldn't sum up this page."
    }
  }

  /// The page's title and its article's paragraphs as the reader sees them (the article
  /// element, else main, else the body), at most 8,000 characters.
  static let readScript = """
    (function () {
      var root = document.querySelector('article') || document.querySelector('main') || document.body;
      var paragraphs = Array.from(root.querySelectorAll('p'))
        .map(function (p) { return p.innerText.trim(); })
        .filter(function (t) { return t.length > 40; });
      var text = paragraphs.length > 2 ? paragraphs.join('\\n') : root.innerText;
      return ((document.title || '') + '\\n' + text).slice(0, 8000);
    })()
    """
}

/// One round Liquid Glass button face, 44 pt, as in the app's toolbars.
private struct GlassIcon: View {
  let symbol: String
  var body: some View {
    Image(systemName: symbol)
      .font(.body.weight(.medium))
      .foregroundStyle(Swiss.ink)
      .frame(width: 44, height: 44)
      .glassEffect(.regular.interactive(), in: .circle)
      .contentShape(.circle)
  }
}

/// What the page view shows: its address and whether it can go back.
@MainActor @Observable final class PageState {
  var url: URL?
  var canGoBack = false
  @ObservationIgnored weak var webView: WKWebView?
}

/// A `WKWebView` with the swipe-back gesture, reporting into `PageState`.
private struct WebPage: UIViewRepresentable {
  let url: URL
  let state: PageState

  func makeCoordinator() -> Coordinator { Coordinator(state: state) }

  func makeUIView(context: Context) -> WKWebView {
    let view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
    view.allowsBackForwardNavigationGestures = true
    // The page starts below the floating buttons and scrolls under them.
    view.scrollView.contentInset.top = 52
    view.scrollView.verticalScrollIndicatorInsets.top = 52
    context.coordinator.observe(view)
    state.webView = view
    view.load(URLRequest(url: url))
    return view
  }

  func updateUIView(_ view: WKWebView, context: Context) {}

  @MainActor final class Coordinator: NSObject {
    let state: PageState
    private var observations: [NSKeyValueObservation] = []
    init(state: PageState) { self.state = state }

    func observe(_ view: WKWebView) {
      observations = [
        view.observe(\.url, options: [.initial, .new]) { [weak self] view, _ in
          MainActor.assumeIsolated { self?.state.url = view.url }
        },
        view.observe(\.canGoBack, options: [.initial, .new]) { [weak self] view, _ in
          MainActor.assumeIsolated { self?.state.canGoBack = view.canGoBack }
        },
      ]
    }
  }
}
