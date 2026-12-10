import AppKit
import Carbon
import IOKit.ps
import ServiceManagement
import IOKit.pwr_mgt

// MARK: - Private DFRFoundation functions (Control Strip)

private let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_LAZY)
private typealias SetPresenceFn = @convention(c) (CFString, Bool) -> Void
private typealias ShowCloseBoxFn = @convention(c) (Bool) -> Void
private let setControlStripPresence = dfr.flatMap { dlsym($0, "DFRElementSetControlStripPresenceForIdentifier") }
    .map { unsafeBitCast($0, to: SetPresenceFn.self) }
private let showCloseBox = dfr.flatMap { dlsym($0, "DFRSystemModalShowsCloseBoxWhenFrontMost") }
    .map { unsafeBitCast($0, to: ShowCloseBoxFn.self) }

extension NSTouchBarItem.Identifier {
    static let tray  = Self("ua.touchplus.tray")
    static let stats = Self("ua.touchplus.stats")
    static let crab  = Self("ua.touchplus.crab")
    static let note  = Self("ua.touchplus.note")
    static let actOpen  = Self("ua.touchplus.act.open")
    static let actWeb   = Self("ua.touchplus.act.web")
    static let actTip   = Self("ua.touchplus.act.tip")
    static let actFocus = Self("ua.touchplus.act.focus")
    static let actRates = Self("ua.touchplus.act.rates")
    static let actClip  = Self("ua.touchplus.act.clip")
    static let clipBack = Self("ua.touchplus.clip.back")
    static let menuBack = Self("ua.touchplus.menu.back")
    static let main     = Self("ua.touchplus.main")
    static let actApps  = Self("ua.touchplus.act.apps")
    static let actAwake = Self("ua.touchplus.act.awake")
    static let actDice  = Self("ua.touchplus.act.dice")
    static let appsBack = Self("ua.touchplus.apps.back")
    static func app(_ pid: pid_t) -> Self { Self("ua.touchplus.app.\(pid)") }
    static func clip(_ i: Int) -> Self { Self("ua.touchplus.clip.\(i)") }
}

// MARK: - Stats

enum Stats {
    private static var lastTicks: (busy: UInt64, total: UInt64) = (0, 0)

    static func cpuPercent() -> Int {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        let busy = UInt64(load.cpu_ticks.0) + UInt64(load.cpu_ticks.1) + UInt64(load.cpu_ticks.3)
        let total = busy + UInt64(load.cpu_ticks.2)
        defer { lastTicks = (busy, total) }
        let dt = total &- lastTicks.total
        guard lastTicks.total > 0, dt > 0 else { return 0 }
        return Int(Double(busy &- lastTicks.busy) / Double(dt) * 100)
    }

    /// (used GB, total GB)
    static func ram() -> (used: Double, total: Double) {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        let total = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        guard kr == KERN_SUCCESS else { return (0, total) }
        let page = UInt64(vm_kernel_page_size)
        let used = (UInt64(vm.active_count) + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)) * page
        return (Double(used) / 1_073_741_824, total)
    }

    static func battery() -> (percent: Int, charging: Bool, minutesLeft: Int?)? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  let cap = d[kIOPSCurrentCapacityKey] as? Int else { continue }
            let onAC = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            let charging = (d[kIOPSIsChargingKey] as? Bool) ?? false || onAC
            let key = charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey
            let mins = (d[key] as? Int).flatMap { $0 > 0 ? $0 : nil }
            return (cap, charging, mins)
        }
        return nil
    }
}

// MARK: - Shift+Cmd language switch

