import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import AyuUI

private func ayuColorHexRGB(_ color: UIColor) -> UInt32 {
    var red: CGFloat = 0.0
    var green: CGFloat = 0.0
    var blue: CGFloat = 0.0
    var alpha: CGFloat = 0.0
    if color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
        let r = UInt32(max(0.0, min(1.0, red)) * 255.0)
        let g = UInt32(max(0.0, min(1.0, green)) * 255.0)
        let b = UInt32(max(0.0, min(1.0, blue)) * 255.0)
        return (r << 16) | (g << 8) | b
    }
    var white: CGFloat = 0.0
    if color.getWhite(&white, alpha: &alpha) {
        let w = UInt32(max(0.0, min(1.0, white)) * 255.0)
        return (w << 16) | (w << 8) | w
    }
    return 0x000000
}

public func ayuThemePalette(from theme: PresentationTheme) -> AyuThemePalette {
    return AyuThemePalette(
        isDark: theme.overallDarkAppearance,
        backgroundColorHex: ayuColorHexRGB(theme.list.blocksBackgroundColor),
        sectionBackgroundColorHex: ayuColorHexRGB(theme.list.itemBlocksBackgroundColor),
        primaryTextColorHex: ayuColorHexRGB(theme.list.itemPrimaryTextColor),
        secondaryTextColorHex: ayuColorHexRGB(theme.list.itemSecondaryTextColor),
        accentColorHex: ayuColorHexRGB(theme.list.itemAccentColor),
        destructiveColorHex: ayuColorHexRGB(theme.list.itemDestructiveColor),
        separatorColorHex: ayuColorHexRGB(theme.list.itemBlocksSeparatorColor)
    )
}

/// Thin Telegram `ViewController` host wrapping `AyuUI` UIKit table view controllers inside
/// an embedded `UINavigationController` so drill-down navigation and bar items integrate cleanly
/// with Telegram's `NavigationBar`, safe-area layout, and dynamic light/dark theme updates.
public final class AyuHostViewController: ViewController, UINavigationControllerDelegate {
    private let context: AccountContext
    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?
    private let defaultTitle: String
    private let makeRootController: (AyuThemePalette, @escaping () -> Void) -> UIViewController
    private var embeddedNavigationController: UINavigationController?

    public init(
        context: AccountContext,
        title: String,
        makeRootController: @escaping (AyuThemePalette, @escaping () -> Void) -> UIViewController
    ) {
        self.context = context
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        self.defaultTitle = title
        self.makeRootController = makeRootController

        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData))

        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style
        self.title = title
        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.Common_Back, style: .plain, target: nil, action: nil)

        self.scrollToTop = { [weak self] in
            guard let strongSelf = self,
                  let tableViewController = strongSelf.embeddedNavigationController?.topViewController as? UITableViewController else {
                return
            }
            let topOffset = CGPoint(x: 0.0, y: -tableViewController.tableView.adjustedContentInset.top)
            tableViewController.tableView.setContentOffset(topOffset, animated: true)
        }

        self.attemptNavigation = { [weak self] _ in
            if let embeddedNav = self?.embeddedNavigationController, embeddedNav.viewControllers.count > 1 {
                let _ = embeddedNav.popViewController(animated: true)
                return false
            }
            return true
        }

        self.presentationDataDisposable = (context.sharedContext.presentationData
        |> deliverOnMainQueue).startStrict(next: { [weak self] presentationData in
            guard let strongSelf = self else {
                return
            }
            let previousTheme = strongSelf.presentationData.theme
            let previousStrings = strongSelf.presentationData.strings
            strongSelf.presentationData = presentationData
            if previousTheme !== presentationData.theme || previousStrings !== presentationData.strings {
                strongSelf.updateThemeAndStrings()
            }
        })
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.presentationDataDisposable?.dispose()
    }

    override public func loadDisplayNode() {
        self.displayNode = ViewControllerTracingNode()
        self.displayNode.backgroundColor = self.presentationData.theme.list.blocksBackgroundColor
        self.displayNode.view.overrideUserInterfaceStyle = self.presentationData.theme.overallDarkAppearance ? .dark : .light

        let palette = ayuThemePalette(from: self.presentationData.theme)
        let rootController = self.makeRootController(palette, { [weak self] in
            self?.dismissHost()
        })
        let embeddedNav = UINavigationController(rootViewController: rootController)
        embeddedNav.setNavigationBarHidden(true, animated: false)
        embeddedNav.delegate = self
        embeddedNav.view.backgroundColor = self.presentationData.theme.list.blocksBackgroundColor
        embeddedNav.overrideUserInterfaceStyle = self.presentationData.theme.overallDarkAppearance ? .dark : .light
        self.embeddedNavigationController = embeddedNav

        self.addChild(embeddedNav)
        self.displayNode.view.addSubview(embeddedNav.view)
        embeddedNav.didMove(toParent: self)

        rootController.loadViewIfNeeded()
        self.syncNavigationItem(from: rootController)

        self.displayNodeDidLoad()
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)

        guard let embeddedNav = self.embeddedNavigationController else {
            return
        }
        let navigationHeight = self.cleanNavigationHeight
        let contentFrame = CGRect(
            x: 0.0,
            y: navigationHeight,
            width: layout.size.width,
            height: max(0.0, layout.size.height - navigationHeight)
        )
        transition.updateFrame(view: embeddedNav.view, frame: contentFrame)

        let viewSafeInsets = self.view.safeAreaInsets
        let targetSafeInsets = UIEdgeInsets(
            top: 0.0,
            left: max(0.0, layout.safeInsets.left - viewSafeInsets.left),
            bottom: max(0.0, max(layout.intrinsicInsets.bottom, layout.safeInsets.bottom) - viewSafeInsets.bottom),
            right: max(0.0, layout.safeInsets.right - viewSafeInsets.right)
        )
        if embeddedNav.additionalSafeAreaInsets != targetSafeInsets {
            embeddedNav.additionalSafeAreaInsets = targetSafeInsets
        }
    }

    public func navigationController(
        _ navigationController: UINavigationController,
        didShow viewController: UIViewController,
        animated: Bool
    ) {
        self.syncNavigationItem(from: viewController)
    }

    private func syncNavigationItem(from viewController: UIViewController?) {
        let resolvedTitle = viewController?.title
        if let resolvedTitle = resolvedTitle, !resolvedTitle.isEmpty {
            self.title = resolvedTitle
        } else {
            self.title = self.defaultTitle
        }

        if let rightItems = viewController?.navigationItem.rightBarButtonItems, !rightItems.isEmpty {
            self.navigationItem.rightBarButtonItems = rightItems
        } else if let rightItem = viewController?.navigationItem.rightBarButtonItem {
            self.navigationItem.rightBarButtonItems = [rightItem]
        } else {
            self.navigationItem.rightBarButtonItems = nil
        }

        let embeddedDepth = self.embeddedNavigationController?.viewControllers.count ?? 0
        if embeddedDepth > 1 {
            self.navigationItem.leftBarButtonItem = UIBarButtonItem(
                title: self.presentationData.strings.Common_Back,
                style: .plain,
                target: self,
                action: #selector(self.popEmbeddedController)
            )
        } else {
            self.navigationItem.leftBarButtonItem = nil
        }
    }

    @objc private func popEmbeddedController() {
        let _ = self.embeddedNavigationController?.popViewController(animated: true)
    }

    private func dismissHost() {
        if let navigationController = self.navigationController as? NavigationController {
            let _ = navigationController.popViewController(animated: true)
        } else {
            self.dismiss()
        }
    }

    private func applyPalette(_ palette: AyuThemePalette, to viewController: UIViewController) {
        if let themeable = viewController as? AyuThemeableViewController {
            themeable.applyThemePalette(palette)
        }
    }

    private func updateThemeAndStrings() {
        let theme = self.presentationData.theme
        self.statusBar.statusBarStyle = theme.rootController.statusBarStyle.style
        self.navigationBar?.updatePresentationData(NavigationBarPresentationData(presentationData: self.presentationData), transition: .immediate)
        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.Common_Back, style: .plain, target: nil, action: nil)

        if self.isNodeLoaded {
            self.displayNode.backgroundColor = theme.list.blocksBackgroundColor
            let interfaceStyle: UIUserInterfaceStyle = theme.overallDarkAppearance ? .dark : .light
            self.displayNode.view.overrideUserInterfaceStyle = interfaceStyle
            if let embeddedNav = self.embeddedNavigationController {
                embeddedNav.view.backgroundColor = theme.list.blocksBackgroundColor
                embeddedNav.overrideUserInterfaceStyle = interfaceStyle
                let palette = ayuThemePalette(from: theme)
                for controller in embeddedNav.viewControllers {
                    self.applyPalette(palette, to: controller)
                }
                self.syncNavigationItem(from: embeddedNav.topViewController)
            }
        }
    }
}

