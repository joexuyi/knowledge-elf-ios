import UIKit
import WebKit

/// Full-screen WKWebView shell for 《知识精灵大冒险 2.4》
/// (web game by 抖音 ZUOYOUBF @伴你佐佑, http://47.105.55.25/game2/).
///
/// The whole game directory (index.html, css, js, data/questions.json
/// with 2608 questions, 1047 speech MP3s) is bundled into the app by
/// scripts/fetch_game.sh at build time and served by LocalServer
/// from 127.0.0.1 on an ephemeral port, so the game runs exactly as
/// it does on its origin site — fetch() of the question bank and of
/// the speech audio, and localStorage saves, all behave identically
/// and fully offline.
///
/// - `WKWebsiteDataStore.default()` is persistent, so the game's
///   localStorage save survives relaunches.
/// - The game can export its co-created question catalog as a blob:
///   download (catalog.js). WKWebView would silently drop that, so
///   the injected bridge mirrors the RiftHunter/Muxuan shells: fetch
///   the blob (10 MB cap), post {name, bytes(base64)} to the native
///   `elfDownloads` handler, and the native side presents the iOS
///   share sheet. Main-frame blob: navigations are cancelled as a
///   backstop.
/// - Zoom is locked twice over (injected viewport/gesture script and
///   native scroll-view lockdown, same approach as the RiftHunter
///   shell): the game is a fixed full-screen canvas UI, zoom is
///   never wanted, and two-finger play must not magnify the page.
final class ViewController: UIViewController {

    private var webView: WKWebView!
    private var server: LocalServer?

    // MARK: - Download bridge script (injected at document start)

    private static let bridgeScript = """
    (function () {
      window.elfDownloads = {
        postMessage: function (m) {
          window.webkit.messageHandlers.elfDownloads.postMessage(m);
        }
      };

      var MAX_BYTES = 10 * 1024 * 1024;

      function isDownload(link) {
        return !!link &&
          link.hasAttribute('download') &&
          typeof link.href === 'string' &&
          link.href.indexOf('blob:') === 0;
      }

      function fail() {
        try { window.elfDownloads.postMessage(''); } catch (e) {}
      }

      function sendBlob(url, name) {
        fetch(url).then(function (resp) {
          return resp.blob();
        }).then(function (blob) {
          if (blob.size > MAX_BYTES) { fail(); return; }
          var reader = new FileReader();
          reader.onload = function () {
            try {
              var dataUrl = String(reader.result || '');
              var comma = dataUrl.indexOf(',');
              var base64 = comma >= 0 ? dataUrl.slice(comma + 1) : '';
              if (!base64) { fail(); return; }
              window.elfDownloads.postMessage(
                JSON.stringify({ name: name, bytes: base64 }));
            } catch (err) { fail(); }
          };
          reader.onerror = fail;
          reader.readAsDataURL(blob);
        }).catch(fail);
      }

      // Attached download links: catch the click on the way down.
      document.addEventListener('click', function (e) {
        var el = e.target;
        var link = null;
        while (el && el !== document) {
          if (el.tagName === 'A') { link = el; break; }
          el = el.parentElement;
        }
        if (!isDownload(link)) { return; }
        e.preventDefault();
        e.stopPropagation();
        sendBlob(link.href, link.download || 'download');
      }, true);

      // Detached download links: a createElement('a') + .click()
      // export never reaches a document listener, so intercept the
      // click method itself; non-download anchors pass through.
      var nativeAnchorClick = HTMLAnchorElement.prototype.click;
      HTMLAnchorElement.prototype.click = function () {
        if (isDownload(this)) {
          sendBlob(this.href, this.download || 'download');
          return;
        }
        return nativeAnchorClick.apply(this, arguments);
      };
    })();
    """

