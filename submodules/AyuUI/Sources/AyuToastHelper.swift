#if canImport(UIKit)
import UIKit

@MainActor
internal enum AyuToastHelper {
    private static let toastTag = 0x4159_5554

    static func copyToClipboard(
        _ text: String,
        feedbackMessage: String,
        in viewController: UIViewController,
        palette: AyuThemePalette
    ) {
        UIPasteboard.general.string = text
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
        Self.show(message: feedbackMessage, in: viewController, palette: palette)
    }

    static func show(
        message: String,
        in viewController: UIViewController,
        palette: AyuThemePalette
    ) {
        guard let hostView = viewController.navigationController?.view ?? viewController.view else {
            return
        }

        hostView.viewWithTag(Self.toastTag)?.removeFromSuperview()

        let container = UIView()
        container.tag = Self.toastTag
        container.isUserInteractionEnabled = false
        container.translatesAutoresizingMaskIntoConstraints = false
        container.layer.cornerRadius = 18.0
        container.layer.masksToBounds = true
        container.backgroundColor = palette.isDark
            ? UIColor(white: 0.22, alpha: 0.94)
            : UIColor(white: 0.12, alpha: 0.90)

        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = message
        label.font = UIFont.systemFont(ofSize: 13.0, weight: .semibold)
        label.textColor = UIColor.white
        label.textAlignment = .center
        label.numberOfLines = 2
        container.addSubview(label)

        hostView.addSubview(container)

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 9.0),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -9.0),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16.0),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16.0),

            container.centerXAnchor.constraint(equalTo: hostView.centerXAnchor),
            container.leadingAnchor.constraint(greaterThanOrEqualTo: hostView.safeAreaLayoutGuide.leadingAnchor, constant: 24.0),
            container.trailingAnchor.constraint(lessThanOrEqualTo: hostView.safeAreaLayoutGuide.trailingAnchor, constant: -24.0),
            container.bottomAnchor.constraint(equalTo: hostView.safeAreaLayoutGuide.bottomAnchor, constant: -20.0),
        ])

        hostView.layoutIfNeeded()

        container.alpha = 0.0
        container.transform = CGAffineTransform(translationX: 0.0, y: 10.0)

        UIView.animate(
            withDuration: 0.20,
            delay: 0.0,
            options: [.curveEaseOut, .allowUserInteraction]
        ) {
            container.alpha = 1.0
            container.transform = .identity
        } completion: { _ in
            UIView.animate(
                withDuration: 0.25,
                delay: 1.35,
                options: [.curveEaseIn, .allowUserInteraction]
            ) {
                container.alpha = 0.0
                container.transform = CGAffineTransform(translationX: 0.0, y: 6.0)
            } completion: { _ in
                if container.superview != nil {
                    container.removeFromSuperview()
                }
            }
        }
    }
}
#endif
