import UIKit

@MainActor
final class NoticePresenter {
    private struct Notice {
        let title:String
        let message:String
        let button:String
        let onCancel: (() -> Void)?
        var canPresent: () -> Bool = { true }
        let configure: ((UIAlertController) -> Void)?
        let action: (UIAlertController) -> Void
    }
    private var queue = [Notice]()
    private var current:Notice?
    func show(_ title:String,message:String,button:String = "OK",onCancel: (() -> Void)? = nil,
              canPresent: @escaping () -> Bool = { true }, action:(() -> Void)? = nil) {
        guard canPresent() else { return }
        queue.removeAll { !$0.canPresent() }
        if current?.title == title && current?.message == message { return }
        if queue.contains(where:{ $0.title == title && $0.message == message }) { return }
        queue.append(Notice(title:title,message:message,button:button,onCancel:onCancel,canPresent:canPresent,configure:nil,action:{ _ in action?() }))
        presentNext()
    }
    func confirmPasswords(initial: String, onCancel: @escaping () -> Void, onConfirm: @escaping (String, String) -> Void) {
        let prompt = Notice(title: "Confirm password", message: "", button: "Confirm", onCancel: onCancel, configure: { dialog in
            for (label, value) in [("Password", initial), ("Confirm password", "")] {
                dialog.addTextField { field in
                    field.placeholder = label
                    field.accessibilityLabel = label
                    field.isSecureTextEntry = true
                    field.textContentType = .newPassword
                    field.text = value
                }
            }
        }, action: { dialog in
            guard let fields = dialog.textFields, fields.count == 2 else { return }
            onConfirm(fields[0].text ?? "", fields[1].text ?? "")
        })
        queue.append(prompt)
        presentNext()
    }
    private func presentNext() {
        queue.removeAll { !$0.canPresent() }
        guard current == nil, let info = queue.first else { return }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var controller = scene?.windows.first(where:\.isKeyWindow)?.rootViewController
        while let next = controller?.presentedViewController { controller = next }
        guard let controller, controller.view.window != nil, !controller.isBeingDismissed,
              !controller.isBeingPresented, !(controller is UIAlertController) else {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.35) { [weak self] in self?.presentNext() }
            return
        }
        queue.removeFirst()
        current = info
        let dialog = UIAlertController(title:info.title,message:info.message.isEmpty ? nil : info.message,preferredStyle:.alert)
        info.configure?(dialog)
        func finish(_ dialog: UIAlertController, _ perform:Bool) {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.35) { [weak self] in
                self?.current = nil
                if perform { info.action(dialog) } else { info.onCancel?() }
                self?.presentNext()
            }
        }
        if info.onCancel != nil { dialog.addAction(UIAlertAction(title:"Cancel",style:.cancel) { [weak dialog] _ in if let dialog { finish(dialog, false) } }) }
        dialog.addAction(UIAlertAction(title:info.button,style:.default) { [weak dialog] _ in if let dialog { finish(dialog, true) } })
        controller.present(dialog,animated:true)
    }
}