    /// Zoom lock: tighten the viewport meta, swallow gesture events,
    /// and force no-selection / no-callout styles. Never assumes
    /// <head> exists on the first run at document start; re-applies
    /// on DOMContentLoaded and load (same lesson as RiftHunter #3).
    private static let zoomLockScript = """
    (function () {
      function apply() {
        try {
          var head = document.head || document.getElementsByTagName('head')[0];
          var meta = document.querySelector('meta[name="viewport"]');
          if (!meta && head) {
            meta = document.createElement('meta');
            meta.setAttribute('name', 'viewport');
            head.appendChild(meta);
          }
          if (meta) {
            meta.setAttribute('content',
              'width=device-width, initial-scale=1.0, minimum-scale=1.0, maximum-scale=1.0, user-scalable=no, viewport-fit=cover');
          }
          if (!document.getElementById('elf-zoom-lock-style')) {
            var host = head || document.documentElement;
            if (host) {
              var st = document.createElement('style');
              st.id = 'elf-zoom-lock-style';
              st.textContent = 'html, body { touch-action: none !important; }' +
                '* { -webkit-user-select: none !important; user-select: none !important;' +
                ' -webkit-touch-callout: none !important; -webkit-user-drag: none !important; }';
              host.appendChild(st);
            }
          }
        } catch (e) {}
      }
      apply();
      document.addEventListener('DOMContentLoaded', apply);
      window.addEventListener('load', apply);
      ['gesturestart', 'gesturechange', 'gestureend'].forEach(function (t) {
        document.addEventListener(t, function (e) { e.preventDefault(); }, { passive: false });
      });
      document.addEventListener('dblclick', function (e) { e.preventDefault(); });
      document.addEventListener('contextmenu', function (e) { e.preventDefault(); });
      document.addEventListener('selectstart', function (e) { e.preventDefault(); });
      document.addEventListener('selectionchange', function () {
        var sel = window.getSelection();
        if (sel && !sel.isCollapsed) { sel.removeAllRanges(); }
      });
    })();
    """

    // MARK: - Lifecycle

