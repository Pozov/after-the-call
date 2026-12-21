import AppKit
import Combine
import UniformTypeIdentifiers

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var library: Library?
    private var quitting = false
    private var readyToQuit = false
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if readyToQuit { return .terminateNow }
        if quitting { return .terminateCancel }
        guard let library = Self.library else { return .terminateNow }
        if library.busy {
            let alert = NSAlert()
            alert.messageText = library.recording ? "Сохранить запись и выйти?" : "Остановить обработку и выйти?"
            alert.informativeText = "Запись и готовые результаты сохранятся на Mac. Текущие API-запросы будут отменены."
            alert.addButton(withTitle: library.recording ? "Сохранить и выйти" : "Остановить и выйти")
            alert.addButton(withTitle: "Продолжить работу")
            guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        }
        library.stopPlayback()
        if !library.recording { library.cancel(); return .terminateNow }
        quitting = true
        Task { await library.stop(process: false); readyToQuit = true; sender.terminate(nil) }
        return .terminateCancel
    }
}

#if !SNAPSHOT
@main struct AfterTheCallApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let library = Library()
        let delegate = AppDelegate()
        AppDelegate.library = library
        app.delegate = delegate
        let controller = CallWindowController(library: library)
        controller.installMenu()
        controller.showWindow(nil)
        app.activate(ignoringOtherApps: true)
        withExtendedLifetime((library, delegate, controller)) { app.run() }
    }
}
#endif

@MainActor final class CommandButton: NSButton {
    var command: (() -> Void)?
    init(_ title: String, action: @escaping () -> Void) {
        command = action
        super.init(frame: .zero)
        self.title = title; bezelStyle = .rounded; target = self; self.action = #selector(invoke)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    @objc private func invoke() { command?() }
}

@MainActor final class CallWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSTextViewDelegate {
    let library: Library
    let root = NSView()
    let sidebar = NSView()
    let content = NSView()
    let recordButton = CommandButton("Записать звонок", action: {})
    let importButton = CommandButton("Импорт аудио", action: {})
    let cancelButton = CommandButton("Остановить обработку", action: {})
    let systemToggle = NSButton(checkboxWithTitle: "Записывать звук собеседников", target: nil, action: nil)
    let phaseLabel = NSTextField(labelWithString: "")
    let progress = NSProgressIndicator()
    let search = NSSearchField()
    let table = NSTableView()
    let titleField = NSTextField(string: "")
    let metadata = NSTextField(labelWithString: "")
    let tabs = NSSegmentedControl(labels: ["Итоги", "Задачи", "Расшифровка"], trackingMode: .selectOne, target: nil, action: nil)
    let detailHeader = NSView()
    let bodyScroll = NSScrollView()
    let textView = NSTextView()
    let tasksScroll = NSScrollView()
    let taskStack = NSStackView()
    let welcome = NSStackView()
    let playButton = CommandButton("Слушать", action: {})
    let retryButton = CommandButton("Обработать", action: {})
    let exportButton = CommandButton("Экспорт", action: {})
    let folderButton = CommandButton("Файлы", action: {})
    let deleteButton = CommandButton("Удалить", action: {})
    private var observer: AnyCancellable?
    private var rows: [Call] = []
    private var rowSignature = ""
    private var textSignature = ""
    private var taskSignature = ""
    private var showingError = false
    var selected: Call? { library.calls.first { $0.id == library.selection } }
    let green = NSColor(calibratedRed: 0.15, green: 0.37, blue: 0.32, alpha: 1)

