import Cocoa
import AVKit
import ServiceManagement

let appName = "International BBC Radio HomePod Player"
struct Station: Decodable {
    let id: String
    let name: String
    let url: URL
}
let stations = try JSONDecoder().decode([Station].self, from: Data(contentsOf: Bundle.main.url(forResource:"stations",withExtension:"json")!))
class Radio: NSObject, NSApplicationDelegate {
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:390,height:568),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
    let stationMenu = NSPopUpButton()
    var station: Station {
        stations.first { $0.id == UserDefaults.standard.string(forKey:"stationID") } ??
            stations.first { $0.id == "bbc_radio_fourfm" }!
    }
    let speaker = NSPopUpButton()
    let hint = NSTextField(wrappingLabelWithString:"")
    let home = NSTextField(labelWithString:"Starting HomeKit…")
    let qr = NSImageView()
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
        window.title = appName
        window.isReleasedWhenClosed = false
        window.center()
        let menu = NSMenu()
        let sub = NSMenu()
        menu.addItem(withTitle:appName,action:nil,keyEquivalent:"").submenu = sub
        sub.addItem(withTitle:"Hide " + appName,action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        sub.addItem(withTitle:"Close Window",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        sub.addItem(withTitle:"Quit " + appName,action:#selector(close),keyEquivalent:"q").target = self
        NSApp.mainMenu = menu
        player.allowsExternalPlayback = true
        func place(_ v:NSView,_ x:Int,_ y:Int,_ w:Int,_ h:Int) {
            v.frame = NSRect(x:x+23,y:y+270+(y >= 0 ? 40 : 0)+(y >= 34 ? 20 : 0)+(y >= 76 ? 22 : 0),width:w,height:h)
            window.contentView!.addSubview(v)
        }
        let label = NSTextField(labelWithString:"Station")
        label.font = .systemFont(ofSize:12,weight:.medium)
        label.textColor = .secondaryLabelColor
        place(label,21,181,150,18)
        stationMenu.addItems(withTitles:stations.map { $0.name })
        stationMenu.selectItem(withTitle:station.name)
        stationMenu.controlSize = .large
        stationMenu.font = .systemFont(ofSize:17,weight:.semibold)
        stationMenu.target = self
        stationMenu.action = #selector(selectStation)
        stationMenu.toolTip = "The BBC Radio switch and alarms play this station"
        place(stationMenu,14,143,315,38)
        state.textColor = .secondaryLabelColor
        state.lineBreakMode = .byTruncatingTail
        place(state,21,121,310,20)
        play.target = self
        play.action = #selector(start)
        play.bezelColor = .systemBlue
        stop.target = self
        stop.action = #selector(end)
        place(play,14,76,136,36)
        place(stop,150,76,136,36)

        route.player = player
        route.toolTip = "Choose a HomePod or other AirPlay speaker"
        place(route,274,76,38,36)
        let destination = NSTextField(labelWithString:"AirPlay speaker")
        destination.font = label.font
        destination.textColor = .secondaryLabelColor
        place(destination,21,74,250,18)
        speaker.target = self
        speaker.action = #selector(selectSpeaker)
        populate([:])
        place(speaker,15,34,184,32)
        place(NSButton(title:"Pair",target:self,action:#selector(pairSpeaker)),196,34,64,32)
        place(NSButton(title:"Scan",target:self,action:#selector(scan)),257,34,72,32)
        hint.font = .systemFont(ofSize:12)
        place(hint,21,1,310,48)
        level.doubleValue = UserDefaults.standard.object(forKey:"level") as? Double ?? 35
        level.target = self
        level.action = #selector(volumeChanged)
        level.toolTip = "Volume for the next stream"
        level.isContinuous = true
        volumeChanged()
        place(levelText,21,-1,155,26)
        place(level,177,-1,142,26)
        let line = NSBox()
        line.boxType = .separator
        place(line,20,-7,304,2)
        home.alignment = .center
        place(home,0,-42,344,23)
        qr.imageScaling = .scaleProportionallyUpOrDown
        place(qr,100,-184,144,144)
        setup.font = .systemFont(ofSize:12)
        setup.alignment = .center
        setup.textColor = .secondaryLabelColor
        place(setup,14,-213,316,30)
        let login = NSButton(checkboxWithTitle:"Open at login",target:self,action:#selector(loginChanged(_:)))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        place(login,19,-248,150,28)
        place(NSButton(title:"Quit",target:self,action:#selector(close)),200,-250,130,32)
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
        guard selection.id != station.id else { return }
        UserDefaults.standard.set(selection.id,forKey:"stationID")
        if started != nil || waiting {
            deadline = Date().addingTimeInterval(900)
            attempt()
        } else {
            failure = nil
            refresh()
        }
    }
    func updateHint() {
        if key.isEmpty {
            hint.stringValue = "Press Play to listen on this Mac. For automatic playback with Apple Home, choose your HomePod from the speaker list above."
        } else if speaker.title.localizedCaseInsensitiveContains("Homeview") {
            hint.stringValue = "Choose Mac / manual AirPlay above. Then use the AirPlay icon beside Stop to select Homeview."
        } else {
            hint.stringValue = "When you turn on the BBC Radio switch in Apple Home, the selected station plays on \(speaker.title)."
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
        send(["speaker":key,"station":station.id,"token":token,"volume":volumeSet ? 0 : level.integerValue,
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
            if expireIfNeeded() { return }
            if remote { connectSpeaker() }
            else if started != nil { send(["on":true]) }
        } catch { restartHelper() }
    }
    func send(_ message:[String:Any]) {
        guard helper.isRunning, var data = try? JSONSerialization.data(withJSONObject:message) else { return }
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
                setup.stringValue = (m["qr"] as? String ?? "").isEmpty ? "" :
                    "On your iPhone, open Home, tap +, then Add Accessory and scan this code."
                qr.image = Data(base64Encoded:m["qr"] as? String ?? "").flatMap { NSImage(data:$0) }
            }
            if let command = m["command"] as? String {
                if command == "stop" { end() } else if started == nil { start() }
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
        player.replaceCurrentItem(with:AVPlayerItem(url:station.url))
        player.play()
        refresh()
    }
    @objc func end() {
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
        if let failure { text = failure }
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
