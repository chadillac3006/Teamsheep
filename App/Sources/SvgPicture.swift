import UIKit
import WebKit

/// Draws an SVG icon as a picture. iOS itself only draws SVGs that come with an app, so the system's web view does it: out
/// of sight, one at a time, as a plain image (scripts and anything from the network are off).
final class SvgPicture: NSObject, WKNavigationDelegate {
    static let shared = SvgPicture()
    static let side: CGFloat = 96
    private static let seconds = 6.0

    /// [second]: tried once already.
    private typealias Job = (data: Data, done: (UIImage?) -> Void, second: Bool)
    private var waiting = [Job]()
    private var current: ((UIImage?) -> Void)?
    /// What to put back when the one being drawn gets stuck (nil: that was its second time).
    private var again: Job?
    private var web: WKWebView?
    private var turn = 0

    static func page(_ svg: Data) -> String {
        let s = Int(side)
        return """
        <!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=\(s), initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'">
        <style>html,body{margin:0;background:transparent}img{display:block;width:\(s)px;height:\(s)px;object-fit:contain}</style></head>
        <body><img src="data:image/svg+xml;base64,\(svg.base64EncodedString())"></body></html>
        """
    }

    /// On the main thread; nil when it can't be drawn.
    func draw(_ svg: Data, _ done: @escaping (UIImage?) -> Void) {
        waiting.append((svg, done, false))
        if current == nil { nextOne() }
    }

    private func nextOne() {
        guard !waiting.isEmpty else { web = nil; return }   // the web view is let go when there's nothing left to draw
        let job = waiting.removeFirst()
        current = job.done
        again = job.second ? nil : (job.data, job.done, true)
        turn += 1
        let mine = turn
        if web == nil {
            let config = WKWebViewConfiguration()
            config.defaultWebpagePreferences.allowsContentJavaScript = false
            config.websiteDataStore = .nonPersistent()
            let w = WKWebView(frame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side), configuration: config)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.scrollView.backgroundColor = .clear
            w.navigationDelegate = self
            web = w
        }
        web?.loadHTMLString(Self.page(job.data), baseURL: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.seconds) { [weak self] in
            guard let self = self, self.turn == mine, self.current != nil else { return }
            self.web = nil   // stuck: the next one gets a new one
            // The phone may only have been busy: once more before the picture is given up
            if let job = self.again { self.current = nil; self.waiting.insert(job, at: 0); self.nextOne() } else { self.finish(nil) }
        }
    }

    private func finish(_ image: UIImage?) {
        let done = current
        current = nil
        turn += 1
        done?(image)
        if current == nil { nextOne() }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === web else { return }
        let mine = turn
        let c = WKSnapshotConfiguration()
        c.rect = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
        webView.takeSnapshot(with: c) { [weak self] image, _ in
            guard let self = self, self.turn == mine else { return }
            self.finish(image)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { if webView === web { finish(nil) } }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { if webView === web { finish(nil) } }

    /// Only the page made here: a link inside an SVG leads nowhere.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
    }
}
