import AppKit

let args = CommandLine.arguments
if args.count >= 3, args[1] == "--snapshot" {
    snapshot(args[2], args.count > 3 ? args[3] : nil)
} else {
    let delegate = App()
    NSApplication.shared.delegate = delegate
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.run()
}
