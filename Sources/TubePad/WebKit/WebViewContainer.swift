import SwiftUI
import WebKit

#if os(macOS)
import AppKit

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

/// Cross-platform translucent sidebar backdrop.
struct SidebarBackdropView: View {
    var body: some View {
        VisualEffectMaterialView(material: .sidebar, blendingMode: .behindWindow)
    }
}

#elseif os(iOS)
import UIKit

/// Hosts a persistent `WKWebView` inside a dedicated `UIViewController` on iPadOS so
/// WebKit's scroll and touch gesture recognizers are cleanly isolated from SwiftUI's hosting view.
struct WebViewContainer: UIViewControllerRepresentable {
    let webView: WKWebView
    var isExternallyHosted: Bool = false
    var isHiddenInContainer: Bool = false
    var isInteractionEnabled: Bool = true

    func makeUIViewController(context: Context) -> WebViewHostViewController {
        let vc = WebViewHostViewController()
        vc.view.backgroundColor = UIColor(red: 18 / 255, green: 18 / 255, blue: 20 / 255, alpha: 1)
        if !isExternallyHosted {
            vc.attach(webView)
            configureScrollViewIfNeeded(for: webView)
        }
        vc.view.isHidden = isHiddenInContainer
        vc.view.isUserInteractionEnabled = !isHiddenInContainer && isInteractionEnabled
        return vc
    }

    func updateUIViewController(_ uiViewController: WebViewHostViewController, context: Context) {
        let wasHidden = uiViewController.view.isHidden
        if uiViewController.view.isHidden != isHiddenInContainer {
            uiViewController.view.isHidden = isHiddenInContainer
        }
        let targetInteractive = !isHiddenInContainer && isInteractionEnabled
        if uiViewController.view.isUserInteractionEnabled != targetInteractive {
            uiViewController.view.isUserInteractionEnabled = targetInteractive
        }
        guard !isExternallyHosted else { return }
        if webView.superview !== uiViewController.view {
            uiViewController.attach(webView)
        }
        if wasHidden && !isHiddenInContainer {
            uiViewController.view.setNeedsLayout()
            uiViewController.view.layoutIfNeeded()
            webView.setNeedsLayout()
            webView.layoutIfNeeded()
        }
        configureScrollViewIfNeeded(for: webView)
    }

    private func configureScrollViewIfNeeded(for webView: WKWebView) {
        let sv = webView.scrollView
        if !sv.isScrollEnabled { sv.isScrollEnabled = true }
        if !sv.bounces { sv.bounces = true }
        if !sv.alwaysBounceVertical { sv.alwaysBounceVertical = true }
        if sv.delaysContentTouches { sv.delaysContentTouches = false }
        if !sv.canCancelContentTouches { sv.canCancelContentTouches = true }
        if !sv.panGestureRecognizer.isEnabled { sv.panGestureRecognizer.isEnabled = true }
        if sv.contentInsetAdjustmentBehavior != .automatic {
            sv.contentInsetAdjustmentBehavior = .automatic
        }
        if sv.keyboardDismissMode != .onDrag {
            sv.keyboardDismissMode = .onDrag
        }
    }
}

final class WebViewHostViewController: UIViewController {
    override func loadView() {
        let root = UIView(frame: .zero)
        root.backgroundColor = UIColor(red: 18 / 255, green: 18 / 255, blue: 20 / 255, alpha: 1)
        root.clipsToBounds = true
        self.view = root
    }

    func attach(_ webView: WKWebView) {
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }
}

/// Native iPadOS `UIVisualEffectView` backdrop for translucent sidebars and overlays.
struct VisualEffectMaterialView: UIViewRepresentable {
    let style: UIBlurEffect.Style

    init(style: UIBlurEffect.Style = .systemChromeMaterialDark) {
        self.style = style
    }

    func makeUIView(context: Context) -> UIVisualEffectView {
        UIVisualEffectView(effect: UIBlurEffect(style: style))
    }

    func updateUIView(_ uiView: UIVisualEffectView, context: Context) {
        uiView.effect = UIBlurEffect(style: style)
    }
}

/// Cross-platform translucent sidebar backdrop.
struct SidebarBackdropView: View {
    var body: some View {
        VisualEffectMaterialView(style: .systemChromeMaterialDark)
    }
}
#endif
