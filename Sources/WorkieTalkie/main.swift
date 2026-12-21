import AppKit

// Workie Talkie — a menu-bar walkie-talkie for teammates on the same Wi-Fi.
// Entry point: run as a background "accessory" app (menu bar only, no Dock icon).

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