    override var prefersStatusBarHidden: Bool { return false }
    override var prefersHomeIndicatorAutoHidden: Bool { return true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { return .all }
    override var shouldAutorotate: Bool { return true }

    override func viewDidLoad() {
        super.viewDidLoad()
        // Sky blue, matching the game's own theme color (#59bee7).
        let theme = UIColor(red: 0x59 / 255.0, green: 0xbe / 255.0, blue: 0xe7 / 255.0, alpha: 1.0)
        view.backgroundColor = theme

        let contentController = WKUserContentController()
        contentController.add(self, name: "elfDownloads")
        contentController.addUserScript(WKUserScript(source: Self.bridgeScript,
                                                     injectionTime: .atDocumentStart,
                                                     forMainFrameOnly: false))
        contentController.addUserScript(WKUserScript(source: Self.zoomLockScript,
                                                     injectionTime: .atDocumentStart,
                                                     forMainFrameOnly: true))

        let config = WKWebViewConfiguration()
        // Persistent store: the game's localStorage save must not be purged.
        config.websiteDataStore = WKWebsiteDataStore.default()
        config.userContentController = contentController
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsLinkPreview = false
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = theme
        webView.scrollView.backgroundColor = theme
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.delegate = self
        webView.scrollView.minimumZoomScale = 1.0
        webView.scrollView.maximumZoomScale = 1.0
        webView.scrollView.pinchGestureRecognizer?.isEnabled = false
        webView.scrollView.isScrollEnabled = false
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        self.webView = webView

        startServerAndLoad()
    }

    /// Serve the bundled game directory from 127.0.0.1 and load it.
    /// If the listener cannot start, fall back to loading the files
    /// directly (the game's own loader then uses its bundled
    /// default-bank.js question bank instead of fetch()).
    private func startServerAndLoad() {
        guard let gameRoot = Bundle.main.url(forResource: "game", withExtension: nil),
              let indexURL = Bundle.main.url(forResource: "index",
                                             withExtension: "html",
                                             subdirectory: "game") else {
            return
        }
        let server = LocalServer(root: gameRoot)
        self.server = server
        server.start { [weak self] port in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let port = port {
                    let url = URL(string: "http://127.0.0.1:\(port)/index.html")!
                    self.webView.load(URLRequest(url: url))
                } else {
                    self.webView.loadFileURL(
                        indexURL,
                        allowingReadAccessTo: gameRoot)
                }
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // WKWebView creates its internal gesture recognizers lazily,
        // so re-apply the recognizer lockdown on layout passes.
        if let webView = webView {
            Self.disableZoomGestures(in: webView)
        }
    }

    /// Recursively disable the pinch, double-tap and long-press
    /// gesture recognizers inside the WebView (magnification and the
    /// text-selection loupe/callout). The game reads raw touch /
    /// pointer events, not UIKit gesture recognizers, so gameplay
    /// input is unaffected.
    private static func disableZoomGestures(in view: UIView) {
        for recognizer in view.gestureRecognizers ?? [] {
            if recognizer is UIPinchGestureRecognizer {
                recognizer.isEnabled = false
            } else if recognizer is UILongPressGestureRecognizer {
                recognizer.isEnabled = false
            } else if let tap = recognizer as? UITapGestureRecognizer,
                      tap.numberOfTapsRequired == 2 {
                tap.isEnabled = false
            }
        }
        for subview in view.subviews {
            disableZoomGestures(in: subview)
        }
    }

    /// Re-pin the zoom scales to the loaded scale and re-run the
    /// recognizer lockdown (WebKit resets zoom limits from the page
    /// viewport during load).
    fileprivate func relockZoom(_ webView: WKWebView) {
        let scale = webView.scrollView.zoomScale
        webView.scrollView.minimumZoomScale = scale
        webView.scrollView.maximumZoomScale = scale
        Self.disableZoomGestures(in: webView)
    }
}

// MARK: - Download bridge (native side)

extension ViewController: WKScriptMessageHandler {

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == "elfDownloads" else { return }
        // Empty string is the script's failure signal: ignore it.
        guard let body = message.body as? String, !body.isEmpty else { return }
        guard let jsonData = body.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let base64 = obj["bytes"] as? String,
              let data = Data(base64Encoded: base64) else { return }

        var name = (obj["name"] as? String) ?? "download"
        // Strip any path components from the page-supplied file name.
        name = name.components(separatedBy: CharacterSet(charactersIn: "/\\")).last ?? "download"
        if name.isEmpty { name = "download" }

        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try data.write(to: fileURL, options: .atomic)
        } catch {
            return
        }

        let picker = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
        if let pop = picker.popoverPresentationController {
            pop.sourceView = webView
            pop.sourceRect = CGRect(x: webView.bounds.midX, y: webView.bounds.midY, width: 0, height: 0)
            pop.permittedArrowDirections = []
        }
        present(picker, animated: true)
    }
}

// MARK: - Zoom lock (scroll view delegate)

extension ViewController: UIScrollViewDelegate {

    /// Returning nil disables scroll-view zooming entirely, which is
    /// what stops WKWebView's double-tap-to-zoom.
    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        return nil
    }
}

// MARK: - Navigation policy

extension ViewController: WKNavigationDelegate {

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        relockZoom(webView)
        // Recognizers can also appear shortly after load; sweep again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.relockZoom(webView)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.relockZoom(webView)
        }
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        // Backstop: a main-frame blob: navigation is an export
        // download slipping past the bridge; letting it through
        // would replace the game page with the raw file contents.
        if scheme == "blob", navigationAction.targetFrame?.isMainFrame == true {
            decisionHandler(.cancel)
            return
        }
        // Only the app's own loopback server (and file fallback) may
        // load inside the game WebView; the game is fully offline.
        if url.isFileURL || url.host == "127.0.0.1" || url.host == "localhost" {
            decisionHandler(.allow)
            return
        }
        switch scheme {
        case "about", "data", "blob", "javascript":
            decisionHandler(.allow)
        default:
            if UIApplication.shared.canOpenURL(url) {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            }
            decisionHandler(.cancel)
        }
    }
}

// MARK: - Window opens

extension ViewController: WKUIDelegate {

    /// target="_blank" / window.open loads in the same WebView
    /// instead of being dropped (WKWebView has no multi-window
    /// support); only loopback/file targets are honoured.
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url,
           url.isFileURL || url.host == "127.0.0.1" || url.host == "localhost" {
            webView.load(navigationAction.request)
        }
        return nil
    }
}
