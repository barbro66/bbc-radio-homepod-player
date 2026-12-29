import Cocoa
import AVKit
import ServiceManagement

let appName = "BBC Radio HomePod Player"
// fresh-test.sh makes a copy with another bundle identifier. That copy has its own
// settings, Apple Home identity and switch name, like a new install.
let testCopy = Bundle.main.bundleIdentifier.map { $0 != "local.barry.radio4" } ?? false
let switchName = testCopy ? "BBC Radio Test" : "BBC Radio"
struct Station: Codable {
    let id: String
    let name: String
    let url: URL
}
var builtins = try JSONDecoder().decode([Station].self, from: Data(contentsOf: Bundle.main.url(forResource:"stations",withExtension:"json")!))
class Radio: NSObject, NSApplicationDelegate {
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:440,height:466),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
    // Three separate choices: the station for the main Home switch (stationID),
    // the station picked in the main window (listenID) and what plays now (tunedID).
    let defaults = UserDefaults.standard
    var custom: [Station] = (try? JSONDecoder().decode([Station].self, from: UserDefaults.standard.data(forKey:"customStations") ?? Data())) ?? []
    var stations: [Station] { builtins + custom }
    var slots = UserDefaults.standard.dictionary(forKey:"stationSlots") as? [String:Int] ?? [:]
    var enabled = Set(UserDefaults.standard.stringArray(forKey:"homeStations") ?? [])
    var listenID: String { defaults.string(forKey:"listenID") ?? station.id }
    var tunedID = ""
    var activeSwitch = ""
    var playing: Station { stations.first { $0.id == (tunedID.isEmpty ? listenID : tunedID) } ?? station }
    func tune(_ id:String) {
        tunedID = id
        activeSwitch = id != station.id && enabled.contains(id) ? id : ""
    }
    let artwork = NSImageView()
    let programme = NSTextField(labelWithString:"")
    let detail = NSTextField(labelWithString:"")
    let stateDot = Dot()
    let homeDot = Dot()
    let levelNote = NSTextField(labelWithString:"")
    let scanButton = NSButton(title:"Scan again",target:nil,action:nil)
    let speakerNote = NSTextField(wrappingLabelWithString:"HomePods do not need a code. Pair only a receiver that shows one on its screen.")
    var homeState = "starting"
    var kinds = [String:String]()
    var artworkID = ""
    var nextSchedule = Date.distantPast
    var showingStop: Bool?
    var volumePending = false
    var connecting = Date()
    var startLevel: Double { defaults.object(forKey:"level") as? Double ?? 35 }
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
        fillStationMenu()
        updateHint()
        send(["switches":configuration()])
    }
    @objc func doneStations() { options.orderOut(nil) }
    @objc func toggleStation(_ button:NSButton) {
        let id = stations[button.tag].id
        if button.state == .on {
            if slots[id] == nil { slots[id] = (slots.values.max() ?? 0)+1 }
            enabled.insert(id)
        } else {
            if ["connected","paired"].contains(homeState) {
                let alert = NSAlert()
                alert.messageText = "Remove the \(stations[button.tag].name) switch from Apple Home?"
                alert.informativeText = "Alarms and automations that use this switch will probably stop working."
                alert.addButton(withTitle:"Remove Switch")
                alert.addButton(withTitle:"Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { button.state = .on; return }
            }
            enabled.remove(id)
        }
        saveStations()
        if started != nil || waiting {
            tune(playing.id)
            send(["on":true])
        }
        showStations()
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
        for name in ["stationID","listenID"] where defaults.string(forKey:name) == item.id {
            defaults.removeObject(forKey:name)
        }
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
                  !(stations.map { $0.name } + [switchName]).contains(where: { $0.caseInsensitiveCompare(title) == .orderedSame }) else {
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
            if let scroll = options.contentView?.subviews.compactMap({$0 as? NSScrollView}).first, let list = scroll.documentView {
                list.scroll(NSPoint(x:0,y:list.frame.height))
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
    let home = NSTextField(labelWithString:"")
    let qr = NSImageView()
    let guide = NSTextField(wrappingLabelWithString:"")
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
    // Failures are red. A notice sets failureColor afterwards.
    var failureColor = NSColor.systemRed
    var failure: String? { didSet { failureColor = .systemRed } }
    func notice(_ text:String,_ color:NSColor = .systemOrange) {
        failure = text
        failureColor = color
    }
    var key: String { UserDefaults.standard.string(forKey:"speaker") ?? "" }
    var player = AVPlayer()
    let state = NSTextField(labelWithString: "Stopped")
    let play = NSButton(title:"Play",target:nil,action:nil)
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
        window.title = testCopy ? appName + " (fresh test)" : appName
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
        setupPlayer()
        if !test {
            // Opened at login: stay in the Dock without taking the screen.
            let event = NSAppleEventManager.shared().currentAppleEvent
            let atLogin = event?.eventID == AEEventID(kAEOpenApplication) &&
                event?.paramDescriptor(forKeyword:AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
            if !atLogin {
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps:true)
            }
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
        defaults.set(selection.id,forKey:"listenID")
        let changed = selection.id != playing.id
        if started != nil || waiting {
            tune(selection.id)
            if changed {
                deadline = Date().addingTimeInterval(900)
                attempt()
            }
        } else {
            tunedID = ""
            failure = nil
            refresh()
        }
    }
    func populate(_ devices:[String:String]) {
        speaker.removeAllItems()
        speaker.addItem(withTitle:"System AirPlay (multiple speakers)")
        speaker.lastItem?.image = speakerIcon("airplay")
        speaker.lastItem?.toolTip = "Plays on this Mac. Use the AirPlay icon to send it to one or more speakers."
        var options = devices
        if !key.isEmpty && options[key] == nil { options[key] = (UserDefaults.standard.string(forKey:"label") ?? "Saved") + " (offline)" }
        for (id,name) in options.sorted(by:{$0.value < $1.value}) {
            let item = NSMenuItem(title:name,action:nil,keyEquivalent:"")
            item.representedObject = id
            if id == key, let found = kinds[id] { defaults.set(found,forKey:"speakerKind") }
            item.image = speakerIcon(kinds[id] ?? (id == key ? defaults.string(forKey:"speakerKind") : nil) ?? "speaker")
            speaker.menu?.addItem(item)
            if id == key { speaker.select(item) }
        }
        updateHint()
    }
    @objc func selectSpeaker() {
        let resume = started != nil || waiting
        let (station,active) = (tunedID,activeSwitch)
        end()
        UserDefaults.standard.set(speaker.selectedItem?.representedObject as? String,forKey:"speaker")
        UserDefaults.standard.set(speaker.title,forKey:"label")
        defaults.set(kinds[key],forKey:"speakerKind")
        updateHint()
        if resume {
            (tunedID,activeSwitch) = (station,active)
            start()
        }
    }
    @objc func pairSpeaker() {
        guard !key.isEmpty else { speakerNote.stringValue = "First choose the receiver under Play on in the main window."; return }
        end()
        speakerNote.stringValue = "Asking \(speaker.title) for a code…"
        notice("\(speaker.title) needs a one-time code. Asking for it…")
        send(["pair":key])
    }
    func enterPin(_ id:String) {
        guard id == key else { send(["pin":""]); return }
        let alert = NSAlert()
        alert.messageText = "Pair with " + speaker.title
        alert.informativeText = "Enter the code now shown on the screen of \(speaker.title). You do this once."
        if !options.isVisible { window.makeKeyAndOrderFront(nil) }
        NSApp.activate(ignoringOtherApps:true)
        let field = NSSecureTextField(frame:NSRect(x:0,y:0,width:220,height:25))
        alert.accessoryView = field
        alert.addButton(withTitle:"Pair")
        alert.addButton(withTitle:"Cancel")
        alert.window.initialFirstResponder = field
        // A sheet keeps Apple Home commands working while the code is awaited.
        alert.beginSheetModal(for:options.isVisible ? options : window) { answer in
            self.send(["pin":answer == .alertFirstButtonReturn ? field.stringValue : ""])
        }
    }
    @objc func scan() {
        scanButton.isEnabled = false
        speakerNote.stringValue = "Looking for speakers…"
        send(["scan":true])
        DispatchQueue.main.asyncAfter(deadline:.now()+12) { self.scanButton.isEnabled = true }
    }
    func restartHelper(_ reason:String) {
        guard !quitting else { return }
        refreshHome("error",reason)
        if remote {
            progress = nil
            notice("Reconnecting…")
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
        connecting = Date()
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
            let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/RadioHelper/RadioHelper")
            if FileManager.default.isExecutableFile(atPath:bundled.path) {
                helper.executableURL = bundled
            } else {
                // Development build: run the script from the local virtual environment.
                let runtime = try String(contentsOf:root.appendingPathComponent("runtime"),encoding:.utf8)
                helper.executableURL = URL(fileURLWithPath:runtime.trimmingCharacters(in:.whitespacesAndNewlines))
                helper.arguments = [root.appendingPathComponent("sender.py").path]
            }
            if testCopy {
                var environment = ProcessInfo.processInfo.environment
                environment["RADIO_FOLDER"] = "BBC Radio HomePod Player fresh test"
                environment["RADIO_PORT"] = "51849"
                environment["RADIO_NAME"] = switchName
                helper.environment = environment
            }
            helper.standardInput = input
            helper.standardOutput = output
            output.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil; return }
                DispatchQueue.main.async { if self.helper === current { self.receive(data) } }
            }
            helper.terminationHandler = { process in DispatchQueue.main.async {
                if self.helper === process { self.restartHelper("Speaker helper stopped (code \(process.terminationStatus)). Restarting…") }
            }}
            try helper.run()
            send(["switches":configuration()])
            if expireIfNeeded() { return }
            if remote { connectSpeaker() }
            else if started != nil { send(["on":true]) }
        } catch { restartHelper("Speaker helper cannot start: \(error.localizedDescription)") }
    }
    func send(_ message:[String:Any]) {
        var payload = message
        if message["on"] as? Bool == true { payload["active"] = activeSwitch }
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
            if let d = m["devices"] as? [String:String] {
                kinds = m["kinds"] as? [String:String] ?? [:]
                // Shown at the next launch until the first scan answers.
                if !d.isEmpty { defaults.set(d,forKey:"knownSpeakers") }
                defaults.set(kinds,forKey:"knownKinds")
                populate(d)
                if !scanButton.isEnabled {
                    scanButton.isEnabled = true
                    speakerNote.stringValue = d.isEmpty ? "No speakers found. Check the network and Local Network access in System Settings." :
                        "Found: " + d.values.sorted().joined(separator:", ") + "."
                }
            }
            if let h = m["home"] as? String {
                refreshHome(m["homeState"] as? String ?? "error",h)
                if let code = m["qr"] as? String { qr.image = Data(base64Encoded:code).flatMap { NSImage(data:$0) } }
            }
            if let command = m["command"] as? String {
                let id = m["preset"] as? String ?? ""
                if command == "stop" {
                    if id.isEmpty || activeSwitch == id { end() }
                } else if command == "play" {
                    guard id.isEmpty || enabled.contains(id) else { continue }
                    let wanted = id.isEmpty ? station.id : id
                    let changed = playing.id != wanted
                    tunedID = wanted
                    activeSwitch = id
                    if started == nil { start() }
                    else if changed {
                        deadline = Date().addingTimeInterval(900)
                        attempt()
                    } else { send(["on":true]) }
                }
            }
            if let id = m["pinRequested"] as? String { enterPin(id) }
            if let status = m["pairStatus"] as? String {
                speakerNote.stringValue = status
                notice(status,status.hasPrefix("AirPlay paired") ? .systemGreen : .systemOrange)
            }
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
                    if m["code"] as? Bool == true {
                        // A receiver with a screen: ask it for its one-time code now.
                        pairSpeaker()
                        continue
                    }
                    end()
                    failure = "\(speaker.title) refused the connection"
                    speakerNote.stringValue = "\(speaker.title) refused the connection. For a HomePod, open Home Settings in Apple Home and allow speaker access for everyone on the network. If the receiver shows a code, use Pair with code."
                } else if let reason = m["retrying"] as? String {
                    progress = nil
                    connecting = Date()
                    notice("Retrying: " + reason)
                } else if m["flowing"] as? Bool == true {
                    let audioTime = min(Date(),Date(timeIntervalSince1970:m["at"] as? Double ?? 0))
                    deadline = audioTime.addingTimeInterval(900)
                    progress = audioTime
                    volumeSet = true
                    failure = nil
                    if volumePending {
                        volumePending = false
                        send(["liveVolume":level.integerValue])
                    }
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
        tunedID = ""
        activeSwitch = ""
        volumePending = false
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
    @objc func close() {
        if ["connected","paired"].contains(homeState) {
            let alert = NSAlert()
            alert.messageText = "Quit the radio?"
            alert.informativeText = "The Apple Home switches, Siri and any radio alarms will not work until you open it again. To keep them working, close the window instead."
            alert.addButton(withTitle:"Quit")
            alert.addButton(withTitle:"Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        end()
        NSApp.terminate(nil)
    }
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
                    notice(error?.localizedDescription ?? "Stream stalled, retrying…")
                    waiting = true
                    let generation = token
                    DispatchQueue.main.asyncAfter(deadline:.now()+5) {
                        if self.waiting && self.token == generation { self.attempt() }
                    }
                }
            }
        }
        if remote, let last = progress, -last.timeIntervalSinceNow > 12 {
            notice("Stream stalled, reconnecting…")
            connectSpeaker()
        } else if remote, progress == nil, -connecting.timeIntervalSinceNow > 75 {
            // The helper reports at least every 60 s while it works. Silence means a hang.
            notice("No answer from \(speaker.title), reconnecting…")
            connectSpeaker()
        }
        let place = remote ? speaker.title : player.isExternalPlaybackActive ? "AirPlay" : "This Mac"
        let sounding = remote ? progress != nil : live
        var text = started == nil ? "Stopped" : (sounding ? "Live · " : "Connecting to ") + place
        if let failure { text = failure }
        let color:NSColor = failure != nil ? failureColor : sounding && started != nil ? .systemGreen : started != nil ? .systemOrange : .secondaryLabelColor
        state.textColor = color
        stateDot.color = color
        state.stringValue = text
        state.toolTip = text
        refreshDial()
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
