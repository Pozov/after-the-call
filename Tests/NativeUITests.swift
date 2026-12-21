import AppKit

@main struct NativeUITests {
    @MainActor static func main() {
        let app=NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let library=Library(rootOverride:URL(fileURLWithPath:CommandLine.arguments[2]))
        let controller=CallWindowController(library:library)
        let window=controller.window!
        window.orderFrontRegardless()
        window.contentView!.layoutSubtreeIfNeeded()
        DispatchQueue.main.asyncAfter(deadline:.now()+1) {
            let root=controller.root
            root.layoutSubtreeIfNeeded()
            for (name,view) in [("record",controller.recordButton as NSView),("import",controller.importButton as NSView),("search",controller.search as NSView),("system",controller.systemToggle as NSView)] {
                let frame=view.convert(view.bounds,to:root)
                guard !view.isHiddenOrHasHiddenAncestor,frame.width>30,frame.height>10,root.bounds.contains(frame) else {fputs("FAIL: \(name) not visible \(frame)\n",stderr);exit(1)}
                print("PASS: visible \(name): \(frame)")
            }
            let bitmap=root.bitmapImageRepForCachingDisplay(in:root.bounds)!
            root.cacheDisplay(in:root.bounds,to:bitmap)
            try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
            controller.systemToggle.state = .off
            controller.toggleSystem()
            guard !library.includeSystem else {exit(1)}
            print("PASS: system audio toggle updates recording settings")
            let call=Call(title:"Проверка интерфейса",segments:[Segment(start:12,text:"Макет уже готов. Завтра отправить заказчику.")],summary:"Макет готов",tasks:[ActionItem(text:"Отправить макет завтра")])
            library.calls=[call];library.selection=call.id;controller.refresh()
            guard !controller.detailHeader.isHidden,controller.welcome.isHidden else {exit(1)}
            for tab in 0...2 {
                controller.tabs.selectedSegment=tab;controller.changeTab()
                guard controller.bodyScroll.isHidden == (tab==1),controller.tasksScroll.isHidden == (tab != 1) else {exit(1)}
            }
            print("PASS: call details and all three tabs")
            let settings = APISettingsPanel(groqKey: "", routerKey: "")
            let alert = NSAlert(); alert.messageText = "Обработка через API"; alert.accessoryView = settings
            alert.layout(); alert.window.contentView!.layoutSubtreeIfNeeded()
            for field in [settings.groq, settings.router] {
                let frame = field.convert(field.bounds, to: settings)
                guard frame.width > 400, frame.height > 15, settings.bounds.contains(frame) else { fatalError("Settings field clipped") }
            }
            print("PASS: both API key fields fit Settings")
            app.terminate(nil)
        }
        withExtendedLifetime(controller) {app.run()}
    }
}
