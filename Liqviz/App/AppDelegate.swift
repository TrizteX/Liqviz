// The app: the notch window, the menu bar item, Settings and Permissions windows, and the hover zone.

import AppKit
import ServiceManagement
import SwiftUI

extension AppDelegate {
    /// Tick the current visualizer in the menu each time it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        for mi in menu.items where mi.tag != 0 { mi.state = mi.tag == player.visualizer.rawValue ? .on : .off }
        menu.items.first { $0.identifier?.rawValue == "login" }?.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var panel: NSPanel!
    var settingsWindow: NSPanel?
    var statusItem: NSStatusItem?
    private var geometry: NotchGeometry?

    /// Menu bar icon: visualizer choice, settings, quit.
    func makeStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // The strand glyph (Liqviz/Icon/make-icon.swift) as a template image, so it follows the menu bar's appearance.
        let glyph = NSImage(named: "MenuBarIcon") ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: "Liqviz")
        glyph?.isTemplate = true
        glyph?.accessibilityDescription = "Liqviz"
        item.button?.image = glyph
        let menu = NSMenu()
        menu.addItem(NSMenuItem.sectionHeader(title: "Visualizer"))
        for v in Visualizer.allCases {
            let mi = menu.addItem(withTitle: v.title, action: #selector(pickVisualizer(_:)), keyEquivalent: "")
            mi.target = self
            mi.tag = v.rawValue
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Permissions…", action: #selector(showWelcome), keyEquivalent: "").target = self
        let login = menu.addItem(withTitle: "Launch at login", action: #selector(toggleLoginItem), keyEquivalent: "")
        login.target = self
        login.identifier = NSUserInterfaceItemIdentifier("login")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    @objc func showSettings() {
        settingsWindow?.center()
        settingsWindow?.orderFrontRegardless()
    }

    @objc func pickVisualizer(_ sender: NSMenuItem) {
        player.visualizer = Visualizer(rawValue: sender.tag) ?? .waves
    }

    @objc func toggleLoginItem() {
        let s = SMAppService.mainApp
        do { if s.status == .enabled { try s.unregister() } else { try s.register() } } catch { NSLog("Launch at login: \(error)") }
    }

    @objc func showWelcome() {
        if welcomeWindow == nil {
            let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 360),
                            styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
            w.title = "Welcome to Liqviz"
            w.level = .floating
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: WelcomeView { [weak w] in
                UserDefaults.standard.set(true, forKey: "welcomed")
                w?.close()
            })
            welcomeWindow = w
        }
        welcomeWindow?.center()
        welcomeWindow?.orderFrontRegardless()
    }

    func applicationWillTerminate(_ n: Notification) {
        Helpers.shared.stopAll()
    }

    let player = Player()
    var welcomeWindow: NSPanel?
    func applicationDidFinishLaunching(_ n: Notification) {
        // Before the audio helper starts, so its audio prompt follows a cleared entry.
        let repaired = PermissionRepair.runIfNeeded()
        Helpers.shared.start(stems: player.visualizer.usesStems)
        AudioHeartbeat.shared.start()
        StemFeed.shared.start()
        player.start()
        if repaired || !UserDefaults.standard.bool(forKey: "welcomed") { showWelcome() }
        panel = NSPanel(contentRect: .zero,
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .mainMenu + 3
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        updateNotchDisplay()
        // Settings window: opened only from the menu bar icon.
        let tw = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 760),
                         styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel], backing: .buffered, defer: false)
        tw.title = "Settings"
        tw.level = .floating
        tw.isFloatingPanel = true
        tw.becomesKeyOnlyIfNeeded = true
        tw.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        tw.contentView = NSHostingView(rootView: SettingsView())
        settingsWindow = tw
        tw.isReleasedWhenClosed = false
        makeStatusItem()
        // Hover: the panel takes clicks only while the pointer is over the notch and glass; elsewhere clicks pass
        // through to whatever is underneath.
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let geo = self.geometry else { return }
                let pointer = NSEvent.mouseLocation
                let inside = geo.hoverFrame.contains(pointer)
                let overArtwork = inside && geo.artworkFrame.contains(pointer)
                if overArtwork != self.player.hoveringArtwork { self.player.hoveringArtwork = overArtwork }
                let overNext = inside && geo.rightSlotFrame.contains(pointer) && Tuning.shared.rightSlot.resolved(for: self.player.nextTrack) == .upNext
                if overNext != self.player.hoveringNextArtwork { self.player.hoveringNextArtwork = overNext }
                if inside != self.player.hovering {
                    self.player.hovering = inside
                    self.panel.ignoresMouseEvents = !inside
                }
            }
        }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        updateNotchDisplay()
    }

    private func updateNotchDisplay() {
        guard let panel else { return }
        let displays = NSScreen.screens.map { screen in
            (screen, NotchGeometry(displayFrame: screen.frame, topInset: screen.safeAreaInsets.top,
                                   leftArea: screen.auxiliaryTopLeftArea, rightArea: screen.auxiliaryTopRightArea))
        }
        guard let (screen, geo) = displays.first(where: { $0.1.hasHardwareNotch }) ?? displays.first else {
            geometry = nil
            panel.orderOut(nil)
            Backdrop.shared.configure(nil)
            return
        }
        if geometry != geo {
            geometry = geo
            panel.setFrame(geo.windowFrame, display: true)
            panel.contentView = FirstClickHost(rootView: NotchView(geo: geo).environmentObject(player))
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
        let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        Backdrop.shared.configure(displayID.map {
            Backdrop.Region(displayID: $0, rect: geo.captureRect, scale: screen.backingScaleFactor)
        })
    }
}

/// The notch panel never becomes key, so its buttons must act on the first click.
final class FirstClickHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
