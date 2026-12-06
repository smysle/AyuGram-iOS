import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import UndoUI
import ContextUI
import AppBundle
import AyuSettings
import AyuCore

public struct AyuChatListHeaderQuickToggleState: Equatable {
    public let isVisible: Bool
    public let ghostModeActive: Bool
    public let streamerModeActive: Bool
    public let showGhostInDrawer: Bool
    public let showStreamerInDrawer: Bool
    public let language: AyuLanguage

    public init(
        isVisible: Bool,
        ghostModeActive: Bool,
        streamerModeActive: Bool,
        showGhostInDrawer: Bool,
        showStreamerInDrawer: Bool,
        language: AyuLanguage
    ) {
        self.isVisible = isVisible
        self.ghostModeActive = ghostModeActive
        self.streamerModeActive = streamerModeActive
        self.showGhostInDrawer = showGhostInDrawer
        self.showStreamerInDrawer = showStreamerInDrawer
        self.language = language
    }

    public static func current(accountUserId: String) -> AyuChatListHeaderQuickToggleState {
        let config = AyuSettingsManager.shared.currentConfiguration
        let showGhost = config.showGhostToggleInDrawer
        let showStreamer = config.showStreamerToggleInDrawer
        return AyuChatListHeaderQuickToggleState(
            isVisible: showGhost || showStreamer,
            ghostModeActive: AyuGhostRuntime.isGhostModeActive(accountUserId: accountUserId),
            streamerModeActive: AyuStreamerModeRuntime.isActive(configuration: config),
            showGhostInDrawer: showGhost,
            showStreamerInDrawer: showStreamer,
            language: AyuLocalization.shared.currentLanguage
        )
    }
}

public func ayuChatListHeaderQuickToggleSignal(accountUserId: String) -> Signal<AyuChatListHeaderQuickToggleState, NoError> {
    return Signal<AyuChatListHeaderQuickToggleState, NoError> { subscriber in
        subscriber.putNext(AyuChatListHeaderQuickToggleState.current(accountUserId: accountUserId))
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            AyuSettingsManager.didChangeNotification,
            AyuLocalization.didChangeNotification
        ]
        let tokens = names.map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { _ in
                subscriber.putNext(AyuChatListHeaderQuickToggleState.current(accountUserId: accountUserId))
            }
        }
        return ActionDisposable {
            for token in tokens {
                center.removeObserver(token)
            }
        }
    }
    |> distinctUntilChanged
}

private struct AyuQuickToggleIconCacheKey: Hashable {
    let ghostActive: Bool
    let streamerActive: Bool
    let streamerOnly: Bool
    let activeRGBA: UInt32
    let inactiveRGBA: UInt32
    let scaleTenths: Int
}

private final class AyuQuickToggleIconCache: @unchecked Sendable {
    static let shared = AyuQuickToggleIconCache()

    private let lock = NSLock()
    private var images: [AyuQuickToggleIconCacheKey: UIImage] = [:]

    func image(for key: AyuQuickToggleIconCacheKey, render: () -> UIImage) -> UIImage {
        self.lock.lock()
        if let cached = self.images[key] {
            self.lock.unlock()
            return cached
        }
        self.lock.unlock()

        let rendered = render()

        self.lock.lock()
        if self.images.count >= 24 {
            self.images.removeAll(keepingCapacity: true)
        }
        self.images[key] = rendered
        self.lock.unlock()

        return rendered
    }
}

private func ayuColorRGBA32(_ color: UIColor) -> UInt32 {
    var r: CGFloat = 0.0
    var g: CGFloat = 0.0
    var b: CGFloat = 0.0
    var a: CGFloat = 0.0
    if color.getRed(&r, green: &g, blue: &b, alpha: &a) {
        let ri = UInt32(max(0, min(255, Int(round(r * 255.0)))))
        let gi = UInt32(max(0, min(255, Int(round(g * 255.0)))))
        let bi = UInt32(max(0, min(255, Int(round(b * 255.0)))))
        let ai = UInt32(max(0, min(255, Int(round(a * 255.0)))))
        return (ai << 24) | (ri << 16) | (gi << 8) | bi
    }
    return 0
}

private func ayuGhostBodyPath() -> UIBezierPath {
    let path = UIBezierPath()
    // Centered symmetric ghost silhouette inside a 26x26 pt canvas (x: 4.5...21.5, y: 3.5...22.3).
    path.move(to: CGPoint(x: 4.5, y: 12.0))
    path.addArc(
        withCenter: CGPoint(x: 13.0, y: 12.0),
        radius: 8.5,
        startAngle: .pi,
        endAngle: 0.0,
        clockwise: true
    )
    path.addLine(to: CGPoint(x: 21.5, y: 20.4))
    // Right scallop -> right notch
    path.addQuadCurve(to: CGPoint(x: 19.6, y: 22.1), controlPoint: CGPoint(x: 21.5, y: 22.1))
    path.addQuadCurve(to: CGPoint(x: 17.25, y: 20.1), controlPoint: CGPoint(x: 18.2, y: 22.1))
    // Center scallop -> left notch
    path.addQuadCurve(to: CGPoint(x: 13.0, y: 22.2), controlPoint: CGPoint(x: 15.2, y: 22.2))
    path.addQuadCurve(to: CGPoint(x: 8.75, y: 20.1), controlPoint: CGPoint(x: 10.8, y: 22.2))
    // Left scallop -> left side
    path.addQuadCurve(to: CGPoint(x: 6.4, y: 22.1), controlPoint: CGPoint(x: 7.8, y: 22.1))
    path.addQuadCurve(to: CGPoint(x: 4.5, y: 20.4), controlPoint: CGPoint(x: 4.5, y: 22.1))
    path.close()
    return path
}

