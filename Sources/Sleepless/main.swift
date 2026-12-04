import AppKit

let app = NSApplication.shared
let controller = StatusController()

app.setActivationPolicy(.accessory)
app.run()