    init(library: Library) {
        self.library = library
        let window = NSWindow(contentRect: NSRect(x:0,y:0,width:1120,height:760), styleMask:[.titled,.closable,.miniaturizable,.resizable], backing:.buffered, defer:false)
        super.init(window: window)
        window.title = "After The Call"
        window.minSize = NSSize(width:960,height:640)
        window.center(); window.delegate = self; window.tabbingMode = .disallowed
        window.contentView = root
        build()
        observer = library.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    func windowShouldClose(_ sender: NSWindow) -> Bool { NSApp.terminate(nil); return false }
    private func label(_ text: String, size: CGFloat = 13, bold: Bool = false) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = bold ? .systemFont(ofSize:size,weight:.semibold) : .systemFont(ofSize:size)
        field.translatesAutoresizingMaskIntoConstraints = false
        return field
    }
    private func place(_ view: NSView, in parent: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(view)
    }
    private func pin(_ child: NSView, in parent: NSView, inset: CGFloat = 0) {
        place(child,in:parent)
        NSLayoutConstraint.activate([child.leadingAnchor.constraint(equalTo:parent.leadingAnchor,constant:inset),child.trailingAnchor.constraint(equalTo:parent.trailingAnchor,constant:-inset),child.topAnchor.constraint(equalTo:parent.topAnchor,constant:inset),child.bottomAnchor.constraint(equalTo:parent.bottomAnchor,constant:-inset)])
    }
    private func build() {
        sidebar.wantsLayer = true; sidebar.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        content.wantsLayer = true; content.layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        place(sidebar,in:root); place(content,in:root)
        NSLayoutConstraint.activate([sidebar.leadingAnchor.constraint(equalTo:root.leadingAnchor),sidebar.topAnchor.constraint(equalTo:root.topAnchor),sidebar.bottomAnchor.constraint(equalTo:root.bottomAnchor),sidebar.widthAnchor.constraint(equalToConstant:280),content.leadingAnchor.constraint(equalTo:sidebar.trailingAnchor),content.trailingAnchor.constraint(equalTo:root.trailingAnchor),content.topAnchor.constraint(equalTo:root.topAnchor),content.bottomAnchor.constraint(equalTo:root.bottomAnchor)])
        let heading = label("Библиотека разговоров",size:17,bold:true)
        place(heading,in:sidebar); place(search,in:sidebar)
        search.placeholderString = "Поиск по разговорам"; search.delegate = self
        search.setAccessibilityLabel("Поиск по разговорам")
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        let column = NSTableColumn(identifier:NSUserInterfaceItemIdentifier("calls")); column.width = 264
        table.addTableColumn(column); table.headerView = nil; table.rowHeight = 78
        table.dataSource = self; table.delegate = self; table.backgroundColor = .clear
        table.selectionHighlightStyle = .regular; table.allowsEmptySelection = true
        scroll.documentView = table; place(scroll,in:sidebar)
        let footer = label("Аудио хранится на этом Mac",size:11); footer.textColor = .secondaryLabelColor
        place(footer,in:sidebar)
        NSLayoutConstraint.activate([heading.topAnchor.constraint(equalTo:sidebar.topAnchor,constant:24),heading.leadingAnchor.constraint(equalTo:sidebar.leadingAnchor,constant:18),heading.trailingAnchor.constraint(equalTo:sidebar.trailingAnchor,constant:-18),search.topAnchor.constraint(equalTo:heading.bottomAnchor,constant:16),search.leadingAnchor.constraint(equalTo:sidebar.leadingAnchor,constant:14),search.trailingAnchor.constraint(equalTo:sidebar.trailingAnchor,constant:-14),search.heightAnchor.constraint(equalToConstant:28),scroll.topAnchor.constraint(equalTo:search.bottomAnchor,constant:12),scroll.leadingAnchor.constraint(equalTo:sidebar.leadingAnchor),scroll.trailingAnchor.constraint(equalTo:sidebar.trailingAnchor),scroll.bottomAnchor.constraint(equalTo:footer.topAnchor,constant:-12),footer.bottomAnchor.constraint(equalTo:sidebar.bottomAnchor,constant:-18),footer.leadingAnchor.constraint(equalTo:sidebar.leadingAnchor,constant:18)])

        recordButton.command = { [weak self] in self?.record() }
        importButton.command = { [weak self] in self?.importAudio() }
        cancelButton.command = { [weak self] in self?.library.cancel() }
        recordButton.bezelColor = green; recordButton.contentTintColor = .white
        recordButton.font = .systemFont(ofSize:14,weight:.semibold)
        recordButton.keyEquivalent = "r"; recordButton.keyEquivalentModifierMask = [.command,.shift]
        let exit = CommandButton("Выйти") { NSApp.terminate(nil) }
        let settings = CommandButton("Настройки", action: { [weak self] in self?.showSettings() })
        let actions = NSStackView(views:[recordButton,importButton,settings,exit]); actions.orientation = .horizontal; actions.spacing = 12
        place(actions,in:content)
        systemToggle.state = .on; systemToggle.target = self; systemToggle.action = #selector(toggleSystem)
        place(systemToggle,in:content)
        progress.style = .spinning; progress.controlSize = .small; progress.isDisplayedWhenStopped = false
        place(progress,in:content); place(phaseLabel,in:content); place(cancelButton,in:content)
        phaseLabel.font = .systemFont(ofSize:12); phaseLabel.textColor = .secondaryLabelColor
        phaseLabel.lineBreakMode = .byTruncatingTail
        let line = NSBox(); line.boxType = .separator; place(line,in:content)
        NSLayoutConstraint.activate([actions.topAnchor.constraint(equalTo:content.topAnchor,constant:20),actions.leadingAnchor.constraint(equalTo:content.leadingAnchor,constant:24),recordButton.heightAnchor.constraint(equalToConstant:36),systemToggle.topAnchor.constraint(equalTo:actions.bottomAnchor,constant:12),systemToggle.leadingAnchor.constraint(equalTo:actions.leadingAnchor),progress.leadingAnchor.constraint(equalTo:actions.leadingAnchor),progress.topAnchor.constraint(equalTo:systemToggle.bottomAnchor,constant:10),progress.widthAnchor.constraint(equalToConstant:16),progress.heightAnchor.constraint(equalToConstant:16),phaseLabel.leadingAnchor.constraint(equalTo:progress.trailingAnchor,constant:8),phaseLabel.centerYAnchor.constraint(equalTo:progress.centerYAnchor),phaseLabel.trailingAnchor.constraint(lessThanOrEqualTo:cancelButton.leadingAnchor,constant:-12),cancelButton.trailingAnchor.constraint(equalTo:content.trailingAnchor,constant:-20),cancelButton.centerYAnchor.constraint(equalTo:progress.centerYAnchor),line.topAnchor.constraint(equalTo:progress.bottomAnchor,constant:12),line.leadingAnchor.constraint(equalTo:content.leadingAnchor),line.trailingAnchor.constraint(equalTo:content.trailingAnchor)])
        buildDetail(below:line)
        buildWelcome(below:line)
    }
    private func buildDetail(below line: NSView) {
        place(detailHeader,in:content)
        titleField.font = .systemFont(ofSize:21,weight:.semibold); titleField.isBezeled = false; titleField.drawsBackground = false; titleField.delegate = self
        place(titleField,in:detailHeader); place(metadata,in:detailHeader)
        metadata.font = .systemFont(ofSize:11); metadata.textColor = .secondaryLabelColor
        playButton.command = { [weak self] in guard let self,let call = selected else{return}; if library.playing {library.stopPlayback()} else {library.play(call)} }
        retryButton.command = { [weak self] in guard let self,let call = selected else{return}; library.analyze(call.id) }
        exportButton.command = { [weak self] in self?.exportNotes() }
        folderButton.command = { [weak self] in guard let self,let call = selected else{return}; NSWorkspace.shared.open(library.folder(call)) }
        deleteButton.command = { [weak self] in self?.deleteCall() }
        let buttons = NSStackView(views:[playButton,retryButton,exportButton,folderButton,deleteButton]); buttons.spacing = 8
        place(buttons,in:detailHeader)
        tabs.selectedSegment = 0; tabs.target = self; tabs.action = #selector(changeTab); tabs.segmentStyle = .rounded
        place(tabs,in:detailHeader)
        NSLayoutConstraint.activate([detailHeader.topAnchor.constraint(equalTo:line.bottomAnchor),detailHeader.leadingAnchor.constraint(equalTo:content.leadingAnchor,constant:24),detailHeader.trailingAnchor.constraint(equalTo:content.trailingAnchor,constant:-24),detailHeader.heightAnchor.constraint(equalToConstant:162),titleField.topAnchor.constraint(equalTo:detailHeader.topAnchor,constant:20),titleField.leadingAnchor.constraint(equalTo:detailHeader.leadingAnchor),titleField.trailingAnchor.constraint(equalTo:detailHeader.trailingAnchor),metadata.topAnchor.constraint(equalTo:titleField.bottomAnchor,constant:8),metadata.leadingAnchor.constraint(equalTo:detailHeader.leadingAnchor),buttons.topAnchor.constraint(equalTo:metadata.bottomAnchor,constant:10),buttons.leadingAnchor.constraint(equalTo:detailHeader.leadingAnchor),tabs.topAnchor.constraint(equalTo:buttons.bottomAnchor,constant:14),tabs.leadingAnchor.constraint(equalTo:detailHeader.leadingAnchor),tabs.trailingAnchor.constraint(equalTo:detailHeader.trailingAnchor)])
        bodyScroll.hasVerticalScroller = true; bodyScroll.borderType = .noBorder
        textView.isEditable = false; textView.isSelectable = true; textView.font = .systemFont(ofSize:14)
        textView.textContainerInset = NSSize(width:20,height:20); textView.delegate = self
        textView.isVerticallyResizable = true; textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]; textView.textContainer?.widthTracksTextView = true
        bodyScroll.documentView = textView
        tasksScroll.hasVerticalScroller = true
        taskStack.orientation = .vertical; taskStack.alignment = .leading; taskStack.spacing = 18; taskStack.edgeInsets = NSEdgeInsets(top:20,left:24,bottom:24,right:24)
        tasksScroll.documentView = taskStack
        for scroll in [bodyScroll,tasksScroll] {
            place(scroll,in:content)
            NSLayoutConstraint.activate([scroll.topAnchor.constraint(equalTo:detailHeader.bottomAnchor),scroll.leadingAnchor.constraint(equalTo:content.leadingAnchor),scroll.trailingAnchor.constraint(equalTo:content.trailingAnchor),scroll.bottomAnchor.constraint(equalTo:content.bottomAnchor)])
        }
        taskStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([taskStack.widthAnchor.constraint(equalTo:tasksScroll.contentView.widthAnchor),taskStack.topAnchor.constraint(equalTo:tasksScroll.contentView.topAnchor),taskStack.leadingAnchor.constraint(equalTo:tasksScroll.contentView.leadingAnchor)])
    }
    private func buildWelcome(below line:NSView) {
        welcome.orientation = .vertical; welcome.alignment = .leading; welcome.spacing = 18
        let title = label("Разговор закончится.\nДоговорённости останутся.",size:28,bold:true)
        let description = label("Запишите звонок — получите текст, краткие итоги и задачи. Аудио распознаётся через Groq, итоги составляет OpenRouter. Добавьте API-ключи в настройках.",size:14)
        description.textColor = .secondaryLabelColor
        let help = label("1. Подключите наушники.\n2. Нажмите «Записать звонок» вверху.\n3. Разрешите микрофон и системный звук.\n4. После звонка нажмите «Завершить запись».",size:13)
        help.textColor = .secondaryLabelColor
        for item in [title,description,help] {welcome.addArrangedSubview(item); item.widthAnchor.constraint(equalToConstant:460).isActive = true}
        place(welcome,in:content)
        NSLayoutConstraint.activate([welcome.centerXAnchor.constraint(equalTo:content.centerXAnchor),welcome.centerYAnchor.constraint(equalTo:content.centerYAnchor,constant:50),welcome.widthAnchor.constraint(equalToConstant:460),welcome.topAnchor.constraint(greaterThanOrEqualTo:line.bottomAnchor,constant:24)])
    }
    func refresh() {
        recordButton.title = library.recording ? "Завершить запись · \(timeLabel(Double(library.elapsed)))" : "Записать звонок"
        recordButton.isEnabled = !library.busy || library.recording
        recordButton.bezelColor = library.recording ? .systemRed : green
        importButton.isEnabled = !library.busy; systemToggle.isEnabled = !library.busy
        systemToggle.state = library.includeSystem ? .on : .off
        cancelButton.isHidden = !library.busy || library.recording
        cancelButton.isEnabled = !library.phase.contains("доступ")
        phaseLabel.stringValue = library.recording ? "Идёт запись. Предупредите участников о записи." : (library.busy ? library.phase : "Готов к записи · Groq + OpenRouter")
        if library.busy && !library.recording {progress.startAnimation(nil)} else {progress.stopAnimation(nil)}
        let filtered = library.filtered
        let signature = filtered.map {"\($0.id):\($0.title):\($0.status)"}.joined() + library.query
        if signature != rowSignature {rows = filtered; rowSignature = signature; table.reloadData()}
        let index = rows.firstIndex {$0.id == library.selection}
        if let index, table.selectedRow != index {table.selectRowIndexes(IndexSet(integer:index),byExtendingSelection:false)}
        else if index == nil && table.selectedRow >= 0 {table.deselectAll(nil)}
        let call = selected
        welcome.isHidden = call != nil
        detailHeader.isHidden = call == nil
        bodyScroll.isHidden = call == nil || tabs.selectedSegment == 1
        tasksScroll.isHidden = call == nil || tabs.selectedSegment != 1
        if let call {
            if titleField.currentEditor() == nil {titleField.stringValue = call.title}
            titleField.isEditable = !library.recording
            metadata.stringValue = "\(call.date.formatted(date:.abbreviated,time:.shortened)) · \(timeLabel(call.duration)) · \(call.status)"
            playButton.title = library.playing ? "Остановить аудио" : "Слушать"
            playButton.isEnabled = !library.recording; retryButton.isEnabled = !library.busy; deleteButton.isEnabled = !library.busy
            tabs.setLabel("Задачи · \(call.tasks.count)",forSegment:1)
            if tabs.selectedSegment == 1 {renderTasks(call)} else {renderText(call)}
        }
        if let message = library.error, !showingError, let window {
            showingError = true; library.error = nil
            let alert = NSAlert(); alert.messageText = "Не удалось выполнить действие"; alert.informativeText = message; alert.addButton(withTitle:"Понятно")
            alert.beginSheetModal(for:window) { [weak self] _ in self?.showingError = false }
        }
    }
    private func renderText(_ call:Call) {
        let signature = call.id.uuidString + String(tabs.selectedSegment) + call.summary + call.status + library.query + String(call.segments.count)
        guard signature != textSignature else{return}; textSignature = signature
        let result = NSMutableAttributedString(string:"")
        let body:[NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:14),.foregroundColor:NSColor.labelColor]
        if tabs.selectedSegment == 2 {
            let segments = call.segments.filter {library.query.isEmpty || $0.text.localizedStandardContains(library.query)}
            if segments.isEmpty {result.append(NSAttributedString(string:"Текст появится после обработки записи.",attributes:body))}
            for segment in segments {
                result.append(NSAttributedString(string:timeLabel(segment.start)+"   ",attributes:[.font:NSFont.monospacedDigitSystemFont(ofSize:12,weight:.regular),.link:"aftercall://\(segment.start)"]))
                result.append(NSAttributedString(string:segment.text+"\n\n",attributes:body))
            }
        } else {
            let text = call.summary.isEmpty ? (library.recording ? "Идёт запись. После остановки появятся итоги и задачи." : "Запись сохранена. Нажмите «Обработать», чтобы получить текст, итоги и задачи.") : call.summary + "\n\nИтоги составлены нейросетью. Сверяйте важные договорённости с записью."
            result.append(NSAttributedString(string:text,attributes:body))
        }
        textView.textStorage?.setAttributedString(result)
    }
    private func renderTasks(_ call:Call) {
        let signature = call.id.uuidString + call.tasks.map {"\($0.id)\($0.done)\($0.text)"}.joined()
        guard signature != taskSignature else{return}; taskSignature = signature
        taskStack.arrangedSubviews.forEach {taskStack.removeArrangedSubview($0);$0.removeFromSuperview()}
        if call.tasks.isEmpty {taskStack.addArrangedSubview(label("Задачи появятся после обработки. Если поручений не было, список останется пустым."))}
        for item in call.tasks {
            let row = NSStackView();row.orientation = .vertical;row.alignment = .leading;row.spacing = 6
            let check = CommandButton(item.text) { [weak self] in
                self?.library.update(call.id) { value in if let i=value.tasks.firstIndex(where:{$0.id==item.id}) {value.tasks[i].done.toggle()} }
            }
            check.setButtonType(.switch);check.state = item.done ? .on : .off;check.title = item.text
            check.cell?.wraps = true;check.cell?.isScrollable = false
            let listen = CommandButton("Слушать фрагмент с \(timeLabel(item.sourceTime))") { [weak self] in self?.library.play(call,at:item.sourceTime) }
            listen.bezelStyle = .inline;listen.font = .systemFont(ofSize:11)
            row.addArrangedSubview(check);row.addArrangedSubview(listen);taskStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo:taskStack.widthAnchor,constant:-48).isActive = true
            check.widthAnchor.constraint(equalTo:row.widthAnchor).isActive = true
        }
    }
    func numberOfRows(in tableView:NSTableView)->Int {rows.count}
    func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int)->NSView? {
        guard rows.indices.contains(row) else{return nil};let call=rows[row]
        let view = NSTableCellView()
        let name = label(call.title,size:13,bold:true);name.maximumNumberOfLines = 2
        let info = label(call.date.formatted(date:.abbreviated,time:.shortened)+" · "+call.status,size:10);info.textColor = .secondaryLabelColor
        place(name,in:view);place(info,in:view)
        NSLayoutConstraint.activate([name.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:12),name.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-10),name.topAnchor.constraint(equalTo:view.topAnchor,constant:12),info.leadingAnchor.constraint(equalTo:name.leadingAnchor),info.trailingAnchor.constraint(equalTo:name.trailingAnchor),info.topAnchor.constraint(equalTo:name.bottomAnchor,constant:6)])
        return view
    }
    func tableView(_ tableView:NSTableView,shouldSelectRow row:Int)->Bool {!library.recording}
    func tableViewSelectionDidChange(_ notification:Notification) {
        guard rows.indices.contains(table.selectedRow) else{return}
        let id=rows[table.selectedRow].id
        if library.selection != id {library.stopPlayback();library.selection=id}
    }
    func controlTextDidChange(_ notification:Notification) {
        guard let field=notification.object as? NSTextField else{return}
        if field === search {library.query=search.stringValue}
    }
    func controlTextDidEndEditing(_ notification:Notification) {
        if notification.object as? NSTextField === titleField, let call=selected {library.update(call.id) {$0.title=titleField.stringValue}}
    }
    func textView(_ textView:NSTextView,clickedOnLink link:Any,at charIndex:Int)->Bool {
        guard let string=link as? String,let seconds=Double(string.replacingOccurrences(of:"aftercall://",with:"")),let call=selected else{return false}
        library.play(call,at:seconds);return true
    }
    @objc func toggleSystem() {library.includeSystem=systemToggle.state == .on}
    @objc func changeTab() {refresh()}
    @objc func record() {if library.recording {Task {await library.stop()}} else {library.start()}}
    @objc func importAudio() {
        guard !library.busy else{return}
        let panel=NSOpenPanel();panel.allowedContentTypes=[.audio];panel.allowsMultipleSelection=false
        if panel.runModal() == .OK,let url=panel.url {library.importAudio(url)}
    }
    private func exportNotes() {
        guard let call=selected else{return}
        let panel=NSSavePanel();panel.allowedContentTypes=[.plainText];panel.nameFieldStringValue=call.title+".txt"
        if panel.runModal() == .OK,let url=panel.url {
            let text=call.title+"\n\n"+call.summary+"\n\nЗАДАЧИ\n"+call.tasks.map {"[\($0.done ? "x":" ")] \($0.text)"}.joined(separator:"\n")+"\n\nРАСШИФРОВКА\n"+call.segments.map {"[\(timeLabel($0.start))] \($0.text)"}.joined(separator:"\n")
            do {try text.write(to:url,atomically:true,encoding:.utf8)} catch {library.error=error.localizedDescription}
        }
    }
    private func deleteCall() {
        guard let call=selected,!library.busy else{return}
        let alert=NSAlert();alert.messageText="Удалить звонок?";alert.informativeText="Аудио, текст и задачи будут удалены.";alert.addButton(withTitle:"Удалить");alert.addButton(withTitle:"Отмена")
        if alert.runModal() == .alertFirstButtonReturn {library.remove(call)}
    }
    func installMenu() {
        let menu=NSMenu();let appItem=NSMenuItem();menu.addItem(appItem)
        let appMenu=NSMenu(); let settingsItem = appMenu.addItem(withTitle:"Настройки…", action:#selector(showSettings), keyEquivalent:","); settingsItem.target=self; appMenu.addItem(.separator());appMenu.addItem(withTitle:"Выйти из After The Call",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q");appItem.submenu=appMenu
        let fileItem=NSMenuItem();menu.addItem(fileItem);let fileMenu=NSMenu(title:"Файл")
        let record=fileMenu.addItem(withTitle:"Записать звонок",action:#selector(record),keyEquivalent:"r");record.keyEquivalentModifierMask=[.command,.shift];record.target=self
        let imported=fileMenu.addItem(withTitle:"Импорт аудио…",action:#selector(importAudio),keyEquivalent:"o");imported.target=self;fileItem.submenu=fileMenu
        let editItem=NSMenuItem();menu.addItem(editItem);let edit=NSMenu(title:"Правка")
        edit.addItem(withTitle:"Копировать",action:#selector(NSText.copy(_:)),keyEquivalent:"c");edit.addItem(withTitle:"Вставить",action:#selector(NSText.paste(_:)),keyEquivalent:"v");edit.addItem(withTitle:"Выбрать всё",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a");editItem.submenu=edit
        NSApp.mainMenu=menu
    }
}
