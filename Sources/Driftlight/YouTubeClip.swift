import AppKit
import WebKit

enum YouTubeClip {
    private static let hosts: Set<String> = ["youtube.com", "www.youtube.com", "music.youtube.com", "m.youtube.com",
                                              "youtu.be", "youtube-nocookie.com", "www.youtube-nocookie.com"]
    static func id(_ url: URL) -> String? {
        guard let host = url.host?.lowercased(), hosts.contains(host), url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil else { return nil }
        let parts = url.path.split(separator: "/")
        let value: String?
        if host == "youtu.be" && parts.count == 1 {
            value = String(parts[0])
        } else if parts == ["watch"] {
            value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value
        } else if parts.count == 2 && ["embed", "shorts", "live"].contains(parts[0]) {
            value = String(parts[1])
        } else { return nil }
        guard let value, value.utf8.count == 11,
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        return value
    }

    static func parse(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\\&", with: "&")
        guard let url = URL(string: text), let host = url.host?.lowercased(), !host.isEmpty,
              url.scheme?.lowercased() == "https", url.user == nil, url.password == nil else { return nil }
        guard hosts.contains(host) else { return url }
        guard let video = id(url) else { return nil }
        return URL(string: "https://www.youtube.com/watch?v=" + video)
    }

    static func frame(in size: CGSize, top: CGFloat, takeoverInsets: NSEdgeInsets? = nil) -> CGRect? {
        if let ins = takeoverInsets {
            // Reserve one stable region for all three lyric rows, including instrumental gaps.
            let ceiling = size.height - ins.top
            let space = ceiling - ins.bottom
            let width = size.width - ins.left - ins.right
            let height = floor(min(space * 0.795, width * 9/16))
            guard height >= 200 else { return nil }
            let movieWidth = floor(height * 16/9)
            return CGRect(x: ins.left + floor((width-movieWidth)/2), y: ceiling-height,
                          width: movieWidth, height: height)
        }
        let ceiling = size.height - max(top + 8, size.height * 0.05)
        let height = min(ceiling - size.height * 0.36, size.width * 0.94 * 9/16).rounded(.down)
        guard height >= 200 else { return nil }
        let width = floor(height * 16/9)
        return CGRect(x: floor((size.width-width)/2), y: ceiling-height, width: width, height: height)
    }

    static var origin: String { "https://" + (Bundle.main.bundleIdentifier ?? "dev.driftlight.app").lowercased() }

    // Only a validated eleven character ID enters this document. No playlist or user supplied JS.
    static func html(_ video: String, captions: Bool = true) -> String {
        """
        <!doctype html><html><head><meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body,#player{margin:0;width:100%;height:100%;background:#09090b;color:white;overflow:hidden}
        body{font:16px system-ui;display:grid;place-items:center}a{color:white}</style></head>
        <body><div id="player"></div><script>
        const clip = '\(video)';
        let yt,ready=false,sample=null,started=false,ended=false,failed=false;
        function fail(reason){
          if(failed)return;
          failed=true;ready=false;document.title='failed';
          const msg=document.createElement('div');
          msg.textContent=reason+' ';
          const link=document.createElement('a');
          link.href='https://www.youtube.com/watch?v='+clip;
          link.textContent='Open on YouTube';
          msg.append(link);document.body.replaceChildren(msg);
        }
        function update(){
          if(!ready || !sample)return;
          const t=sample.seconds+(performance.now()-sample.at)/1000;
          if(!sample.visible || t<0){ if(started)yt.pauseVideo(); started=false; return; }
          const duration=yt.getDuration();
          if(duration>0 && t>=duration){yt.pauseVideo();ended=true;return;}
          if(ended && (!duration || t>duration-1))return;
          if(!started || ended){
            yt.mute();yt.seekTo(t,true);yt.playVideo();started=true;ended=false;return;
          }
          if(yt.getPlayerState()===1 && Math.abs(yt.getCurrentTime()-t)>1.1)yt.seekTo(t,true);
        }
        window.syncClip=(seconds,visible)=>{sample={seconds,visible,at:performance.now()}; update();};
        function onYouTubeIframeAPIReady(){
          if(failed)return;
          yt=new YT.Player('player',{width:'100%',height:'100%',videoId:clip,
            playerVars:{playsinline:1,controls:1,\(captions ? "cc_load_policy:1," : "")origin:'\(origin)'},
            events:{onReady:()=>{ready=true;update();},
              onStateChange:e=>{if(e.data===0)ended=true;if(e.data===1&&!failed)document.title='playing';},
              onError:e=>fail('YouTube playback unavailable ('+e.data+').')}});
        }
        setTimeout(()=>{if(!ready)fail('YouTube did not load.');},20000);
        </script><script src="https://www.youtube.com/iframe_api" onerror="fail('Cannot connect to YouTube.')"></script></body></html>
        """
    }
}

