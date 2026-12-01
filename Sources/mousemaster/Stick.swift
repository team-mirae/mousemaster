import Foundation
import IOKit.hid

/// Reads the Thrustmaster AVA Base (VID 0x044F, PID 0x0415) via IOHIDManager.
/// Button numbers in Config assume the F/A-18C Hornet grip; other grips may differ.
/// Report: 32 buttons, hat, 8 × 16-bit axes; X/Y are 0…65535 with center 32768.
final class Stick {
    static let vendorID = 0x044F
    static let productID = 0x0415

    /// Normalized deflection, −1…1. +x right, +y toward the user (HID convention: forward is negative).
    var onAxes: ((Double, Double) -> Void)?
    var onButton: ((Int, Bool) -> Void)?
    /// Hat switch: 0 = up, clockwise to 7 = up-left; nil = centered.
    var onHat: ((Int?) -> Void)?
    var onConnect: (() -> Void)?
    var onDisconnect: (() -> Void)?
    var verbose = false

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private var x = 0.0, y = 0.0

    func start() {
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDVendorIDKey: Stick.vendorID,
            kIOHIDProductIDKey: Stick.productID,
        ] as CFDictionary)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, device in
            let name = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "?"
            log("connected: \(name)")
            Unmanaged<Stick>.fromOpaque(ctx!).takeUnretainedValue().onConnect?()
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, _ in
            let me = Unmanaged<Stick>.fromOpaque(ctx!).takeUnretainedValue()
            log("disconnected")
            me.x = 0; me.y = 0
            me.onDisconnect?()
        }, ctx)
        IOHIDManagerRegisterInputValueCallback(manager, { ctx, _, _, value in
            Unmanaged<Stick>.fromOpaque(ctx!).takeUnretainedValue().handle(value)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let r = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        if r != kIOReturnSuccess { log(String(format: "IOHIDManagerOpen failed: 0x%08x", r)) }
        let count = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>)?.count ?? 0
        if count == 0 { log("waiting for AVA Base…") }
    }

    private func handle(_ value: IOHIDValue) {
        let el = IOHIDValueGetElement(value)
        let page = IOHIDElementGetUsagePage(el), usage = IOHIDElementGetUsage(el)
        let raw = IOHIDValueGetIntegerValue(value)
        if verbose { log(String(format: "page=0x%02x usage=0x%02x value=%d", page, usage, raw)) }

        switch (page, usage) {
        case (UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_X)):
            x = normalize(raw, el); onAxes?(x, y)
        case (UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Y)):
            y = normalize(raw, el); onAxes?(x, y)
        case (UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Hatswitch)):
            onHat?((0...7).contains(raw) ? raw : nil)
        case (UInt32(kHIDPage_Button), _):
            onButton?(Int(usage), raw != 0)
        default:
            break
        }
    }

    private func normalize(_ raw: Int, _ el: IOHIDElement) -> Double {
        let lo = Double(IOHIDElementGetLogicalMin(el)), hi = Double(IOHIDElementGetLogicalMax(el))
        let center = (lo + hi + 1) / 2  // 32768 for 0…65535
        let v = (Double(raw) - center) / ((hi - lo) / 2)
        return max(-1, min(1, v))
    }
}