/// Switches to the next keyboard layout when Shift+Cmd are pressed and released
/// with no other key or click in between (so Cmd+Shift+Z etc. keep working).
/// Global event monitors need the Accessibility permission.
final class LanguageSwitcher {
    private var armed = false
    private var monitor: Any?
    static let defaultsKey = "shiftCmdSwitch"

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.defaultsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.defaultsKey); installIfPossible() }
    }

    var hasPermission: Bool { AXIsProcessTrusted() }

    func requestPermission() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    /// Safe to call repeatedly: installs the monitor once permission is granted.
    func installIfPossible() {
        if !enabled {
            if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
            return
        }
        guard monitor == nil, hasPermission else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        ) { [weak self] e in self?.handle(e) }
    }

    private func handle(_ e: NSEvent) {
        guard e.type == .flagsChanged else { armed = false; return }
        let f = e.modifierFlags.intersection([.command, .shift, .option, .control])
        if f == [.command, .shift] {
            armed = true
        } else if f.isEmpty {
            if armed { selectNextLayout() }
            armed = false
        } else if !f.isSubset(of: [.command, .shift]) {
            armed = false   // Option/Control joined in
        }
    }

    private func selectNextLayout() {
        let filter = [kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
                      kTISPropertyInputSourceIsSelectCapable as String: true] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource],
              list.count > 1,
              let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return }
        func id(_ s: TISInputSource) -> String {
            guard let p = TISGetInputSourceProperty(s, kTISPropertyInputSourceID) else { return "" }
            return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
        }
        let idx = list.firstIndex { id($0) == id(current) } ?? -1
        TISSelectInputSource(list[(idx + 1) % list.count])
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate {
    private var statusItem: NSStatusItem!
    private var trayItem: NSCustomTouchBarItem!
    private let switcher = LanguageSwitcher()

    private let statsLabel = NSTextField(labelWithString: "")
    private let noteButton = NSButton(title: "", target: nil, action: nil)
    private let crabButton = NSButton(title: "", target: nil, action: nil)
    private var menuShown = false
    private var menuOpened = Date.distantPast
    private var focusButton: NSButton?
    private let ratesButton = NSButton(title: "€ … · $ …", target: nil, action: nil)
    private var ratesUpdated: Date?
    private var ratesAttempt = Date.distantPast
    private var flashText: String?
    private var flashUntil = Date.distantPast
    private static let mainActions: [NSTouchBarItem.Identifier] = [.menuBack, .actApps, .actAwake, .actDice]
    private var awakeAssertion: IOPMAssertionID?
    private var awakeButton: NSButton?
    private var gestureLastX: [Int: CGFloat] = [:]
    private static let clipActions: [NSTouchBarItem.Identifier] =
        [.clipBack] + ClipboardAsk.allCases.indices.map { NSTouchBarItem.Identifier.clip($0) }

    private var mood: CrabMood = .idle
    private var statusText: String?
    private var tip = Tips.next()
    private var tipChanged = Date()
    private var frame = 0
    private var focusEnd: Date?
    private var focusDoneUntil: Date?

    private var slowTimer: Timer?
    private var animTimer: Timer?

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private lazy var bar: NSTouchBar = {
        let b = NSTouchBar()
        b.delegate = self
        b.defaultItemIdentifiers = [.main]
        return b
    }()

    private lazy var actionsBar: NSTouchBar = {
        let b = NSTouchBar()
        b.delegate = self
        b.defaultItemIdentifiers = Self.mainActions
        return b
    }()

    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupStatusItem()
        setupControlStrip()

        statsLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        statsLabel.textColor = NSColor(white: 1, alpha: 0.75)

        noteButton.isBordered = false
        noteButton.target = self
        noteButton.action = #selector(nextTip)
        noteButton.font = .systemFont(ofSize: 14)
        noteButton.alignment = .left
        noteButton.lineBreakMode = .byTruncatingTail
        noteButton.widthAnchor.constraint(equalToConstant: 245).isActive = true

        crabButton.isBordered = false
        crabButton.imagePosition = .imageOnly
        crabButton.target = self
        crabButton.action = #selector(openActions)

        ratesButton.isBordered = false
        ratesButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        noteButton.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        ratesButton.target = self
        ratesButton.action = #selector(refreshRates)
        refreshRates()

        // Ask for Accessibility only once; after that the menu item can ask again.
        if switcher.enabled && !switcher.hasPermission && !UserDefaults.standard.bool(forKey: "askedAX") {
            UserDefaults.standard.set(true, forKey: "askedAX")
            switcher.requestPermission()
        }
        switcher.installIfPossible()

        slowTick()
        animate()
        slowTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.slowTick() }
        animTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in self?.animate() }

        presentBar()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(openActions),
                                                            name: .init("ua.touchplus.openActions"), object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(didWake),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc private func didWake() {
        setupControlStrip()
        presentBar()
    }

    // MARK: Control Strip / presentation

    @objc private func setupControlStrip() {
        showCloseBox?(true)
        if trayItem == nil {
            trayItem = NSCustomTouchBarItem(identifier: .tray)
            let b = NSButton(image: Crab.image(mood: .idle, frame: 1, height: 20), target: self, action: #selector(presentBar))
            trayItem.view = b
        }
        NSTouchBarItem.removeSystemTrayItem(trayItem)
        NSTouchBarItem.addSystemTrayItem(trayItem)
        setControlStripPresence?(NSTouchBarItem.Identifier.tray.rawValue as CFString, true)
    }

    @objc func presentBar() {
        slowTick()
        let sel = NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")
        guard NSTouchBar.responds(to: sel) else {
            NSLog("TouchPlus: this macOS has no presentSystemModalTouchBar:placement:")
            return
        }
        // placement 0: our bar takes the app area (no more word suggestions), Control Strip stays on the right
        NSTouchBar.presentSystemModalTouchBar(bar, placement: 0, systemTrayItemIdentifier: .tray)
    }

    // MARK: Items

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        switch id {
        case .main:
            // One container for the whole bar so 2/3-finger swipes work anywhere on it.
            let spacer = NSView()
            spacer.setContentHuggingPriority(.init(1), for: .horizontal)
            spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
            let stack = NSStackView(views: [crabButton, noteButton, spacer, ratesButton, statsLabel])
            stack.orientation = .horizontal
            stack.spacing = 12
            statsLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            let w = stack.widthAnchor.constraint(equalToConstant: 680)
            w.priority = .init(200)
            w.isActive = true
            for fingers in [2, 3] {
                let g = NSPanGestureRecognizer(target: self, action: fingers == 2 ? #selector(pan2(_:)) : #selector(pan3(_:)))
                g.numberOfTouchesRequired = fingers
                g.allowedTouchTypes = .direct
                stack.addGestureRecognizer(g)
            }
            let item = NSCustomTouchBarItem(identifier: id)
            item.view = stack
            return item
        case .crab:
            let item = NSCustomTouchBarItem(identifier: id)
            item.view = crabButton
            return item
        case .actApps:
            return action(id, "🧭 Програми", dismiss: false) { [weak self] in self?.showApps() }
        case .appsBack:
            return action(id, "←", dismiss: false) { [weak self] in
                self?.actionsBar.defaultItemIdentifiers = Self.mainActions
            }
        case .actAwake:
            let item = action(id, "") { [weak self] in self?.toggleAwake() }
            awakeButton = item.view as? NSButton
            updateAwakeButton()
            return item
        case .actDice:
            return action(id, "🎲 Так чи ні?") { [weak self] in
                NSSound(named: "Pop")?.play()
                self?.flash(Bool.random() ? "🎲 ✅ ТАК!" : "🎲 ❌ НІ")
            }
        case _ where id.rawValue.hasPrefix("ua.touchplus.app."):
            guard let pid = pid_t(id.rawValue.split(separator: ".").last ?? ""),
                  let running = NSRunningApplication(processIdentifier: pid) else { return nil }
            let item = NSCustomTouchBarItem(identifier: id)
            item.view = AppTile(app: running,
                                onTap: { [weak self] in
                                    running.activate()
                                    self?.closeMenu()
                                },
                                onLongPress: { [weak self] in
                                    guard running.bundleIdentifier != "com.apple.finder" else {
                                        self?.flash("Finder закрити не можна 🙂"); return
                                    }
                                    let name = running.localizedName ?? "програму"
                                    running.terminate()
                                    self?.flash("✖️ Закриваю \(name)")
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.showApps() }
                                })
            return item
        case .menuBack:
            return action(id, "← 🦀") {}
        case .note:
            let item = NSCustomTouchBarItem(identifier: id)
            item.view = noteButton
            return item
        case .stats:
            let item = NSCustomTouchBarItem(identifier: id)
            item.view = statsLabel
            return item
        case .actOpen:
            return action(id, "💬 Claude") {
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/Applications/Claude.app"),
                                                   configuration: .init())
            }
        case .actWeb:
            return action(id, "🌐 claude.ai") {
                NSWorkspace.shared.open(URL(string: "https://claude.ai/new")!)
            }
        case .actTip:
            return action(id, "💡 Ідея") { [weak self] in self?.nextTip() }
        case .actRates:
            let item = NSCustomTouchBarItem(identifier: id)
            item.view = ratesButton
            return item
        case .actClip:
            return action(id, "📋 Скопійоване", dismiss: false) { [weak self] in
                self?.actionsBar.defaultItemIdentifiers = Self.clipActions
            }
        case .clipBack:
            return action(id, "←", dismiss: false) { [weak self] in
                self?.actionsBar.defaultItemIdentifiers = Self.mainActions
            }
        case _ where id.rawValue.hasPrefix("ua.touchplus.clip."):
            guard let i = Int(id.rawValue.split(separator: ".").last ?? ""), ClipboardAsk.allCases.indices.contains(i)
            else { return nil }
            let ask = ClipboardAsk.allCases[i]
            return action(id, ask.title) { [weak self] in
                if !ask.open() { self?.flash("📋 Спершу скопіюй текст") }
            }
        case .actFocus:
            let item = action(id, "") { [weak self] in self?.toggleFocus() }
            focusButton = item.view as? NSButton
            updateFocusButton()
            return item
        default:
            return nil
        }
    }

    private func action(_ id: NSTouchBarItem.Identifier, _ title: String, dismiss: Bool = true,
                        _ handler: @escaping () -> Void) -> NSCustomTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: id)
        item.view = ClosureButton(title: title) { [weak self] in
            handler()
            if dismiss { self?.closeMenu() }
        }
        return item
    }

    /// The crab menu is a second full bar (popovers don't open inside a system-modal bar).
    @objc private func openActions() {
        actionsBar.defaultItemIdentifiers = Self.mainActions
        menuShown = true
        menuOpened = Date()
        NSTouchBar.presentSystemModalTouchBar(actionsBar, placement: 0, systemTrayItemIdentifier: .tray)
    }

    private func closeMenu() {
        guard menuShown else { return }
        menuShown = false
        NSTouchBar.dismissSystemModalTouchBar(actionsBar)
        presentBar()
    }

    // MARK: Mini-Dock

    private func showApps() {
        menuOpened = Date()
        let me = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != me && !$0.isTerminated }
            .prefix(11)
        actionsBar.defaultItemIdentifiers = [.appsBack] + apps.map { .app($0.processIdentifier) }
        if apps.isEmpty { flash("Немає відкритих програм") }
    }

    // MARK: Keep awake

    private func toggleAwake() {
        if let a = awakeAssertion {
            IOPMAssertionRelease(a)
            awakeAssertion = nil
            flash("😴 Mac знову може засинати")
        } else {
            var a: IOPMAssertionID = 0
            let r = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                "TouchPlus: Не засинати" as CFString, &a)
            if r == kIOReturnSuccess { awakeAssertion = a; flash("☕ Mac не засне, доки не вимкнеш") }
        }
        updateAwakeButton()
        slowTick()
    }

    private func updateAwakeButton() {
        awakeButton?.title = awakeAssertion == nil ? "☕ Не засинати" : "😴 Дозволити сон"
    }

    // MARK: Gestures (2 fingers: volume, 3 fingers: brightness)

    @objc private func pan2(_ g: NSPanGestureRecognizer) { pan(g, fingers: 2, step: 12, up: 0, down: 1) }
    @objc private func pan3(_ g: NSPanGestureRecognizer) { pan(g, fingers: 3, step: 18, up: 2, down: 3) }

    private func pan(_ g: NSPanGestureRecognizer, fingers: Int, step: CGFloat, up: Int32, down: Int32) {
        let x = g.location(in: g.view).x
        switch g.state {
        case .began:
            gestureLastX[fingers] = x
        case .changed:
            guard let last = gestureLastX[fingers], abs(x - last) >= step else { return }
            postAuxKey(x > last ? up : down)
            gestureLastX[fingers] = x
        default:
            gestureLastX[fingers] = nil
        }
    }

    /// Same as pressing the volume/brightness keys (shows the system HUD).
    private func postAuxKey(_ key: Int32) {
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
            let data1 = Int((key << 16) | ((down ? 0xa : 0xb) << 8))
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                               windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }

    // MARK: Exchange rates (EUR/USD in PLN)

    @objc private func refreshRates() {
        ratesAttempt = Date()
        Rates.fetch { [weak self] eur, usd in
            guard let self else { return }
            func f(_ v: Double?) -> String { v.map { String(format: "%.2f", $0) } ?? "?" }
            if eur != nil || usd != nil { self.ratesUpdated = Date() }
            self.ratesButton.attributedTitle = NSAttributedString(
                string: "€ \(f(eur))  $ \(f(usd)) zł",
                attributes: [.foregroundColor: NSColor.white,
                             .font: NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .medium)])
            self.ratesButton.invalidateIntrinsicContentSize()
        }
    }

    private func flash(_ text: String) {
        flashText = text
        flashUntil = Date().addingTimeInterval(4)
        updateNote()
    }

    @objc private func nextTip() {
        tip = Tips.next()
        tipChanged = Date()
        updateNote()
    }

    // MARK: Focus timer (25 min)

    private func toggleFocus() {
        focusEnd = focusEnd == nil ? Date().addingTimeInterval(25 * 60) : nil
        focusDoneUntil = nil
        updateFocusButton()
        updateNote()
    }

    private func updateFocusButton() {
        focusButton?.title = focusEnd == nil ? "🍅 Фокус 25 хв" : "⏹ Стоп фокус"
    }

    // MARK: Updates

    private func slowTick() {
        switcher.installIfPossible()   // picks up the Accessibility permission once granted
        if menuShown, Date().timeIntervalSince(menuOpened) > 20 { closeMenu() }

        let s = ClaudeStatus.current()
        mood = s.mood
        statusText = s.text

        if let end = focusEnd, end <= Date() {
            focusEnd = nil
            focusDoneUntil = Date().addingTimeInterval(60)
            NSSound(named: "Glass")?.play()
            updateFocusButton()
        }
        if Date().timeIntervalSince(tipChanged) > 60 { tip = Tips.next(); tipChanged = Date() }
        let ratesFresh = ratesUpdated.map { Date().timeIntervalSince($0) < 3600 } ?? false
        if !ratesFresh, Date().timeIntervalSince(ratesAttempt) > 600 { refreshRates() }

        let ram = Stats.ram()
        var parts = ["CPU \(Stats.cpuPercent())%", String(format: "RAM %.1f/%.0f", ram.used, ram.total)]
        if let t = SMC.shared?.cpuTemp() { parts.insert(String(format: "%.0f°C", t), at: 1) }
        if let rpm = SMC.shared?.fanRPM() {
            parts.append(rpm < 100 ? "🌀 стоп" : String(format: "🌀 %.0f", rpm))
        }
        if awakeAssertion != nil { parts.insert("☕", at: 0) }
        statsLabel.stringValue = parts.joined(separator: " · ")
        updateNote()
    }

    private func animate() {
        frame += 1
        crabButton.image = Crab.image(mood: mood, frame: frame)
        if mood == .working { updateNote() }   // animated dots
    }

    private func updateNote() {
        let text: String
        if let f = flashText, flashUntil > Date() {
            text = f
        } else if let s = statusText, mood != .idle {
            text = mood == .working ? s + String(repeating: ".", count: frame % 4) : s
        } else if let end = focusEnd {
            let left = max(0, Int(end.timeIntervalSinceNow))
            text = String(format: "🍅 Фокус: %d:%02d", left / 60, left % 60)
        } else if let until = focusDoneUntil, until > Date() {
            text = "🍅 Готово! Відпочинь 5 хв ☕"
        } else {
            text = tip
        }
        guard noteButton.title != text else { return }
        noteButton.attributedTitle = NSAttributedString(string: text, attributes: [
            .foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 14),
        ])
        noteButton.invalidateIntrinsicContentSize()
    }

    // MARK: Menu bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Crab.image(mood: .idle, frame: 1, height: 16)
        let menu = NSMenu()
        menu.addItem(withTitle: "Показати краба на тач-барі", action: #selector(presentBar), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Повернути кнопку в Control Strip", action: #selector(setupControlStrip), keyEquivalent: "").target = self
        menu.addItem(.separator())
        let login = menu.addItem(withTitle: "Запускати при вході", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        let sw = menu.addItem(withTitle: "Shift+Cmd змінює мову", action: #selector(toggleSwitcher(_:)), keyEquivalent: "")
        sw.target = self
        sw.state = switcher.enabled ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "Вийти", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    @objc private func toggleSwitcher(_ item: NSMenuItem) {
        switcher.enabled.toggle()
        if switcher.enabled && !switcher.hasPermission { switcher.requestPermission() }
        item.state = switcher.enabled ? .on : .off
    }

    @objc private func toggleLogin(_ item: NSMenuItem) {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { NSLog("TouchPlus login item: \(error)") }
        item.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }
}

final class ClosureButton: NSButton {
    private let handler: () -> Void
    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: .zero)
        self.title = title
        bezelStyle = .rounded
        target = self
        action = #selector(fire)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler() }
}

/// App icon for the mini-Dock: tap opens the app, hold ~0.7 s (turns red) and release to quit it.
final class AppTile: NSView {
    private let onTap: () -> Void
    private let onLongPress: () -> Void
    private var holdTimer: Timer?
    private var armed = false

    init(app: NSRunningApplication, onTap: @escaping () -> Void, onLongPress: @escaping () -> Void) {
        self.onTap = onTap
        self.onLongPress = onLongPress
        super.init(frame: NSRect(x: 0, y: 0, width: 46, height: 30))
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.backgroundColor = NSColor(white: 1, alpha: 0.12).cgColor
        allowedTouchTypes = .direct
        let icon = NSImageView(image: app.icon ?? NSImage())
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 46), heightAnchor.constraint(equalToConstant: 30),
            icon.centerXAnchor.constraint(equalTo: centerXAnchor), icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 26), icon.heightAnchor.constraint(equalToConstant: 26),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func touchesBegan(with event: NSEvent) {
        armed = false
        layer?.backgroundColor = NSColor(white: 1, alpha: 0.3).cgColor
        holdTimer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: false) { [weak self] _ in
            self?.armed = true
            self?.layer?.backgroundColor = NSColor.systemRed.cgColor
        }
    }
    override func touchesEnded(with event: NSEvent) {
        holdTimer?.invalidate()
        layer?.backgroundColor = NSColor(white: 1, alpha: 0.12).cgColor
        armed ? onLongPress() : onTap()
    }
    override func touchesCancelled(with event: NSEvent) {
        holdTimer?.invalidate()
        armed = false
        layer?.backgroundColor = NSColor(white: 1, alpha: 0.12).cgColor
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
