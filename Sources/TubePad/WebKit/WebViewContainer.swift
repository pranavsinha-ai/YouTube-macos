import AppKit
import SwiftUI
import WebKit

/// Hosts a persistent `WKWebView` inside SwiftUI without recreating it on layout transitions.
struct WebViewContainer: NSViewRepresentable {
    let webView: WKWebView
    var isExternallyHosted: Bool = false

    func makeNSView(context: Context) -> NSView {
        let container = NSView(frame: .zero)
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(calibratedRed: 18 / 255, green: 18 / 255, blue: 20 / 255, alpha: 1).cgColor
        if !isExternallyHosted {
            attach(webView, to: container)
        }
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard !isExternallyHosted else { return }
        if webView.superview !== nsView {
            attach(webView, to: nsView)
        }
    }

    private func attach(_ webView: WKWebView, to container: NSView) {
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }
}

/// Native macOS `NSVisualEffectView` wrapper for translucent iPad-style surfaces and sidebars.
struct VisualEffectMaterialView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    init(
        material: NSVisualEffectView.Material = .sidebar,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    ) {
        self.material = material
        self.blendingMode = blendingMode
    }

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}
