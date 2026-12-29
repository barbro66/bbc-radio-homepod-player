import Cocoa
import AVKit
import ServiceManagement

/// Top-left origin, so frames read from the top and the window grows downwards.
final class Flipped: NSView {
    override var isFlipped: Bool { true }
}
final class Dial: NSView {
    override func draw(_ dirtyRect:NSRect) {
        let path = NSBezierPath(roundedRect:bounds,xRadius:16,yRadius:16)
        NSGradient(starting:NSColor(srgbRed:0.064,green:0.095,blue:0.17,alpha:1),
                   ending:NSColor(srgbRed:0.105,green:0.18,blue:0.29,alpha:1))!.draw(in:path,angle:12)
    }
}
final class Dot: NSView {
    var color = NSColor.tertiaryLabelColor { didSet { if color != oldValue { needsDisplay = true } } }
    override func draw(_ dirtyRect:NSRect) {
        color.setFill()
        NSBezierPath(ovalIn:bounds).fill()
    }
}

func speakerIcon(_ kind:String) -> NSImage? {
    let names = ["homepodmini":"homepodmini.fill","homepod":"homepod.fill","appletv":"appletv.fill","display":"display",
                 "airport":"airport.express","airplay":"airplayaudio","mac":"desktopcomputer"]
    let image = NSImage(systemSymbolName:names[kind] ?? "hifispeaker.fill",accessibilityDescription:nil)
        ?? NSImage(systemSymbolName:"hifispeaker.fill",accessibilityDescription:nil)
    image?.isTemplate = true
    return image
}
func siriPhrase(_ name:String) -> String { "“Siri, turn on \(name)”" }

extension Radio {
    // MARK: Main window