public func makeAyuPreferencesController(context: AccountContext) -> ViewController {
    let accountUserId = String(context.account.peerId.id._internalGetInt64Value())
    return AyuHostViewController(
        context: context,
        title: "AyuGram Preferences",
        makeRootController: { palette, _ in
            return AyuPreferencesViewController(
                accountUserId: accountUserId,
                palette: palette,
                onDismiss: nil
            )
        }
    )
}

public func makeAyuEditHistoryController(
    context: AccountContext,
    userId: Int64,
    dialogId: Int64,
    messageId: Int64,
    currentText: String?,
    currentEditDate: Int64?
) -> ViewController {
    return AyuHostViewController(
        context: context,
        title: "Edit History",
        makeRootController: { palette, _ in
            return AyuEditHistoryViewController(
                userId: userId,
                dialogId: dialogId,
                messageId: messageId,
                currentText: currentText,
                currentEditDate: currentEditDate,
                palette: palette
            )
        }
    )
}

public func makeAyuDeletedMessagesController(
    context: AccountContext,
    userId: Int64,
    dialogId: Int64?,
    peerTitle: String? = nil
) -> ViewController {
    let title = peerTitle.flatMap { $0.isEmpty ? nil : "Deleted · \($0)" } ?? "Deleted Messages"
    return AyuHostViewController(
        context: context,
        title: title,
        makeRootController: { palette, _ in
            return AyuDeletedMessagesViewController(
                userId: userId,
                dialogId: dialogId,
                peerTitle: peerTitle,
                palette: palette
            )
        }
    )
}

public func makeAyuMessageDetailsController(
    context: AccountContext,
    payload: AyuMessageDetailsPayload
) -> ViewController {
    return AyuHostViewController(
        context: context,
        title: "Message Details",
        makeRootController: { palette, _ in
            return AyuMessageDetailsViewController(
                payload: payload,
                palette: palette
            )
        }
    )
}

public func makeAyuFiltersController(
    context: AccountContext,
    dialogId: Int64? = nil,
    peerTitle: String? = nil
) -> ViewController {
    let trimmed = peerTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let title: String
    if let dialogId = dialogId {
        title = trimmed.isEmpty ? "Chat Filters (\(dialogId))" : "\(trimmed) Filters"
    } else {
        title = "Regex Filters"
    }
    return AyuHostViewController(
        context: context,
        title: title,
        makeRootController: { palette, _ in
            return AyuFiltersViewController(
                dialogId: dialogId,
                peerTitle: peerTitle,
                palette: palette
            )
        }
    )
}