/// A separate interactive surface keeps player controls accessible above the desktop wallpaper.
final class YouTubePanel: NSObject, WKNavigationDelegate, WKUIDelegate {
    let id: String
    let captions: Bool
    private let panel: NSPanel
    private let web: WKWebView
    private var sample: (Double, CFTimeInterval)?
    private var state: NSKeyValueObservation?
    private(set) var playing = false
    var onPlaying: () -> Void = {}
    var enabled = true { didSet { if enabled != oldValue { sendTime() } } }

    init(id: String, parent: NSWindow, frame: CGRect, captions: Bool) {
        self.captions = captions
        self.id = id
        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        web = WKWebView(frame: CGRect(origin: .zero, size: frame.size), configuration: config)
        panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.backgroundColor = .black; panel.hasShadow = false
        panel.contentView = web
        web.navigationDelegate = self; web.uiDelegate = self
        panel.alphaValue = 0.02  // see-through until YouTube really plays: a loading page is a black screen (0 would count as hidden and never start)
        state = web.observe(\.title) { [weak self] web, _ in
            DispatchQueue.main.async {
                guard let self, !self.playing else { return }
                if web.title == "failed" { if let url = VideoLibrary.shared.url, YouTubeClip.id(url) == self.id { VideoLibrary.shared.failed(url) } }
                else if web.title == "playing" {
                    self.playing = true; self.onPlaying()
                    NSAnimationContext.runAnimationGroup { $0.duration = 0.35; self.panel.animator().alphaValue = 1 }
                }
            }
        }
        place(parent: parent, frame: frame)
        NotificationCenter.default.addObserver(self, selector: #selector(sendTime),
            name: NSWindow.didChangeOcclusionStateNotification, object: panel)
        web.loadHTMLString(YouTubeClip.html(id, captions: captions), baseURL: URL(string: YouTubeClip.origin + "/"))
    }

    func place(parent: NSWindow, frame: CGRect) {
        let rect = parent.convertToScreen(frame)
        if panel.frame != rect { panel.setFrame(rect, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func sync(_ seconds: Double) {
        guard seconds.isFinite else { return }
        sample = (seconds, CACurrentMediaTime())
        sendTime()
    }

    @objc private func sendTime() {
        guard let (seconds, at) = sample else { return }
        let visible = enabled && panel.isVisible && panel.occlusionState.contains(.visible)
        let time = seconds + CACurrentMediaTime() - at
        web.evaluateJavaScript("window.syncClip?.(\(time),\(visible))", completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { sendTime() }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.navigationType == .linkActivated, action.targetFrame?.isMainFrame != false,
           let url = action.request.url, url.scheme == "https" {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
        } else { decisionHandler(.allow) }
    }

    func stop() {
        NotificationCenter.default.removeObserver(self)
        state = nil; onPlaying = {}
        panel.orderOut(nil)  // first, so the emptied page is never seen
        web.stopLoading()
        web.loadHTMLString("", baseURL: nil)
        panel.contentView = nil
    }
}
