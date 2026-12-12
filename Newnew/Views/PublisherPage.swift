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
  @State private var reading = false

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
        reading = false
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
  /// Share, Open in Safari); back floating at the foot. All Liquid Glass.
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
        Button {
          Task { await toggleReader() }
        } label: {
          Label(reading ? "Hide Reader" : "Show Reader", systemImage: "doc.plaintext")
        }
        Divider()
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
        PageMenuIcon()
      }
      .buttonStyle(.plain)
      .accessibilityLabel("More")
    }
    .padding(.horizontal, Swiss.pageInset)
    .padding(.top, 4)
  }

  private var bottomControls: some View {
    HStack {
      Button { page.webView?.goBack() } label: { GlassIcon(symbol: "chevron.backward") }
        .buttonStyle(.plain)
        .disabled(!page.canGoBack)
        .opacity(page.canGoBack ? 1 : 0.4)
        .accessibilityLabel("Back")
      Spacer()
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

  /// Reader, as in Safari: the page itself is rewritten in place (its title and article
  /// paragraphs, in the news serif, without ads or menus), inside the publisher's page. Nothing
  /// is taken out of it; Hide Reader puts the page back as it was.
  private func toggleReader() async {
    guard let webView = page.webView else { return }
    let on = !reading
    let done = (try? await webView.evaluateJavaScript(on ? Self.readerOnScript : Self.readerOffScript)) as? Bool ?? false
    if done || !on { reading = on }
    if on && done { webView.scrollView.setContentOffset(CGPoint(x: 0, y: -webView.scrollView.adjustedContentInset.top), animated: false) }
  }

  static let readerOnScript = """
    (function () {
      if (document.getElementById('newnew-reader')) return true;
      // The article is the block holding the most long paragraphs (as Safari's Reader finds it).
      var counts = new Map();
      Array.from(document.body.querySelectorAll('p')).forEach(function (p) {
        if ((p.textContent || '').trim().length < 60 || p.closest('figure, figcaption, [class*="caption"]')) return;
        var parent = p.parentElement;
        counts.set(parent, (counts.get(parent) || 0) + 1);
      });
      var root = null, best = 0;
      counts.forEach(function (n, el) { if (n > best) { best = n; root = el; } });
      if (!root || best < 3) return false;
      var parts = Array.from(root.querySelectorAll('p, h2, h3, blockquote'))
        .filter(function (el) { return (el.textContent || '').trim().length > 40 || /^H/.test(el.tagName); })
        .filter(function (el) { return !el.closest('nav, footer, aside, figure, figcaption, form, [class*="caption"], [class*="credit"]'); });
      var heading = document.querySelector('h1');
      var box = document.createElement('div');
      box.id = 'newnew-reader';
      var style = document.createElement('style');
      style.textContent = '#newnew-reader{max-width:640px;margin:0 auto;padding:12px 22px 80px;' +
        'font:19px/1.55 -apple-system,system-ui;color:#111;background:#FAFAFA}' +
        '#newnew-reader h1{font:400 34px/1.15 "Times New Roman",serif;margin:8px 0 6px}' +
        '#newnew-reader .site{font:500 14px -apple-system;color:#888;margin-bottom:22px}' +
        '#newnew-reader h2,#newnew-reader h3{font:400 24px/1.2 "Times New Roman",serif;margin:28px 0 8px}' +
        '#newnew-reader p{margin:0 0 18px}#newnew-reader blockquote{margin:0 0 18px;padding-left:14px;border-left:2px solid #ccc}' +
        '@media (prefers-color-scheme: dark){#newnew-reader{color:#eee;background:#000}}' +
        'body.newnew-reading > :not(#newnew-reader){display:none !important}' +
        'body.newnew-reading{background:#FAFAFA !important}' +
        '@media (prefers-color-scheme: dark){body.newnew-reading{background:#000 !important}}';
      box.appendChild(style);
      var site = document.createElement('div');
      site.className = 'site';
      site.textContent = location.hostname.replace(/^www\\./, '');
      box.appendChild(site);
      var title = document.createElement('h1');
      title.textContent = heading ? (heading.textContent || '').trim() : document.title;
      box.appendChild(title);
      parts.forEach(function (el) {
        var copy = document.createElement(el.tagName === 'P' ? 'p' : el.tagName.toLowerCase());
        copy.textContent = (el.textContent || '').trim();
        box.appendChild(copy);
      });
      document.body.appendChild(box);
      document.body.classList.add('newnew-reading');
      return true;
    })()
    """

  static let readerOffScript = """
    (function () {
      var box = document.getElementById('newnew-reader');
      if (box) box.remove();
      document.body.classList.remove('newnew-reading');
      return true;
    })()
    """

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

/// Safari's page-menu mark: three lines, the last one shorter, on a round glass button.
private struct PageMenuIcon: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Capsule().frame(width: 17, height: 1.8)
      Capsule().frame(width: 17, height: 1.8)
      Capsule().frame(width: 11, height: 1.8)
    }
    .foregroundStyle(Swiss.ink)
    .frame(width: 44, height: 44)
    .glassEffect(.regular.interactive(), in: .circle)
    .contentShape(.circle)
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
