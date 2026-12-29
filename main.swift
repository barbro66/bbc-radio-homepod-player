import Cocoa
import AVKit
import ServiceManagement

let stream = URL(string: "https://as-hls-ww-live.akamaized.net/pool_55057080/live/ww/bbc_radio_fourfm/bbc_radio_fourfm.isml/bbc_radio_fourfm-audio%3d96000.norewind.m3u8")!
class Radio: NSObject, NSApplicationDelegate {
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:390,height:465),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
    let speaker = NSPopUpButton()
    let home = NSTextField(labelWithString:"Starting HomeKit…")
    let qr = NSImageView()
    let helper = Process()
    let input = Pipe(), output = Pipe()
    var buffer = Data()
    var remote = false
    var token = 0
    var failure: String?
    var key: String { UserDefaults.standard.string(forKey:"speaker") ?? "" }
    let player = AVPlayer()
    let state = NSTextField(labelWithString: "Stopped")
    let play = NSButton(title:"Play",target:nil,action:nil)
    let stop = NSButton(title:"Stop",target:nil,action:nil)
    var started: Date?
    let test = CommandLine.arguments.contains("--test")
    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "Radio 4"
        window.isReleasedWhenClosed = false
        window.center()
        let menu = NSMenu()
        let sub = NSMenu()
        menu.addItem(withTitle:"Radio 4",action:nil,keyEquivalent:"").submenu = sub
        sub.addItem(withTitle:"Hide Radio 4",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        sub.addItem(withTitle:"Close Window",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        sub.addItem(withTitle:"Quit Radio 4",action:#selector(close),keyEquivalent:"q").target = self
        NSApp.mainMenu = menu
        player.allowsExternalPlayback = true
        func place(_ v:NSView,_ x:Int,_ y:Int,_ w:Int,_ h:Int) {
            v.frame = NSRect(x:x+23,y:y+270,width:w,height:h)
            window.contentView!.addSubview(v)
        }
        let title = NSTextField(labelWithString:"BBC Radio 4")
        title.font = .systemFont(ofSize:21,weight:.bold)
        place(title,20,145,220,30)
        state.textColor = .secondaryLabelColor
        state.lineBreakMode = .byTruncatingTail
        place(state,21,121,260,20)
        play.target = self
        play.action = #selector(start)
        play.bezelColor = .systemBlue
        stop.target = self
        stop.action = #selector(end)
        place(play,14,76,136,36)
        place(stop,150,76,136,36)
        let route = AVRoutePickerView()
        route.player = player
        route.toolTip = "Choose a HomePod or other AirPlay speaker"
        place(route,274,76,38,36)
        speaker.target = self
        speaker.action = #selector(selectSpeaker)
        populate([:])
        place(speaker,15,34,242,32)
        place(NSButton(title:"Scan",target:self,action:#selector(scan)),257,34,72,32)
        let hint = NSTextField(labelWithString:"Choose a speaker above for hands-free playback.")
        hint.font = .systemFont(ofSize:12)
        place(hint,21,9,325,21)
        let line = NSBox()
        line.boxType = .separator
        place(line,20,-7,304,2)
        home.alignment = .center
        place(home,0,-42,344,23)
        qr.imageScaling = .scaleProportionallyUpOrDown
        place(qr,92,-202,160,160)
        let login = NSButton(checkboxWithTitle:"Open at login",target:self,action:#selector(loginChanged(_:)))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        place(login,19,-248,150,28)
        place(NSButton(title:"Quit Radio 4",target:self,action:#selector(close)),200,-250,130,32)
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
    }
    @objc func selectSpeaker() {
        let resume = started != nil
        end()
        UserDefaults.standard.set(speaker.selectedItem?.representedObject as? String,forKey:"speaker")
        UserDefaults.standard.set(speaker.title,forKey:"label")
        if resume { start() }
    }
    @objc func scan() { send(["scan":true]) }
    func launchHelper() {
        let root = Bundle.main.resourceURL!
        do {
            let runtime = try String(contentsOf:root.appendingPathComponent("runtime"),encoding:.utf8)
            helper.executableURL = URL(fileURLWithPath:runtime.trimmingCharacters(in:.whitespacesAndNewlines))
            helper.arguments = [root.appendingPathComponent("sender.py").path,stream.absoluteString]
            helper.standardInput = input
            helper.standardOutput = output
            output.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil; return }
                DispatchQueue.main.async { self.receive(data) }
            }
            helper.terminationHandler = { _ in DispatchQueue.main.async {
                self.home.stringValue = "HomeKit stopped. Reopen Radio 4."
                self.qr.image = nil
                if self.remote { self.end() }
            }}
            try helper.run()
        } catch { home.stringValue = error.localizedDescription }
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
                qr.image = Data(base64Encoded:m["qr"] as? String ?? "").flatMap { NSImage(data:$0) }
            }
            if let command = m["command"] as? String {
                if command == "stop" { end() } else if started == nil { start() }
            }
            if let reason = m["failed"] as? String, m["token"] as? Int == token {
                end()
                failure = reason
            }
            if let issue = m["problem"] as? String { failure = issue }
        }
    }
    func applicationWillTerminate(_ notification:Notification) {
        end()
        try? input.fileHandleForWriting.close()
    }
    @objc func start() {
        failure = nil
        token += 1
        remote = !test && !key.isEmpty
        if remote && !helper.isRunning { remote = false; failure = "Speaker helper unavailable"; return }
        started = Date()
        send(["on":true])
        if remote {
            send(["speaker":key,"token":token])
            refresh()
            return
        }
        player.replaceCurrentItem(with:AVPlayerItem(url:stream))
        player.play()
        refresh()
    }
    @objc func end() {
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
        let live = player.timeControlStatus == .playing
        let error = player.currentItem?.error ?? player.error
        let elapsed = -(started?.timeIntervalSinceNow ?? 0)
        let retry = !remote && (error != nil || (!live && elapsed > 15))
        state.stringValue = started == nil ? "Stopped" : live ? (player.isExternalPlaybackActive ? "Live via AirPlay" : "Live") : error?.localizedDescription ?? (retry ? "Connection delayed" : "Connecting…")
        if remote { state.stringValue = "Sending to " + speaker.title }
        if let failure { state.stringValue = failure }
        if !remote && started != nil && error != nil { send(["on":false]) }
        state.toolTip = state.stringValue
        play.title = retry ? "Retry" : "Play"
        play.isEnabled = started == nil || retry
        stop.isEnabled = started != nil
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
app.delegate = radio
app.run()
