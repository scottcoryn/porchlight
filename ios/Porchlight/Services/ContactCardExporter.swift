import Foundation
import UIKit

enum ContactCardExporter {
    static let fileName = "Porchlight-WakeUp.vcf"

    static func vcf(phoneNumber: String) -> String {
        """
        BEGIN:VCARD
        VERSION:3.0
        N:Porchlight;Wake-Up;;;
        FN:Porchlight Wake-Up
        ORG:Porchlight
        TEL;TYPE=CELL,VOICE:\(phoneNumber)
        NOTE:Porchlight overnight wake-up calls. Turn on Emergency Bypass for Ringtone so this contact can ring through Silent Mode and Sleep Focus.
        END:VCARD
        """
    }

    static func writeTemporaryCard(phoneNumber: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        try vcf(phoneNumber: phoneNumber).write(to: url, atomically: true, encoding: .utf8)
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        let contents = (try? String(contentsOf: url, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard FileManager.default.fileExists(atPath: url.path),
              values.isRegularFile == true,
              (values.fileSize ?? 0) > 0,
              !contents.isEmpty
        else {
            throw APIError.message("Porchlight could not write the contact card. Try again.")
        }
        return url
    }
}

enum ActivitySharePresenter {
    @MainActor
    static func present(items: [Any], onComplete: @escaping (Bool) -> Void) {
        guard let presenter = topViewController() else {
            onComplete(false)
            return
        }
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in
            DispatchQueue.main.async {
                onComplete(completed)
            }
        }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX,
                y: presenter.view.bounds.midY,
                width: 1,
                height: 1
            )
            popover.permittedArrowDirections = []
        }
        presenter.present(controller, animated: true)
    }

    @MainActor
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
            ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}
