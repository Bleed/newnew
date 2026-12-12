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
      // The controls float over the page, which scrolls under them; once it has scrolled, the
      // page fades out under the top row so the site's name stays readable.
      .overlay(alignment: .top) {
        ZStack(alignment: .top) {
          LinearGradient(
            stops: [.init(color: Swiss.canvas, location: 0), .init(color: Swiss.canvas, location: 0.55),
                    .init(color: Swiss.canvas.opacity(0), location: 1)],
            startPoint: .top, endPoint: .bottom)
            .frame(height: 84)
            .opacity(page.scrolled ? 1 : 0)
            .animation(.easeInOut(duration: 0.25), value: page.scrolled)
            .allowsHitTesting(false)
          topControls
        }
      }
      .overlay(alignment: .bottom) {
        if showsPanel {
          panel
            .padding(.horizontal, Swiss.pageInset)
            .padding(.bottom, 12)
            .frame(maxWidth: 600)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else {
          bottomControls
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

  /// Laid out like Safari's own view: done (✓) and the site at the top with the menu (Summarize,
  /// Share, Open in Safari); back, share, reload and Safari floating at the foot. All Liquid Glass.
  private var topControls: some View {
    let current = page.url ?? url
    return HStack {
      Button(action: onClose) { GlassIcon(symbol: "checkmark") }
        .buttonStyle(.plain)
        .accessibilityLabel("Done")
      Spacer(minLength: 8)
      Text(Self.site(current))
        .font(.body.weight(.medium))
        .foregroundStyle(Swiss.ink)
        .lineLimit(1)
      Spacer(minLength: 8)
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
        GlassIcon(symbol: "line.3.horizontal")
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Menu")
    }
    .padding(.horizontal, Swiss.pageInset)
    .padding(.top, 4)
  }

  private var bottomControls: some View {
    let current = page.url ?? url
    return HStack {
      Button { page.webView?.goBack() } label: { GlassIcon(symbol: "chevron.backward") }
        .buttonStyle(.plain)
        .disabled(!page.canGoBack)
        .opacity(page.canGoBack ? 1 : 0.4)
        .accessibilityLabel("Back")
      Spacer()
      HStack(spacing: 4) {
        ShareLink(item: current) { CapsuleIcon(symbol: "square.and.arrow.up") }
          .accessibilityLabel("Share")
        Button { page.webView?.reload() } label: { CapsuleIcon(symbol: "arrow.clockwise") }
          .accessibilityLabel("Reload")
        Button { UIApplication.shared.open(current) } label: { CapsuleIcon(symbol: "safari") }
          .accessibilityLabel("Open in Safari")
      }
      .buttonStyle(.plain)
      .padding(.horizontal, 6)
      .glassEffect(.regular.interactive(), in: .capsule)
    }
    .padding(.horizontal, Swiss.pageInset)
    .padding(.bottom, 4)
  }

  /// "www.cbc.ca" → "cbc.ca".
  static func site(_ url: URL) -> String {
    let host = (url.host() ?? "").lowercased()
    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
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

/// An icon inside the bottom glass capsule.
private struct CapsuleIcon: View {
  let symbol: String
  var body: some View {
    Image(systemName: symbol)
      .font(.body.weight(.medium))
      .foregroundStyle(Swiss.ink)
      .frame(width: 48, height: 44)
      .contentShape(.rect)
  }
}

/// What the page view shows: its address, whether it can go back, and whether it has scrolled.
@MainActor @Observable final class PageState {
  var url: URL?
  var canGoBack = false
  var scrolled = false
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
    view.scrollView.contentInset = UIEdgeInsets(top: 52, left: 0, bottom: 56, right: 0)
    view.scrollView.verticalScrollIndicatorInsets = UIEdgeInsets(top: 52, left: 0, bottom: 56, right: 0)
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
        view.scrollView.observe(\.contentOffset, options: [.new]) { [weak self] scroll, _ in
          MainActor.assumeIsolated {
            let scrolled = scroll.contentOffset.y + scroll.adjustedContentInset.top > 4
            if self?.state.scrolled != scrolled { self?.state.scrolled = scrolled }
          }
        },
      ]
    }
  }
}
