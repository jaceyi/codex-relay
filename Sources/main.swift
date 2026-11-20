import AppKit
import SwiftUI

// The same signed executable reads Keychain items for both the editor and Codex.
if CommandLine.arguments.dropFirst().first == "--credential" {
    guard CommandLine.arguments.count == 3, let id = UUID(uuidString: CommandLine.arguments[2]) else { exit(2) }
    do { let key = try Vault.read(id); FileHandle.standardOutput.write(Data((key + "\n").utf8)); exit(0) }
    catch { FileHandle.standardError.write(Data("Relay 无法静默读取该厂商的密钥。请在 Relay 的厂商编辑页授权钥匙串访问，或重新填写并保存 API Key。\n".utf8)); exit(1) }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow?
    func applicationDidFinishLaunching(_ notification: Notification) {
        let appMenu = NSMenu()
        let item = NSMenuItem()
        appMenu.addItem(item)
        let menu = NSMenu(title:"Relay")
        menu.addItem(withTitle:"关于 Relay",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        menu.addItem(.separator())
        menu.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        menu.addItem(withTitle:"退出 Relay",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        item.submenu=menu
        let edit = NSMenu(title:"编辑")
        for (name, action, shortcut) in [("撤销","undo:","z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle:name,action:Selector(action),keyEquivalent:shortcut)
        }
        let editItem = NSMenuItem(); editItem.submenu=edit; appMenu.addItem(editItem)
        NSApp.mainMenu=appMenu
        let panel = Panel()
        let win = RelayWindow(contentRect:NSRect(x:0,y:0,width:430,height:408),
                           styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        win.acceptsMouseMovedEvents = true
        win.title="Relay"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent=true
        win.backgroundColor=NSColor(Ink.paper)
        win.appearance=NSAppearance(named:.aqua)
        win.contentMinSize=NSSize(width:420,height:370)
        win.contentMaxSize=NSSize(width:600,height:720)
        win.isReleasedWhenClosed=false
        win.contentView=RelayHostingView(rootView:Dashboard(panel:panel).reportHandCursors(to: win))
        win.center(); win.setFrameAutosaveName("RelaySwitch.Main.v1")
        win.delegate = self
        self.window=win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }
    func windowWillBeginSheet(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            if let content = self?.window?.attachedSheet?.contentView {
                installSheetButtonCursors(in: content)
            }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { true }
}
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
}
