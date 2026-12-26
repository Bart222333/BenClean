import AppKit

extension NSView {
    /// 递归查找带指定 identifier 的子视图（NSView 原生只有 view(withTag:)）
    func subview(withIdentifier identifier: NSUserInterfaceItemIdentifier) -> NSView? {
        if self.identifier == identifier { return self }
        for sub in subviews {
            if let found = sub.subview(withIdentifier: identifier) { return found }
        }
        return nil
    }
}
