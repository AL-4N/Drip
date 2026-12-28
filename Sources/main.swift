import AppKit

if CommandLine.arguments.contains(Cutout.flag) {           // the short-lived helper, see Cutout.swift
    Cutout.runHelper()
    exit(0)
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = App()
app.delegate = delegate
app.run()