public func ayuChatListQuickToggleImage(
    ghostActive: Bool,
    streamerActive: Bool,
    streamerOnly: Bool = false,
    theme: PresentationTheme
) -> UIImage {
    let activeColor = theme.rootController.navigationBar.accentTextColor
    let inactiveColor = theme.rootController.navigationBar.primaryTextColor.withAlphaComponent(0.82)
    let format = UIGraphicsImageRendererFormat.default()
    format.opaque = false
    let scaleTenths = Int(round(format.scale * 10.0))

    let cacheKey = AyuQuickToggleIconCacheKey(
        ghostActive: ghostActive,
        streamerActive: streamerActive,
        streamerOnly: streamerOnly,
        activeRGBA: ayuColorRGBA32(activeColor),
        inactiveRGBA: ayuColorRGBA32(inactiveColor),
        scaleTenths: scaleTenths
    )

    return AyuQuickToggleIconCache.shared.image(for: cacheKey) {
        let size = CGSize(width: 26.0, height: 26.0)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let rendered = renderer.image { rendererContext in
            let cgContext = rendererContext.cgContext
            if streamerOnly {
                let streamerAccent = UIColor(red: 1.0, green: 0.34, blue: 0.20, alpha: 1.0)
                let strokeColor = streamerActive ? streamerAccent : inactiveColor
                let center = CGPoint(x: 13.0, y: 13.0)

                cgContext.saveGState()
                strokeColor.setStroke()
                for radius in [6.2 as CGFloat, 10.0 as CGFloat] {
                    let leftArc = UIBezierPath(
                        arcCenter: center,
                        radius: radius,
                        startAngle: CGFloat.pi * 0.72,
                        endAngle: CGFloat.pi * 1.28,
                        clockwise: true
                    )
                    leftArc.lineWidth = 1.85
                    leftArc.lineCapStyle = .round
                    leftArc.stroke()

                    let rightArc = UIBezierPath(
                        arcCenter: center,
                        radius: radius,
                        startAngle: -CGFloat.pi * 0.28,
                        endAngle: CGFloat.pi * 0.28,
                        clockwise: true
                    )
                    rightArc.lineWidth = 1.85
                    rightArc.lineCapStyle = .round
                    rightArc.stroke()
                }
                let centerDotRect = CGRect(x: center.x - 2.6, y: center.y - 2.6, width: 5.2, height: 5.2)
                if streamerActive {
                    streamerAccent.setFill()
                    UIBezierPath(ovalIn: centerDotRect).fill()
                } else {
                    let dotPath = UIBezierPath(ovalIn: centerDotRect)
                    dotPath.lineWidth = 1.75
                    dotPath.stroke()
                }
                cgContext.restoreGState()
                return
            }

            let bodyPath = ayuGhostBodyPath()
            let leftEyeRect = CGRect(x: 8.9, y: 9.7, width: 2.5, height: 3.0)
            let rightEyeRect = CGRect(x: 14.6, y: 9.7, width: 2.5, height: 3.0)

            if ghostActive {
                cgContext.saveGState()
                activeColor.setFill()
                bodyPath.fill()

                // Punch out eyes cleanly so the glass capsule shines through.
                cgContext.setBlendMode(.clear)
                UIBezierPath(ovalIn: leftEyeRect).fill()
                UIBezierPath(ovalIn: rightEyeRect).fill()
                cgContext.restoreGState()
            } else {
                cgContext.saveGState()
                inactiveColor.setStroke()
                bodyPath.lineWidth = 1.75
                bodyPath.lineCapStyle = .round
                bodyPath.lineJoinStyle = .round
                bodyPath.stroke()

                inactiveColor.setFill()
                UIBezierPath(ovalIn: leftEyeRect).fill()
                UIBezierPath(ovalIn: rightEyeRect).fill()
                cgContext.restoreGState()
            }

            if streamerActive {
                let dotCenter = CGPoint(x: 21.2, y: 5.0)
                let haloRadius: CGFloat = 4.2
                let dotRadius: CGFloat = 3.0

                cgContext.saveGState()
                cgContext.setBlendMode(.clear)
                let haloRect = CGRect(
                    x: dotCenter.x - haloRadius,
                    y: dotCenter.y - haloRadius,
                    width: haloRadius * 2.0,
                    height: haloRadius * 2.0
                )
                UIBezierPath(ovalIn: haloRect).fill()
                cgContext.restoreGState()

                cgContext.saveGState()
                UIColor(red: 1.0, green: 0.34, blue: 0.20, alpha: 1.0).setFill()
                let dotRect = CGRect(
                    x: dotCenter.x - dotRadius,
                    y: dotCenter.y - dotRadius,
                    width: dotRadius * 2.0,
                    height: dotRadius * 2.0
                )
                UIBezierPath(ovalIn: dotRect).fill()
                cgContext.restoreGState()
            }
        }
        return rendered.withRenderingMode(.alwaysOriginal)
    }
}