    func put(_ v:NSView,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat, in parent:NSView) {
        v.frame = NSRect(x:x,y:y,width:w,height:h)
        parent.addSubview(v)
    }
    func symbol(_ name:String,_ description:String?) -> NSImageView {
        let icon = NSImageView(image:NSImage(systemSymbolName:name,accessibilityDescription:description)!)
        icon.contentTintColor = .secondaryLabelColor
        return icon
    }
    func heading(_ text:String) -> NSTextField {
        let field = NSTextField(labelWithString:text)
        field.font = .systemFont(ofSize:13,weight:.semibold)
        return field
    }
    func note(_ text:String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString:text)
        field.font = .systemFont(ofSize:12)
        field.textColor = .secondaryLabelColor
        field.isSelectable = false
        return field
    }

    func setupPlayer() {
        let view = Flipped(frame:NSRect(x:0,y:0,width:440,height:466))
        window.contentView = view
        let dark = NSAppearance(named:.darkAqua)
        put(Dial(),16,14,408,126,in:view)
        artwork.imageScaling = .scaleProportionallyUpOrDown
        put(artwork,30,33,88,88,in:view)
        fillStationMenu()
        stationMenu.controlSize = .large
        stationMenu.font = .systemFont(ofSize:17,weight:.semibold)
        stationMenu.target = self
        stationMenu.action = #selector(selectStation)
        stationMenu.appearance = dark
        stationMenu.toolTip = "Changes what you hear now. It does not change your Apple Home switches."
        stationMenu.setAccessibilityLabel("Station")
        put(stationMenu,128,22,286,38,in:view)
        programme.font = .systemFont(ofSize:14,weight:.semibold)
        programme.textColor = .white
        detail.font = .systemFont(ofSize:12)
        detail.textColor = NSColor.white.withAlphaComponent(0.75)
        state.font = .systemFont(ofSize:12,weight:.medium)
        state.appearance = dark
        for field in [programme,detail,state] { field.lineBreakMode = .byTruncatingTail }
        put(programme,134,63,274,20,in:view)
        put(detail,134,84,274,17,in:view)
        stateDot.appearance = dark
        put(stateDot,136,111,8,8,in:view)
        put(state,149,106,260,18,in:view)

        play.target = self
        play.action = #selector(toggleRadio)
        play.imagePosition = .imageLeading
        play.controlSize = .large
        play.font = .systemFont(ofSize:15,weight:.semibold)
        put(play,140,154,160,42,in:view)

        put(symbol("speaker.fill",nil),26,211,18,18,in:view)
        level.target = self
        level.action = #selector(volumeChanged)
        level.isContinuous = true
        level.doubleValue = startLevel
        level.setAccessibilityLabel("Volume")
        put(level,52,207,288,26,in:view)
        put(symbol("speaker.wave.3.fill",nil),349,211,22,18,in:view)
        levelText.font = .monospacedDigitSystemFont(ofSize:13,weight:.regular)
        levelText.alignment = .right
        put(levelText,374,211,48,18,in:view)
        levelNote.font = .systemFont(ofSize:11)
        levelNote.textColor = .secondaryLabelColor
        levelNote.alignment = .center
        put(levelNote,52,234,288,15,in:view)

        put(heading("Play on"),26,268,90,20,in:view)
        speaker.target = self
        speaker.action = #selector(selectSpeaker)
        speaker.setAccessibilityLabel("Play on")
        put(speaker,118,262,304,32,in:view)
        route.player = player
        route.toolTip = "Choose one or more AirPlay speakers. Until you choose, the sound plays on this Mac."
        put(route,386,262,34,32,in:view)
        kinds = defaults.dictionary(forKey:"knownKinds") as? [String:String] ?? [:]
        populate(defaults.dictionary(forKey:"knownSpeakers") as? [String:String] ?? [:])

        let line = NSBox()
        line.boxType = .separator
        put(line,24,309,392,1,in:view)
        put(homeDot,27,327,9,9,in:view)
        home.font = .systemFont(ofSize:13,weight:.semibold)
        home.lineBreakMode = .byTruncatingTail
        put(home,44,322,376,20,in:view)
        hint.font = .systemFont(ofSize:12)
        hint.textColor = .secondaryLabelColor
        put(hint,44,343,376,34,in:view)
        qr.imageScaling = .scaleProportionallyUpOrDown
        qr.setAccessibilityLabel("Apple Home setup code")
        put(qr,44,384,150,150,in:view)
        setup.font = .systemFont(ofSize:13)
        setup.stringValue = "On your iPhone, open Home, tap +, choose Add Accessory and scan this code."
        put(setup,208,414,210,90,in:view)
        manage.target = self
        manage.action = #selector(showStations)
        manage.image = NSImage(systemSymbolName:"gearshape",accessibilityDescription:nil)
        manage.imagePosition = .imageLeading
        put(manage,18,384,184,32,in:view)
        guide.font = .systemFont(ofSize:12)
        guide.textColor = .secondaryLabelColor
        guide.stringValue = "Add more stations to Siri and Apple Home, or your own stream."
        put(guide,26,456,394,34,in:view)
        layoutOptions(paired:true)
        refreshHome("starting",nil)
        window.initialFirstResponder = play
    }
    func layoutOptions(paired:Bool) {
        qr.isHidden = paired
        setup.isHidden = paired
        let top:CGFloat = paired ? 384 : 548
        manage.setFrameOrigin(NSPoint(x:18,y:top))
        guide.setFrameOrigin(NSPoint(x:26,y:top+36))
        let height = top+82
        guard let old = window.contentView?.frame.height, old != height else { return }
        var frame = window.frame
        frame.origin.y -= height-old
        frame.size.height += height-old
        window.setFrame(frame,display:true)
    }
    func fillStationMenu() {
        stationMenu.removeAllItems()
        stationMenu.addItems(withTitles:stations.map { $0.name })
        stationMenu.selectItem(withTitle:playing.name)
    }
    func updateHint() {
        let place = key.isEmpty ? "this Mac or its AirPlay speakers" : speaker.title
        var text = "\(siriPhrase(switchName)) plays \(station.name) on \(place)."
        let extra = stations.filter { enabled.contains($0.id) }.map { $0.name }
        if !extra.isEmpty { text += " Also: " + extra.joined(separator:", ") + "." }
        hint.stringValue = text
        hint.toolTip = text
        route.isHidden = !key.isEmpty
        speaker.setFrameSize(NSSize(width:key.isEmpty ? 262 : 304,height:32))
    }
    func refreshHome(_ value:String,_ message:String?) {
        homeState = value
        switch value {
        case "connected": homeDot.color = .systemGreen; home.stringValue = "Apple Home connected"
        case "paired": homeDot.color = .systemOrange; home.stringValue = "Added to Apple Home, waiting for a connection"
        case "unpaired": homeDot.color = .systemOrange; home.stringValue = "Add the radio to Apple Home"
        case "starting": homeDot.color = .tertiaryLabelColor; home.stringValue = "Starting Apple Home support…"
        default: homeDot.color = .systemRed; home.stringValue = message ?? "Apple Home unavailable"
        }
        home.toolTip = home.stringValue
        layoutOptions(paired:value != "unpaired")
    }

    // MARK: Playback controls

    @objc func toggleRadio() {
        if started != nil || waiting { end() } else { tune(listenID); start() }
    }
    @objc func volumeChanged() {
        if started == nil && !waiting {
            if !test { defaults.set(level.doubleValue,forKey:"level") }
        } else if remote {
            // The helper has no receiver yet, so resend once audio flows.
            if progress == nil { volumePending = true }
            else { send(["liveVolume":level.integerValue]) }
        } else {
            player.volume = level.floatValue / 100
        }
        updateVolumeText()
    }
    func updateVolumeText() {
        levelText.stringValue = "\(level.integerValue)%"
        levelNote.stringValue = started == nil && !waiting ? "Start volume, also used by alarms" :
            "Volume now. Next time it starts at \(Int(startLevel))%."
    }
    func refreshDial() {
        let active = started != nil || waiting
        if active != showingStop {
            showingStop = active
            play.title = active ? "Stop" : "Play"
            play.image = NSImage(systemSymbolName:active ? "stop.fill" : "play.fill",accessibilityDescription:nil)
            play.bezelColor = active ? .systemRed : .systemBlue
            if !active { level.doubleValue = startLevel }
            updateVolumeText()
        }
        let now = playing
        if artworkID != now.id {
            artworkID = now.id
            let i = builtins.firstIndex { $0.id == now.id }
            let badges = ["1","1X","1D","1A","2","3","3U","4","4X","5","6","AN","WS","S","G","W","C","C2","U","F"]
            let hues:[CGFloat] = [0.74,0.82,0.92,0.78,0.08,0.99,0.94,0.565,0.72,0.62,0.45,0.09,0,0.6,0.49,0.97,0.39,0.35,0.66,0.12]
            let known = i.map { $0 < badges.count } ?? false
            artwork.image = radioArt(176,hue:known ? hues[i!] : 0.57,badge:known ? badges[i!] : "")
            stationMenu.selectItem(withTitle:now.name)
            showProgramme(i == nil ? "Your own stream" : now.name,"")
            nextSchedule = .distantPast
        }
        loadSchedule(now)
    }
    func showProgramme(_ title:String,_ subtitle:String) {
        programme.stringValue = title
        programme.toolTip = title
        detail.stringValue = subtitle
        detail.toolTip = subtitle
    }
    func loadSchedule(_ now:Station) {
        guard !test, Date() >= nextSchedule, window.isVisible, builtins.contains(where:{ $0.id == now.id }),
              let url = URL(string:"https://rms.api.bbc.co.uk/v2/broadcasts/latest?service=\(now.id)&limit=200") else { return }
        nextSchedule = Date().addingTimeInterval(300)
        let id = now.id
        URLSession.shared.dataTask(with:URLRequest(url:url,timeoutInterval:10)) { data,_,_ in
            guard let data, let show = Schedule.current(data,service:id) else { return }
            DispatchQueue.main.async {
                guard self.artworkID == id else { return }
                self.showProgramme(show.title,show.detail)
                self.nextSchedule = show.end.addingTimeInterval(2)
            }
        }.resume()
    }

    // MARK: Advanced Options

    @objc func showStations() {
        options.title = "Advanced Options"
        options.isReleasedWhenClosed = false
        let old = options.contentView?.subviews.compactMap { $0 as? NSScrollView }.first?.contentView.bounds.origin ?? .zero
        let view = Flipped(frame:NSRect(x:0,y:0,width:440,height:616))
        options.setContentSize(view.frame.size)
        options.contentView = view

        put(heading("Siri and Apple Home"),20,16,380,20,in:view)
        put(note("Tick as many stations as you like. Each one gets its own switch in Apple Home, and you can ask Siri for it by name."),20,38,400,34,in:view)
        let label = NSTextField(labelWithString:"“\(switchName)” switch plays")
        put(label,20,86,180,20,in:view)
        let choice = NSPopUpButton()
        choice.addItems(withTitles:stations.map { $0.name })
        choice.selectItem(withTitle:station.name)
        choice.target = self
        choice.action = #selector(selectDefault(_:))
        choice.setAccessibilityLabel("Station for the BBC Radio switch")
        put(choice,196,80,226,30,in:view)

        let scroll = NSScrollView(frame:NSRect(x:20,y:120,width:400,height:262))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let list = Flipped(frame:NSRect(x:0,y:0,width:380,height:CGFloat(stations.count*42+8)))
        for (i,st) in stations.enumerated() {
            let y = CGFloat(i*42+6)
            let ticked = enabled.contains(st.id)
            let button = NSButton(checkboxWithTitle:st.name,target:self,action:#selector(toggleStation(_:)))
            button.state = ticked ? .on : .off
            button.tag = i
            button.toolTip = st.name
            put(button,10,ticked ? y : y+8,265,20,in:list)
            if ticked {
                let phrase = note(siriPhrase(st.name))
                phrase.maximumNumberOfLines = 1
                phrase.lineBreakMode = .byTruncatingTail
                put(phrase,30,y+19,250,16,in:list)
            }
            if i >= builtins.count {
                let remove = NSButton(title:"Remove",target:self,action:#selector(removeStation(_:)))
                remove.tag = i
                put(remove,284,y+3,86,28,in:list)
            }
        }
        scroll.documentView = list
        view.addSubview(scroll)
        scroll.contentView.scroll(to:old)
        scroll.reflectScrolledClipView(scroll.contentView)

        put(NSButton(title:"Add stream URL…",target:self,action:#selector(addStation)),14,392,160,32,in:view)
        updateButton.target = self
        updateButton.action = #selector(updateURLs)
        put(updateButton,178,392,176,32,in:view)

        let first = NSBox(), second = NSBox()
        for (box,y) in [(first,CGFloat(436)),(second,CGFloat(552))] {
            box.boxType = .separator
            put(box,20,y,400,1,in:view)
        }
        put(heading("Speakers"),20,450,300,20,in:view)
        scanButton.target = self
        scanButton.action = #selector(scan)
        put(scanButton,14,473,120,32,in:view)
        put(NSButton(title:"Pair with code…",target:self,action:#selector(pairSpeaker)),138,473,150,32,in:view)
        put(speakerNote,20,509,400,34,in:view)

        let login = NSButton(checkboxWithTitle:"Open at login",target:self,action:#selector(loginChanged(_:)))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        put(login,20,571,200,22,in:view)
        let done = NSButton(title:"Done",target:self,action:#selector(doneStations))
        done.keyEquivalent = "\r"
        put(done,334,566,90,32,in:view)
        if !options.isVisible { options.center() }
        options.makeKeyAndOrderFront(nil)
    }
    @objc func selectDefault(_ menu:NSPopUpButton) {
        defaults.set(stations[menu.indexOfSelectedItem].id,forKey:"stationID")
        updateHint()
    }
}

enum Schedule {
    struct Show { let title: String; let detail: String; let end: Date }
    /// The feed has no presenter field. Presenters appear only inside the titles.
    static func current(_ data:Data, service:String, at now:Date = Date()) -> Show? {
        guard let json = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              let shows = json["data"] as? [[String:Any]] else { return nil }
        let dates = ISO8601DateFormatter()
        for show in shows where show["service_id"] as? String == service {
            guard let start = dates.date(from:show["start"] as? String ?? ""),
                  let end = dates.date(from:show["end"] as? String ?? ""), start <= now, end > now,
                  let programme = show["programme"] as? [String:Any],
                  let titles = programme["titles"] as? [String:Any],
                  let title = titles["primary"] as? String else { continue }
            var detail = titles["secondary"] as? String ?? ""
            if detail.isEmpty || detail.range(of:#"^\d{1,2}/\d{1,2}/\d{4}"#,options:.regularExpression) != nil {
                detail = (programme["synopses"] as? [String:Any])?["short"] as? String ?? ""
            }
            return Show(title:title,detail:detail,end:end)
        }
        return nil
    }
}
