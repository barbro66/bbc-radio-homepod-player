import Cocoa
import AVKit
import ServiceManagement

let appName = "BBC Radio HomePod Player"
struct Station: Codable {
    let id: String
    let name: String
    let url: URL
}
var builtins = try JSONDecoder().decode([Station].self, from: Data(contentsOf: Bundle.main.url(forResource:"stations",withExtension:"json")!))
class Radio: NSObject, NSApplicationDelegate {
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:440,height:490),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
    // Keep saved station, exposed Home switches and current playback separate.
    let defaults = UserDefaults.standard
    var custom: [Station] = (try? JSONDecoder().decode([Station].self, from: UserDefaults.standard.data(forKey:"customStations") ?? Data())) ?? []
    var stations: [Station] { builtins + custom }
    var slots = UserDefaults.standard.dictionary(forKey:"stationSlots") as? [String:Int] ?? [:]
    var enabled = Set(UserDefaults.standard.stringArray(forKey:"homeStations") ?? [])
    var overrideStation: Station?
    var playing: Station { stations.first { $0.id == overrideStation?.id } ?? station }
    let manage = NSButton(title:"Advanced Options…",target:nil,action:nil)
    let options = NSPanel(contentRect:NSRect(x:0,y:0,width:430,height:490),styleMask:[.titled,.closable],backing:.buffered,defer:false)

    func configuration() -> [[String:Any]] {
        stations.compactMap { st in
            guard enabled.contains(st.id), let slot = slots[st.id] else { return nil }
            return ["id":st.id,"name":st.name,"slot":slot]
        }
    }
    func saveStations() {
        defaults.set(try? JSONEncoder().encode(custom),forKey:"customStations")
        defaults.set(slots,forKey:"stationSlots")
        defaults.set(Array(enabled),forKey:"homeStations")
        stationMenu.removeAllItems()
        stationMenu.addItems(withTitles:stations.map { $0.name })
        stationMenu.selectItem(withTitle:station.name)
        updateHint()
        send(["switches":configuration()])
    }
    @objc func showStations() {
        options.title = "Advanced Options"
        options.isReleasedWhenClosed = false
        let view = NSView(frame:NSRect(x:0,y:0,width:430,height:490))
        options.contentView = view
        let intro = NSTextField(wrappingLabelWithString:"Each station you tick gets its own Apple Home switch. The BBC Radio switch still plays your default station.")
        intro.font = .systemFont(ofSize:13)
        intro.textColor = .secondaryLabelColor
        intro.frame = NSRect(x:20,y:415,width:390,height:60)
        view.addSubview(intro)
        let scroll = NSScrollView(frame:NSRect(x:18,y:64,width:394,height:350))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let list = NSView(frame:NSRect(x:0,y:0,width:367,height:stations.count*32+8))
        for (i,st) in stations.enumerated() {
            let y = list.frame.height - CGFloat(i*32+33)
            let button = NSButton(checkboxWithTitle:st.name,target:self,action:#selector(toggleStation(_:)))
            button.state = enabled.contains(st.id) ? .on : .off
            button.tag = i
            button.frame = NSRect(x:10,y:y,width:270,height:24)
            button.toolTip = st.name
            list.addSubview(button)
            if i >= builtins.count {
                let remove = NSButton(title:"Remove",target:self,action:#selector(removeStation(_:)))
                remove.frame = NSRect(x:280,y:y-3,width:86,height:30)
                remove.tag = i
                list.addSubview(remove)
            }
        }
        scroll.documentView = list
        view.addSubview(scroll)
        scroll.contentView.scroll(to:NSPoint(x:0,y:max(0,list.frame.height-scroll.contentSize.height)))
        let add = NSButton(title:"Add stream URL…",target:self,action:#selector(addStation))
        add.frame = NSRect(x:10,y:14,width:152,height:34)
        view.addSubview(add)
        updateButton.target = self
        updateButton.action = #selector(updateURLs)
        updateButton.frame = NSRect(x:164,y:14,width:164,height:34)
        view.addSubview(updateButton)
        let done = NSButton(title:"Done",target:self,action:#selector(doneStations))
        done.frame = NSRect(x:332,y:14,width:86,height:34)
        done.keyEquivalent = "\r"
        view.addSubview(done)
        if !options.isVisible { options.center() }
        options.makeKeyAndOrderFront(nil)
    }
    @objc func doneStations() { options.orderOut(nil) }
    @objc func toggleStation(_ button:NSButton) {
        let id = stations[button.tag].id
        if button.state == .on {
            if slots[id] == nil { slots[id] = (slots.values.max() ?? 0)+1 }
            enabled.insert(id)
        } else {
            enabled.remove(id)
            if overrideStation?.id == id { end() }
        }
        saveStations()
    }
    @objc func removeStation(_ button:NSButton) {
        let item = stations[button.tag]
        let alert = NSAlert()
        alert.messageText = "Remove \(item.name)?"
        alert.informativeText = "This removes the saved URL and its station switch from Apple Home."
        alert.addButton(withTitle:"Remove")
        alert.addButton(withTitle:"Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if playing.id == item.id { end() }
        if station.id == item.id { defaults.removeObject(forKey:"stationID") }
        custom.removeAll { $0.id == item.id }
        enabled.remove(item.id)
        saveStations()
        showStations()
    }
    @objc func addStation() {
        let alert = NSAlert()
        alert.messageText = "Add a radio station"
        alert.informativeText = "Use a public HTTP or HTTPS audio stream, not a station webpage. The URL is saved locally."
        let form = NSView(frame:NSRect(x:0,y:0,width:350,height:68))
        let name = NSTextField(frame:NSRect(x:0,y:38,width:350,height:26))
        let url = NSTextField(frame:NSRect(x:0,y:4,width:350,height:26))
        name.placeholderString = "Station name"
        url.placeholderString = "https://example.org/live.m3u8"
        form.addSubview(name)
        form.addSubview(url)
        name.nextKeyView = url
        alert.accessoryView = form
        alert.window.initialFirstResponder = name
        alert.addButton(withTitle:"Add")
        alert.addButton(withTitle:"Cancel")
        while alert.runModal() == .alertFirstButtonReturn {
            let title = name.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !title.isEmpty, title.utf8.count <= 64,
                  !(stations.map { $0.name } + ["BBC Radio"]).contains(where: { $0.caseInsensitiveCompare(title) == .orderedSame }) else {
                alert.informativeText = "Choose a short, unique station name."
                continue
            }
            let raw = url.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
            guard raw.utf8.count <= 2048, let address = URL(string:raw),
                  ["http","https"].contains(address.scheme?.lowercased() ?? ""),
                  address.host?.isEmpty == false, address.user == nil, address.password == nil else {
                alert.informativeText = "Enter an HTTP or HTTPS stream URL without login credentials."
                continue
            }
            custom.append(Station(id:UUID().uuidString,name:title,url:address))
            saveStations()
            showStations()
            if let scroll = options.contentView?.subviews.compactMap({$0 as? NSScrollView}).first {
                scroll.contentView.scroll(to:.zero)
            }
            return
        }
    }
    let updateButton = NSButton(title:"Update BBC URLs…",target:nil,action:nil)
    @objc func updateURLs() {
        updateButton.isEnabled = false
        updateButton.title = "Checking…"
        Task { @MainActor in
            defer { updateButton.title = "Update BBC URLs…"; updateButton.isEnabled = true }
            let alert = NSAlert()
            do {
                let (matches,updates) = try await GistUpdates.check(builtins)
                if updates.isEmpty {
                    alert.messageText = "No BBC URLs to update"
                    alert.informativeText = "\(matches) of \(builtins.count) stations matched international entries. All other URLs were kept."
                    alert.runModal()
                    return
                }
                alert.messageText = "Update \(updates.count) BBC stream URLs?"
                alert.informativeText = updates.map { $0.name }.joined(separator:", ") + "\n\nChanges apply on the next play. Custom URLs and Apple Home switches stay unchanged."
                alert.addButton(withTitle:"Update")
                alert.addButton(withTitle:"Cancel")
                if alert.runModal() == .alertFirstButtonReturn {
                    for change in updates {
                        if let i = builtins.firstIndex(where: { $0.id == change.id }) { builtins[i] = change }
                    }
                    defaults.set(Dictionary(uniqueKeysWithValues:builtins.map { ($0.id,$0.url.absoluteString) }),forKey:"streamOverrides")
                }
            } catch {
                alert.messageText = "BBC URLs were left unchanged"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }
    let stationMenu = NSPopUpButton()
    var station: Station {
        stations.first { $0.id == UserDefaults.standard.string(forKey:"stationID") } ??
            stations.first { $0.id == "bbc_radio_fourfm" }!
    }
    let speaker = NSPopUpButton()
    let hint = NSTextField(wrappingLabelWithString:"")
    let home = NSTextField(labelWithString:"Starting HomeKit…")
    let qr = NSImageView()
    let guide = NSTextField(wrappingLabelWithString:"Click Advanced Options to add station switches to Apple Home, save custom streams or update BBC URLs.")
    let setup = NSTextField(wrappingLabelWithString:"")
    var helper = Process()
    var input = Pipe(), output = Pipe()
    var buffer = Data()
    let level = NSSlider(value:35,minValue:1,maxValue:100,target:nil,action:nil)
    let levelText = NSTextField(labelWithString:"")
    // Wall time includes sleep. Only a new request or flowing audio extends it.
    var deadline: Date?
    var volumeSet = false
    var progress: Date?
    var waiting = false
    var quitting = false
    var route = AVRoutePickerView()
    var remote = false
    var token = 0
    var failure: String?
    var key: String { UserDefaults.standard.string(forKey:"speaker") ?? "" }
    var player = AVPlayer()
    let state = NSTextField(labelWithString: "Stopped")
    let play = NSButton(title:"Play",target:nil,action:nil)
    let stop = NSButton(title:"Stop",target:nil,action:nil)
    var started: Date?
    let test = CommandLine.arguments.contains("--test")
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let overrides = defaults.dictionary(forKey:"streamOverrides") as? [String:String] {
            for (i,s) in builtins.enumerated() {
                if let value = overrides[s.id], let url = URL(string:value), url.scheme == "https",
                   url.host == "as-hls-ww-live.akamaized.net",url.path.contains("/live/ww/"+s.id+"/") {
                    builtins[i] = Station(id:s.id,name:s.name,url:url)
                }
            }
        }
        window.title = appName
        window.isReleasedWhenClosed = false
        window.center()
        let menu = NSMenu()
        let sub = NSMenu()
        menu.addItem(withTitle:appName,action:nil,keyEquivalent:"").submenu = sub
        sub.addItem(withTitle:"Hide " + appName,action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        sub.addItem(withTitle:"Close Window",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        sub.addItem(withTitle:"Quit " + appName,action:#selector(close),keyEquivalent:"q").target = self
        let edit = NSMenu(title:"Edit")
        menu.addItem(withTitle:"Edit",action:nil,keyEquivalent:"").submenu = edit
        for (title,key,action) in [("Cut","x","cut:"),("Copy","c","copy:"),("Paste","v","paste:"),("Select All","a","selectAll:")] {
            edit.addItem(withTitle:title,action:Selector(action),keyEquivalent:key)
        }
        NSApp.mainMenu = menu
        player.allowsExternalPlayback = true
        func place(_ v:NSView,_ x:Int,_ top:Int,_ w:Int,_ h:Int, footer:Bool=false) {
            v.frame = NSRect(x:x,y:490-top-h,width:w,height:h)
            if !footer { v.autoresizingMask = [.minYMargin] }
            window.contentView!.addSubview(v)
        }
        func label(_ text:String,_ x:Int,_ y:Int,_ width:Int) {
            let field = NSTextField(labelWithString:text)
            field.font = .systemFont(ofSize:13,weight:.semibold)
            place(field,x,y,width,20)
        }
        func symbol(_ name:String,_ x:Int,_ y:Int,_ size:Int,_ color:NSColor) {
            let icon = NSImageView()
            icon.image = NSImage(systemSymbolName:name,accessibilityDescription:nil)
            icon.symbolConfiguration = .init(pointSize:CGFloat(size-3),weight:.medium)
            icon.contentTintColor = color
            place(icon,x,y,size,size)
        }
        func line(_ y:Int, footer:Bool=false) {
            let separator = NSBox()
            separator.boxType = .separator
            place(separator,24,y,392,1,footer:footer)
        }
        symbol("dot.radiowaves.left.and.right",24,22,44,.systemBlue)
        label("Default station",82,12,175)
        stationMenu.addItems(withTitles:stations.map { $0.name })
        stationMenu.selectItem(withTitle:station.name)
        stationMenu.controlSize = .large
        stationMenu.font = .systemFont(ofSize:17,weight:.semibold)
        stationMenu.target = self
        stationMenu.action = #selector(selectStation)
        stationMenu.toolTip = "The BBC Radio switch and alarms play this station"
        place(stationMenu,76,33,346,40)
        state.font = .systemFont(ofSize:12,weight:.medium)
        state.lineBreakMode = .byTruncatingTail
        place(state,27,79,389,19)
        play.target = self
        play.action = #selector(start)
        play.bezelColor = .systemBlue
        stop.target = self
        stop.action = #selector(end)
        for (button,image) in [(play,"play.fill"),(stop,"stop.fill")] {
            button.image = NSImage(systemSymbolName:image,accessibilityDescription:nil)
            button.imagePosition = .imageLeading
            button.controlSize = .large
        }
        place(play,18,101,172,40)
        place(stop,194,101,166,40)
        route.player = player
        route.toolTip = "Manual AirPlay for Mac playback"
        place(route,374,103,40,36)
        level.doubleValue = defaults.object(forKey:"level") as? Double ?? 35
        level.target = self
        level.action = #selector(volumeChanged)
        level.toolTip = "Volume when playback starts"
        level.isContinuous = true
        volumeChanged()
        levelText.font = .monospacedDigitSystemFont(ofSize:13,weight:.regular)
        place(levelText,26,155,150,22)
        place(level,179,149,237,30)
        line(188)
        label("Play on",26,204,120)
        speaker.target = self
        speaker.action = #selector(selectSpeaker)
        populate([:])
        place(speaker,19,225,230,34)
        let pair = NSButton(title:"Pair…",target:self,action:#selector(pairSpeaker))
        pair.toolTip = "For receivers that display an AirPlay code"
        place(pair,252,225,81,34)
        place(NSButton(title:"Scan",target:self,action:#selector(scan)),338,225,84,34)
        symbol("house.fill",26,275,19,.systemOrange)
        home.font = .systemFont(ofSize:13,weight:.semibold)
        place(home,53,276,360,21)
        hint.font = .systemFont(ofSize:13)
        hint.textColor = .secondaryLabelColor
        place(hint,26,300,390,49)
        qr.imageScaling = .scaleProportionallyUpOrDown
        place(qr,26,350,146,146)
        setup.font = .systemFont(ofSize:13)
        setup.textColor = .secondaryLabelColor
        place(setup,190,385,216,94)
        line(351,footer:true)
        manage.target = self
        manage.action = #selector(showStations)
        guide.font = .systemFont(ofSize:12)
        guide.textColor = .secondaryLabelColor
        place(guide,26,365,388,36,footer:true)
        place(manage,18,401,186,34,footer:true)
        let login = NSButton(checkboxWithTitle:"Open at login",target:self,action:#selector(loginChanged(_:)))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        place(login,25,448,180,28,footer:true)
        place(NSButton(title:"Quit",target:self,action:#selector(close)),338,445,84,32,footer:true)
        layoutOptions(paired:true)
        if !test {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps:true)
            launchHelper()
        }
        if test { player.isMuted = true; start() }
        refresh()
        Timer.scheduledTimer(timeInterval:0.5,target:self,selector:#selector(refresh),userInfo:nil,repeats:true)
    }
    func applicationShouldHandleReopen(_ sender:NSApplication, hasVisibleWindows flag:Bool) -> Bool {
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        return true
    }
    @objc func loginChanged(_ b:NSButton) {
        do {
            if b.state == .on { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch { NSAlert(error:error).runModal() }
        b.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }
    @objc func selectStation() {
        let selection = stations[stationMenu.indexOfSelectedItem]
        guard selection.id != station.id || overrideStation != nil else { return }
        overrideStation = nil
        UserDefaults.standard.set(selection.id,forKey:"stationID")
        updateHint()
        if started != nil || waiting {
            deadline = Date().addingTimeInterval(900)
            attempt()
        } else {
            failure = nil
            refresh()
        }
    }
    func layoutOptions(paired: Bool) {
        qr.isHidden = paired
        setup.isHidden = paired
        let height:CGFloat = paired ? 490 : 646
        let delta = height - (window.contentView?.frame.height ?? height)
        if delta != 0 {
            var frame = window.frame
            frame.origin.y -= delta
            frame.size.height += delta
            window.setFrame(frame,display:true)
        }
    }
    func updateHint() {
        if key.isEmpty {
            hint.stringValue = "Press Play to listen on this Mac. For automatic playback with Apple Home, choose your HomePod from the speaker list above."
        } else if speaker.title.localizedCaseInsensitiveContains("Homeview") {
            hint.stringValue = "Choose Mac / manual AirPlay above. Then use the AirPlay icon beside Stop to select Homeview."
        } else {
            hint.stringValue = "Turn on BBC Radio in Apple Home to play \(station.name) on \(speaker.title)."
        }
    }
    func populate(_ devices:[String:String]) {
        speaker.removeAllItems()
        speaker.addItem(withTitle:"Mac / manual AirPlay")
        var options = devices
        if !key.isEmpty && options[key] == nil { options[key] = (UserDefaults.standard.string(forKey:"label") ?? "Saved") + " (offline)" }
        for (id,name) in options.sorted(by:{$0.value < $1.value}) {
            let item = NSMenuItem(title:name,action:nil,keyEquivalent:"")
            item.representedObject = id
            speaker.menu?.addItem(item)
            if id == key { speaker.select(item) }
        }
        updateHint()
    }
    @objc func selectSpeaker() {
        let resume = started != nil
        end()
        UserDefaults.standard.set(speaker.selectedItem?.representedObject as? String,forKey:"speaker")
        UserDefaults.standard.set(speaker.title,forKey:"label")
        updateHint()
        if resume { start() }
    }
    @objc func pairSpeaker() {
        guard !key.isEmpty else { failure = "Choose a speaker first"; return }
        end()
        failure = "Requesting AirPlay code…"
        send(["pair":key])
    }
    func enterPin(_ id:String) {
        guard id == key else { send(["pin":""]); return }
        let alert = NSAlert()
        alert.messageText = "Pair with " + speaker.title
        alert.informativeText = "Enter the AirPlay code shown on the receiver."
        let field = NSSecureTextField(frame:NSRect(x:0,y:0,width:220,height:25))
        alert.accessoryView = field
        alert.addButton(withTitle:"Pair")
        alert.addButton(withTitle:"Cancel")
        alert.window.initialFirstResponder = field
        let confirmed = alert.runModal() == .alertFirstButtonReturn
        send(["pin":confirmed ? field.stringValue : ""])
    }
    @objc func scan() { send(["scan":true]) }
    @objc func volumeChanged() {
        levelText.stringValue = "Start volume  \(level.integerValue)%"
        if !test { UserDefaults.standard.set(level.doubleValue,forKey:"level") }
    }
    func restartHelper() {
        guard !quitting else { return }
        home.stringValue = "Restarting HomeKit…"
        layoutOptions(paired:true)
        qr.image = nil
        setup.stringValue = ""
        if remote {
            progress = nil
            failure = "Reconnecting speaker…"
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+3) {
            if !self.quitting && !self.helper.isRunning { self.launchHelper() }
        }
    }
    @discardableResult func expireIfNeeded(now: Date = Date()) -> Bool {
        guard let limit = deadline, now >= limit else { return false }
        end()
        failure = "Stopped after 15 min without audio"
        state.stringValue = failure!
        return true
    }
    func connectSpeaker() {
        guard !expireIfNeeded(), let deadline else { return }
        token += 1
        progress = nil
        send(["speaker":key,"station":playing.id,"url":playing.url.absoluteString,"title":playing.name,"token":token,"volume":volumeSet ? 0 : level.integerValue,
              "deadline":deadline.timeIntervalSince1970,"on":true])
    }
    func launchHelper() {
        output.fileHandleForReading.readabilityHandler = nil
        helper = Process()
        input = Pipe()
        output = Pipe()
        buffer.removeAll()
        let current = helper
        let root = Bundle.main.resourceURL!
        do {
            let runtime = try String(contentsOf:root.appendingPathComponent("runtime"),encoding:.utf8)
            helper.executableURL = URL(fileURLWithPath:runtime.trimmingCharacters(in:.whitespacesAndNewlines))
            helper.arguments = [root.appendingPathComponent("sender.py").path]
            helper.standardInput = input
            helper.standardOutput = output
            output.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil; return }
                DispatchQueue.main.async { if self.helper === current { self.receive(data) } }
            }
            helper.terminationHandler = { process in DispatchQueue.main.async {
                if self.helper === process { self.restartHelper() }
            }}
            try helper.run()
            send(["switches":configuration()])
            if expireIfNeeded() { return }
            if remote { connectSpeaker() }
            else if started != nil { send(["on":true]) }
        } catch { restartHelper() }
    }
    func send(_ message:[String:Any]) {
        var payload = message
        if message["on"] as? Bool == true { payload["active"] = overrideStation?.id ?? "" }
        guard helper.isRunning, var data = try? JSONSerialization.data(withJSONObject:payload) else { return }
        data.append(10)
        try? input.fileHandleForWriting.write(contentsOf:data)
    }
    func receive(_ data:Data) {
        buffer.append(data)
        while let n = buffer.firstIndex(of:10) {
            let row = buffer.prefix(upTo:n)
            buffer.removeSubrange(...n)
            guard let m = try? JSONSerialization.jsonObject(with:row) as? [String:Any] else { continue }
            if let d = m["devices"] as? [String:String] { populate(d) }
            if let h = m["home"] as? String {
                home.stringValue = h
                layoutOptions(paired:(m["qr"] as? String ?? "").isEmpty)
                setup.stringValue = (m["qr"] as? String ?? "").isEmpty ? "" :
                    "On your iPhone, open Home, tap +, then Add Accessory and scan this code."
                qr.image = Data(base64Encoded:m["qr"] as? String ?? "").flatMap { NSImage(data:$0) }
            }
            if let command = m["command"] as? String {
                let id = m["preset"] as? String ?? ""
                if command == "stop" {
                    if id.isEmpty || overrideStation?.id == id { end() }
                } else if command == "play" {
                    guard id.isEmpty || enabled.contains(id) else { continue }
                    let changed = (overrideStation?.id ?? "") != id
                    overrideStation = stations.first { $0.id == id }
                    if started == nil { start() }
                    else if changed {
                        deadline = Date().addingTimeInterval(900)
                        attempt()
                    }
                }
            }
            if let id = m["pinRequested"] as? String { enterPin(id) }
            if let status = m["pairStatus"] as? String { failure = status }
            if remote && m["token"] as? Int == token {
                if expireIfNeeded() { continue }
                if m["expired"] as? Bool == true {
                    end()
                    failure = "Stopped after 15 min without audio"
                } else if m["volumeSet"] as? Bool == true {
                    volumeSet = true
                } else if m["receiverStop"] as? Bool == true {
                    end()
                } else if m["needsPair"] as? Bool == true {
                    end()
                    failure = speaker.title.localizedCaseInsensitiveContains("Homeview") ? "Use manual AirPlay for Homeview" : "AirPlay authorization needed. Click Pair."
                } else if let reason = m["retrying"] as? String {
                    progress = nil
                    failure = "Retrying · " + reason
                } else if m["flowing"] as? Bool == true {
                    let audioTime = min(Date(),Date(timeIntervalSince1970:m["at"] as? Double ?? 0))
                    deadline = audioTime.addingTimeInterval(900)
                    progress = audioTime
                    volumeSet = true
                    failure = nil
                }
            }
            if let issue = m["problem"] as? String { speaker.toolTip = issue }
        }
    }
    func applicationWillTerminate(_ notification:Notification) {
        quitting = true
        end()
        try? input.fileHandleForWriting.close()
    }
    @objc func start() {
        deadline = Date().addingTimeInterval(900)
        volumeSet = false
        attempt()
    }
    func attempt() {
        guard !expireIfNeeded() else { return }
        failure = nil
        token += 1
        remote = !test && !key.isEmpty
        waiting = false
        progress = nil
        started = Date()
        send(["on":true])
        if remote {
            connectSpeaker()
            refresh()
            return
        }
        if player.status == .failed {
            player = AVPlayer()
            route.player = player
        }
        if !volumeSet {
            player.volume = level.floatValue / 100
            volumeSet = true
        }
        player.replaceCurrentItem(with:AVPlayerItem(url:playing.url))
        player.play()
        refresh()
    }
    @objc func end() {
        overrideStation = nil
        deadline = nil
        volumeSet = false
        progress = nil
        waiting = false
        token += 1
        failure = nil
        remote = false
        send(["speaker":"","on":false])
        started = nil
        player.pause()
        player.replaceCurrentItem(with:nil)
        refresh()
    }
    @objc func close() { end(); NSApp.terminate(nil) }
    @objc func refresh() {
        if expireIfNeeded() { return }
        let live = player.timeControlStatus == .playing
        let error = player.currentItem?.error ?? player.error
        let elapsed = -(started?.timeIntervalSinceNow ?? 0)
        if started != nil && !remote && !test {
            if live && error == nil {
                deadline = Date().addingTimeInterval(900)
            } else {
                if error != nil || elapsed > 25 {
                    player.pause()
                    player.replaceCurrentItem(with:nil)
                    started = nil
                    failure = error?.localizedDescription ?? "Stream stalled"
                    waiting = true
                    let generation = token
                    DispatchQueue.main.asyncAfter(deadline:.now()+5) {
                        if self.waiting && self.token == generation { self.attempt() }
                    }
                }
            }
        }
        if remote, let last = progress, -last.timeIntervalSinceNow > 12 {
            failure = "Stream stalled · reconnecting"
            connectSpeaker()
        }
        var text = started == nil ? "Stopped" : live ? (player.isExternalPlaybackActive ? "Live via AirPlay" : "Live") : "Connecting…"
        if remote { text = (progress == nil ? "Connecting to " : "Sending to ") + speaker.title }
        if let preset = overrideStation { text = preset.name + " · " + text }
        if let failure { text = failure }
        state.textColor = failure != nil ? .systemRed : ((progress != nil || live) ? .systemGreen : .secondaryLabelColor)
        state.stringValue = text
        state.toolTip = text
        play.title = waiting ? "Retry" : "Play"
        play.isEnabled = started == nil
        stop.isEnabled = started != nil || waiting
        if test {
            if live && player.currentTime().seconds > 0.5 {
                end()
                print("Muted playback advanced. Stop cleared item:",player.currentItem == nil)
                exit(0)
            }
            if error != nil || elapsed > 25 { print(state.stringValue); exit(1) }
        }
    }
}
signal(SIGPIPE, SIG_IGN)
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let radio = Radio()
if CommandLine.arguments.contains("--test-expiry") {
    let now = Date()
    radio.remote = true
    radio.started = now
    radio.deadline = now.addingTimeInterval(900)
    precondition(!radio.expireIfNeeded(now:now.addingTimeInterval(899)))
    precondition(radio.expireIfNeeded(now:now.addingTimeInterval(900)))
    precondition(!radio.remote && radio.started == nil && radio.deadline == nil)
    radio.waiting = true
    radio.deadline = now.addingTimeInterval(-3600)
    radio.attempt()
    precondition(!radio.waiting && radio.started == nil)
    print("Expiry boundary and wake from sleep passed")
    exit(0)
}
app.delegate = radio
app.run()