public func ayuHandleQuickToggleTap(
    context: AccountContext,
    state: AyuChatListHeaderQuickToggleState,
    presentToast: @escaping (UndoOverlayContent) -> Void
) {
    let accountUserId = String(context.account.peerId.id._internalGetInt64Value())
    if state.showGhostInDrawer {
        do {
            let next = try AyuGhostRuntime.setGhostModeEnabled(!state.ghostModeActive, forAccountUserId: accountUserId)
            HapticFeedback().impact(.light)
            let text = AyuLocalization.string(next ? .quickToggleGhostTurnedOn : .quickToggleGhostTurnedOff)
            presentToast(.info(title: nil, text: text, timeout: 2.0, customUndoText: nil))
        } catch {
            HapticFeedback().error()
            presentToast(.info(title: nil, text: AyuLocalization.string(.ghostToggleFailed), timeout: 2.0, customUndoText: nil))
        }
    } else {
        do {
            let next = try AyuStreamerModeRuntime.toggle()
            HapticFeedback().impact(.light)
            let text = AyuLocalization.string(next ? .quickToggleStreamerTurnedOn : .quickToggleStreamerTurnedOff)
            presentToast(.info(title: nil, text: text, timeout: 2.0, customUndoText: nil))
        } catch {
            HapticFeedback().error()
            presentToast(.info(title: nil, text: AyuLocalization.string(.couldNotSaveSetting), timeout: 2.0, customUndoText: nil))
        }
    }
}

private final class AyuQuickToggleContextReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

public func ayuPresentQuickToggleContextMenu(
    context: AccountContext,
    presentationData: PresentationData,
    sourceView: UIView,
    gesture: ContextGesture?,
    presentController: @escaping (ViewController) -> Void,
    pushPreferences: @escaping (ViewController) -> Void,
    presentToast: @escaping (UndoOverlayContent) -> Void
) {
    let accountUserId = String(context.account.peerId.id._internalGetInt64Value())
    let state = AyuChatListHeaderQuickToggleState.current(accountUserId: accountUserId)

    let items: [ContextMenuItem] = [
        .action(ContextMenuActionItem(
            text: AyuLocalization.string(.quickMenuToggleGhost),
            icon: { theme in
                if state.ghostModeActive {
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor)
                } else {
                    return UIImage()
                }
            },
            action: { _, f in
                f(.default)
                do {
                    let next = try AyuGhostRuntime.setGhostModeEnabled(!state.ghostModeActive, forAccountUserId: accountUserId)
                    HapticFeedback().impact(.light)
                    let text = AyuLocalization.string(next ? .quickToggleGhostTurnedOn : .quickToggleGhostTurnedOff)
                    presentToast(.info(title: nil, text: text, timeout: 2.0, customUndoText: nil))
                } catch {
                    HapticFeedback().error()
                    presentToast(.info(title: nil, text: AyuLocalization.string(.ghostToggleFailed), timeout: 2.0, customUndoText: nil))
                }
            }
        )),
        .action(ContextMenuActionItem(
            text: AyuLocalization.string(.quickMenuToggleStreamer),
            icon: { theme in
                if state.streamerModeActive {
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor)
                } else {
                    return UIImage()
                }
            },
            action: { _, f in
                f(.default)
                do {
                    let next = try AyuStreamerModeRuntime.toggle()
                    HapticFeedback().impact(.light)
                    let text = AyuLocalization.string(next ? .quickToggleStreamerTurnedOn : .quickToggleStreamerTurnedOff)
                    presentToast(.info(title: nil, text: text, timeout: 2.0, customUndoText: nil))
                } catch {
                    HapticFeedback().error()
                    presentToast(.info(title: nil, text: AyuLocalization.string(.couldNotSaveSetting), timeout: 2.0, customUndoText: nil))
                }
            }
        )),
        .action(ContextMenuActionItem(
            text: AyuLocalization.string(.quickMenuOpenPreferences),
            icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Settings"), color: theme.contextMenu.primaryColor)
                    ?? generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Customize"), color: theme.contextMenu.primaryColor)
            },
            action: { _, f in
                f(.default)
                if let vc = context.sharedContext.makeAyuPreferencesController(context: context) {
                    pushPreferences(vc)
                }
            }
        ))
    ]

    let contextController = makeContextController(
        presentationData: presentationData,
        source: .reference(AyuQuickToggleContextReferenceContentSource(sourceView: sourceView)),
        items: .single(ContextController.Items(content: .list(items))),
        gesture: gesture
    )
    presentController(contextController)
}
