import SwiftUI
import AVKit
import WebKit

// MARK: - Native HLS Live Video Player (for Intercoms m3u8)
struct NativeHLSPlayer: UIViewControllerRepresentable {
    let url: URL
    
    func makeCoordinator() -> Coordinator {
        Coordinator(url: url)
    }
    
    class Coordinator {
        var currentURL: URL
        init(url: URL) {
            self.currentURL = url
        }
    }
    
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        
        let controller = AVPlayerViewController()
        let asset = AVURLAsset(url: url)
        let playerItem = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: playerItem)
        controller.player = player
        controller.showsPlaybackControls = false
        controller.videoGravity = .resizeAspectFill
        player.isMuted = true
        player.play()
        context.coordinator.currentURL = url
        return controller
    }
    
    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        if context.coordinator.currentURL != url {
            context.coordinator.currentURL = url
            let asset = AVURLAsset(url: url)
            let playerItem = AVPlayerItem(asset: asset)
            uiViewController.player?.replaceCurrentItem(with: playerItem)
            uiViewController.player?.play()
        } else if uiViewController.player?.rate == 0 {
            uiViewController.player?.play()
        }
    }
}

// MARK: - Native MP4 Recording Video Player (with Scrubbing & Controls)
struct NativeVideoPlayer: UIViewControllerRepresentable {
    let url: URL
    var autoPlay: Bool = true
    
    func makeCoordinator() -> Coordinator {
        Coordinator(url: url)
    }
    
    class Coordinator {
        var currentURL: URL
        init(url: URL) {
            self.currentURL = url
        }
    }
    
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        
        let controller = AVPlayerViewController()
        let asset = AVURLAsset(url: url)
        let playerItem = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: playerItem)
        controller.player = player
        controller.showsPlaybackControls = true
        controller.videoGravity = .resizeAspect
        context.coordinator.currentURL = url
        
        if autoPlay {
            player.play()
        }
        return controller
    }
    
    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        if context.coordinator.currentURL != url {
            context.coordinator.currentURL = url
            let asset = AVURLAsset(url: url)
            let playerItem = AVPlayerItem(asset: asset)
            uiViewController.player?.replaceCurrentItem(with: playerItem)
            if autoPlay {
                uiViewController.player?.play()
            }
        }
    }
}

// MARK: - Live MJPEG / Snapshot Stream View
struct MJPEGStreamView: View {
    let streamURL: String
    let snapshotURL: String
    let isLive: Bool
    
    @State private var currentImage: UIImage?
    @State private var timer: Timer?
    @State private var isLoading = true
    
    var body: some View {
        ZStack {
            Color.black
            
            if let image = currentImage {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            } else {
                VStack(spacing: 8) {
                    ProgressView()
                        .tint(.cyan)
                    Text("Подключение к камере...")
                        .font(.caption2)
                        .foregroundColor(.gray)
                }
            }
        }
        .onAppear {
            startFetching()
        }
        .onDisappear {
            stopFetching()
        }
    }
    
    private func startFetching() {
        stopFetching()
        fetchFrame()
        let interval: Double = isLive ? 0.3 : 1.2
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
            fetchFrame()
        }
    }
    
    private func stopFetching() {
        timer?.invalidate()
        timer = nil
    }
    
    private func fetchFrame() {
        let ts = Int(Date().timeIntervalSince1970 * 1000)
        let urlStr = snapshotURL.contains("?") ? "\(snapshotURL)&_t=\(ts)" : "\(snapshotURL)?_t=\(ts)"
        guard let url = URL(string: urlStr) else { return }
        
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.0
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        
        URLSession.shared.dataTask(with: req) { data, _, _ in
            if let data = data, let uiImg = UIImage(data: data) {
                DispatchQueue.main.async {
                    self.currentImage = uiImg
                    self.isLoading = false
                }
            }
        }.resume()
    }
}

// MARK: - Home Assistant Web View Container
struct HAWebView: UIViewRepresentable {
    let url: URL
    
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.load(URLRequest(url: url))
        return webView
    }
    
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
