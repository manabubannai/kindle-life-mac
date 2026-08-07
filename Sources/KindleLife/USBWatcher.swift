import Foundation
import IOKit
import IOKit.usb

/// KindleのUSB接続をIOKitで監視する。
/// 現行世代（MTP機）はボリュームとしてマウントされないため、
/// NSWorkspaceのマウント通知では検知できない → USBデバイスの出現（vendor 0x1949 = Lab126/Amazon）を直接見る。
final class USBWatcher {
    static let kindleVendorID = 0x1949

    private var notifyPort: IONotificationPortRef?
    private var addedIterator: io_iterator_t = 0
    var onKindleAttached: (() -> Void)?

    /// 監視開始。既に接続済みの端末があればその場で1回発火する
    func start() {
        guard notifyPort == nil else { return }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        notifyPort = port
        let source = IONotificationPortGetRunLoopSource(port).takeUnretainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)

        let matching = IOServiceMatching("IOUSBHostDevice")! as NSMutableDictionary
        matching["idVendor"] = Self.kindleVendorID

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOServiceMatchingCallback = { refcon, iterator in
            guard let refcon else { return }
            let watcher = Unmanaged<USBWatcher>.fromOpaque(refcon).takeUnretainedValue()
            let found = watcher.drain(iterator)
            if found {
                watcher.onKindleAttached?()
            }
        }
        let kr = IOServiceAddMatchingNotification(
            port, kIOFirstMatchNotification, matching, callback, selfPtr, &addedIterator)
        guard kr == KERN_SUCCESS else { return }

        // 初回drainで通知を有効化。既に挿さっていればここで検知される
        if drain(addedIterator) {
            onKindleAttached?()
        }
    }

    /// イテレータを空にする（空にしないと次の通知が来ない）。1つでも居ればtrue
    @discardableResult
    private func drain(_ iterator: io_iterator_t) -> Bool {
        var found = false
        while case let service = IOIteratorNext(iterator), service != 0 {
            IOObjectRelease(service)
            found = true
        }
        return found
    }

    deinit {
        if addedIterator != 0 { IOObjectRelease(addedIterator) }
        if let port = notifyPort { IONotificationPortDestroy(port) }
    }
}
