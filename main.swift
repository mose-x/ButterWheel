// ButterWheel - 轻量 macOS 滚轮增强（单文件，零依赖）
//
// 功能：平滑滚动 / 鼠标方向独立反转 / 丝滑档位 / 修饰键透传 / Fn/Ctrl横滚 / 排除应用 / 开机自启 / 菜单栏常驻
// 构建：./build.sh(swiftc -O + 稳定身份 ad-hoc签名)
// 参数：[--step 60] [--tau 90] [--no-invert] 覆盖已保存设置
//
// 结构：Settings(设置) -> ScrollEngine(插值动画) -> EventRouter(事件分发) -> AutoStart(自启) -> AppController(菜单栏/生命周期)

import Cocoa
import CoreGraphics

// MARK: - 日志

let logPath = NSString(string: "~/Library/Logs/butterwheel.log").expandingTildeInPath
freopen(logPath, "a", stderr)
setvbuf(stderr, nil, _IONBF, 0)
func log(_ s: String) { fputs("[butterwheel] \(s)\n", stderr) }

// MARK: - 档位与设置

struct Preset {
    let name: String
    let step: Double // 每隔滚轮像素数
    let tau: Double // 缓动时间常数（秒），约3xtau 送达 95%

    static let all: [Preset] = [
        Preset(name: "极致", step: 30, tau: 0.030),
        Preset(name: "跟手", step: 45, tau: 0.045),
        Preset(name: "标准", step: 60, tau: 0.090),
        Preset(name: "软绵", step: 70, tau: 0.160),
        Preset(name: "极绵", step: 85, tau: 0.260)
    ]
}

final class Settings {
    static let shared = Settings()
    private let store = UserDefaults(suiteName: "com.mose.butterwheel.settings") ?? .standard

    var step: Double { didSet { store.set(step, forKey: "step") } }
    var tau: Double { didSet { store.set(tau, forKey: "tau") } }
    var invert: Bool { didSet { store.set(invert, forKey: "invert") } }   // 反转鼠标滚轮方向（触摸板不受影响）
    var modifierPassthrough: Bool { didSet { store.set(modifierPassthrough, forKey: "modifierPassthrough") } }

    var fnHorizontal: Bool { didSet { store.set(fnHorizontal, forKey: "fnHorizontal") } }
    var excludedApps: [String: String] { didSet { store.set(excludedApps, forKey: "excludedApps") } }

    private init() {
        step = store.object(forKey: "step") as? Double ?? 60
        tau = store.object(forKey: "tau") as? Double ?? 0.090
        invert = store.object(forKey: "invert") as? Bool ?? true
        modifierPassthrough = store.bool(forKey: "modifierPassthrough")
        fnHorizontal = store.bool(forKey: "fnHorizontal")
        excludedApps = store.dictionary(forKey: "excludedApps") as? [String: String] ?? [:]
    }

    func apply(_ p: Preset) { step = p.step; tau = p.tau }
    func matches(_ p: Preset) -> Bool { abs(p.step - step) < 0.5 && abs(p.tau - tau) < 0.001 }
    func isExcluded(_ bundleID: String) -> Bool { excludedApps[bundleID] != nil }
}

// 命令行参数覆盖

var cliArgs = Array(CommandLine.arguments.dropFirst())
var argIndex = 0
while argIndex < cliArgs.count {
    switch cliArgs[argIndex] {
    case "--step":
        argIndex += 1
        if argIndex < cliArgs.count, let v = Double(cliArgs[argIndex]) { Settings.shared.step = v }
    case "--tau":
        argIndex += 1
        if argIndex < cliArgs.count, let v = Double(cliArgs[argIndex]) { Settings.shared.tau = v / 1000.0 }
    case "--no-invert":
        Settings.shared.invert = false
    default:
        log("unknown arg: \(cliArgs[argIndex])")
    }
    argIndex += 1
}

// MARK: - 滚动引擎：离散事件 → 指数缓动像素动画

final class ScrollEngine {
    private var pendingX = 0.0
    private var pendingY = 0.0
    private var timer: DispatchSourceTimer?
    private var lastTick: CFTimeInterval = 0

    /// 累加目标像素并启动动画（快滚自然累积成惯性）
    func feed(dx: Double, dy: Double) {
        pendingX += dx
        pendingY += dy
        startTimer()
    }

    func flush() {
        timer?.cancel()
        timer = nil
        pendingX = 0
        pendingY = 0
    }

    private func startTimer() {
        guard timer == nil else { return }
        lastTick = CACurrentMediaTime()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now(), repeating: .milliseconds(8))   // ~120fps
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = max(now - lastTick, 0.001)
        lastTick = now
        let k = 1 - exp(-dt / Settings.shared.tau)   // 指数缓出：每帧发出剩余量的一部分

        let iy = Int32((pendingY * k).rounded(.towardZero))
        let ix = Int32((pendingX * k).rounded(.towardZero))
        pendingY -= Double(iy)
        pendingX -= Double(ix)
        post(dy: iy, dx: ix)

        if abs(pendingY) < 1 && abs(pendingX) < 1 { flush() }
    }

    private func post(dy: Int32, dx: Int32) {
        guard dy != 0 || dx != 0,
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                            wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) else { return }
        // 标记为连续事件：自己的 tap 直接放行，不会形成回环
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e.post(tap: .cgSessionEventTap)
    }
}

// MARK: - 事件路由：tap 回调的全部决策

final class EventRouter {
    let engine = ScrollEngine()
    var tap: CFMachPort?
    var enabled = false
    var fnDown = false               // fn 状态自己跟踪（滚轮事件不带 fn 标志）
    var frontmostBundleID = ""       // 排除名单用，由前台应用通知维护

    func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if enabled, let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
            return pass
        }
        // fn 按下/抬起 (keycode 63) → 维护 fnDown
        if type == .flagsChanged {
            if event.getIntegerValueField(.keyboardEventKeycode) == 63 {
                fnDown = event.flags.contains(.maskSecondaryFn)
            }
            return pass
        }
        guard type == .scrollWheel, enabled else { return pass }

        // 触摸板 / 自己合成的像素事件：连续，直接放行
        if event.getIntegerValueField(.scrollWheelEventIsContinuous) == 1 { return pass }

        let s = Settings.shared
        // 排除名单内的前台应用：完全原生
        if !frontmostBundleID.isEmpty && s.isExcluded(frontmostBundleID) { return pass }

        // Fn/Ctrl 横滚优先于修饰键透传
        let wantH = s.fnHorizontal &&
            (fnDown || event.flags.contains(.maskSecondaryFn) || event.flags.contains(.maskControl))
        if s.modifierPassthrough && !wantH &&
            !event.flags.intersection([.maskShift, .maskCommand, .maskAlternate, .maskControl]).isEmpty {
            return pass
        }

        let linesY = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let linesX = event.getIntegerValueField(.scrollWheelEventDeltaAxis2)
        if linesY == 0 && linesX == 0 { return pass }

        let pixelsPerLine = (s.invert ? -1 : 1) * s.step
        if wantH && linesY != 0 {
            engine.feed(dx: Double(linesY) * pixelsPerLine, dy: 0)   // 上下滚轮 → 横向
        } else {
            engine.feed(dx: 0, dy: Double(linesY) * pixelsPerLine)
        }
        engine.feed(dx: Double(linesX) * pixelsPerLine, dy: 0)
        return nil   // 吞掉原始离散事件，由动画接管
    }
}

let router = EventRouter()

let eventTapCallback: CGEventTapCallBack = { _, type, event, _ in
    router.handle(type, event)
}

// MARK: - 开机自启（用户级 LaunchAgent）

enum AutoStart {
    static let label = "com.mose.butterwheel"
    static let plistPath = NSString(string: "~/Library/LaunchAgents/\(label).plist").expandingTildeInPath

    static var isEnabled: Bool { FileManager.default.fileExists(atPath: plistPath) }

    static var exePath: String {
        var buf = [CChar](repeating: 0, count: 4096)
        var size = UInt32(buf.count)
        var raw = CommandLine.arguments[0]
        if _NSGetExecutablePath(&buf, &size) == 0 { raw = String(cString: buf) }
        // LaunchAgent 需要绝对路径：realpath 解析相对路径与符号链接
        if let rp = realpath(raw, nil) {
            let abs = String(cString: rp)
            free(rp)
            return abs
        }
        return URL(fileURLWithPath: raw).absoluteURL.path
    }

    static func plist() -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(label)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(exePath)</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <dict>
                <key>SuccessfulExit</key>
                <false/>
            </dict>
            <key>ProcessType</key>
            <string>Interactive</string>
            <key>LimitLoadToSessionType</key>
            <string>Aqua</string>
            <key>StandardOutPath</key>
            <string>/dev/null</string>
            <key>StandardErrorPath</key>
            <string>/dev/null</string>
        </dict>
        </plist>
        """
    }

    static func enable() {
        do {
            try plist().write(toFile: plistPath, atomically: true, encoding: .utf8)
        } catch {
            log("AutoStart write failed: \(error)")
            return
        }
        // bootstrap 拉起新实例，其 killOtherInstances 收掉当前实例，无缝接管
        let st = launchctl(["bootstrap", "gui/\(getuid())", plistPath])
        log("AutoStart enabled (bootstrap=\(st))")
    }

    static func disable() {
        _ = launchctl(["bootout", "gui/\(getuid())/\(label)"])
        try? FileManager.default.removeItem(atPath: plistPath)
        // bootout 会杀掉 launchd 下的当前实例；先以新会话拉起替身再退出
        spawnDetached(exePath)
        log("AutoStart disabled, detached successor spawned")
    }

    /// 旧 KeepAlive=true 会与双击启动的实例互相残杀：迁移为 SuccessfulExit=false
    static func migrateFormatIfNeeded() {
        guard isEnabled,
            let s = try? String(contentsOfFile: plistPath, encoding: .utf8),
            s.contains("KeepAlive"), !s.contains("SuccessfulExit") else { return }
        try? plist().write(toFile: plistPath, atomically: true, encoding: .utf8)
        _ = launchctl(["bootout", "gui/\(getuid())/\(label)"])
        _ = launchctl(["bootstrap", "gui/\(getuid())", plistPath])
        log("AutoStart plist migrated to SuccessfulExit=false")
    }

    @discardableResult
    static func launchctl(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = Pipe()
        p.standardError = Pipe()
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// 以新会话脱离当前 launchd job，避免 bootout 时被连带杀掉
    static func spawnDetached(_ path: String) {
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))
        var pid: pid_t = 0
        path.withCString { exe in
            var args: [UnsafeMutablePointer<CChar>?] = [strdup(exe), nil]
            args.withUnsafeMutableBufferPointer { buf in
                _ = posix_spawn(&pid, exe, nil, &attr, buf.baseAddress, environ)
            }
            free(args[0])
        }
        posix_spawnattr_destroy(&attr)
    }
}

// MARK: - 菜单栏控制器与生命周期

final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var infoItem: NSMenuItem!
    private var startItem: NSMenuItem!
    private var stopItem: NSMenuItem!
    private var restartItem: NSMenuItem!
    private var autoStartItem: NSMenuItem!
    private var modifierItem: NSMenuItem!
    private var fnItem: NSMenuItem!
    private var quitItem: NSMenuItem!
    private var presetItems: [NSMenuItem] = []
    private var excludeMenu: NSMenu!
    private var permissionTimer: Timer?
    private var prompted = false
    private var signalSources: [DispatchSourceSignal] = []

    // —— 生命周期 ——

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)   // 不在程序坞显示，仅菜单栏常驻
        killOtherInstances()
        AutoStart.migrateFormatIfNeeded()
        buildStatusItem()
        installSignalHandlers()
        trackFrontmostApp()
        start()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            self.start()   // 未授权时每 3s 重试，授权后自动生效
        }
        refreshMenu()
    }

    func applicationWillTerminate(_ n: Notification) {
        stop()
        // launchd KeepAlive 会复活退出的进程：卸载本次会话的 job，plist 保留下次登录自启
        if AutoStart.isEnabled {
            AutoStart.launchctl(["bootout", "gui/\(getuid())/\(AutoStart.label)"])
        }
    }

    /// 单实例：收掉同名残留，避免双重反转
    private func killOtherInstances() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        p.arguments = ["-x", "butterwheel"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let me = ProcessInfo.processInfo.processIdentifier
        var killed = false
        for line in (String(data: data, encoding: .utf8) ?? "").split(separator: "\n") {
            if let pid = Int32(line.trimmingCharacters(in: .whitespaces)), pid != me {
                kill(pid, SIGTERM)
                killed = true
            }
        }
        if killed { Thread.sleep(forTimeInterval: 0.5) }
    }

    /// pkill / Ctrl-C 干净退出；关终端的 SIGHUP 直接忽略
    private func installSignalHandlers() {
        signal(SIGHUP, SIG_IGN)
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { self.stop(); exit(0) }
            src.resume()
            signalSources.append(src)
        }
    }

    /// 跟踪前台应用（排除名单用），切换时清掉未发完的滚动动画
    private func trackFrontmostApp() {
        router.frontmostBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { n in
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                router.frontmostBundleID = app.bundleIdentifier ?? ""
                router.engine.flush()
            }
        }
    }

    // —— 事件 tap ——

    private func start() {
        if let t = router.tap {
            CGEvent.tapEnable(tap: t, enable: true)
            router.enabled = true
        } else {
            createTap()
        }
        refreshMenu()
    }

    private func createTap() {
        let mask = CGEventMask((1 << CGEventType.scrollWheel.rawValue) | (1 << CGEventType.flagsChanged.rawValue))
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                        place: .headInsertEventTap,
                                        options: .defaultTap,
                                        eventsOfInterest: mask,
                                        callback: eventTapCallback,
                                        userInfo: nil) else {
            if !prompted {
                prompted = true
                log("waiting for Accessibility permission")
                let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(opts)
            }
            return
        }
        router.tap = t
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        router.enabled = true
        permissionTimer?.invalidate()
        permissionTimer = nil
        let s = Settings.shared
        log("running. step=\(s.step)px tau=\(Int(s.tau * 1000))ms invert=\(s.invert)")
    }

    private func stop() {
        router.enabled = false
        if let t = router.tap { CGEvent.tapEnable(tap: t, enable: false) }
        router.engine.flush()
        refreshMenu()
    }

    // —— 菜单栏 ——

    private func item(_ title: String, _ action: Selector?, key: String = "") -> NSMenuItem {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: key)
        it.target = self
        return it
    }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let data = Data(base64Encoded: menubarIconB64), let img = NSImage(data: data) {
            img.size = NSSize(width: 15, height: 15)
            img.isTemplate = true   // 模板渲染：系统自动出灰色，随深浅色模式自适应
            statusItem.button?.image = img
        } else {
            statusItem.button?.title = "B"
        }

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self

        infoItem = item("…", nil)
        infoItem.isEnabled = false
        menu.addItem(infoItem)
        menu.addItem(.separator())

        startItem = item("启动", #selector(menuStart))
        stopItem = item("停止", #selector(menuStop))
        restartItem = item("重启", #selector(menuRestart))
        [startItem, stopItem, restartItem].forEach { menu.addItem($0!) }
        menu.addItem(.separator())

        let smoothItem = item("丝滑程度", nil)
        let smoothMenu = NSMenu()
        smoothMenu.autoenablesItems = false
        for (idx, p) in Preset.all.enumerated() {
            let it = item("\(p.name) \(Int(p.step))px · \(Int(p.tau * 1000))ms", #selector(menuPreset(_:)))
            it.tag = idx
            smoothMenu.addItem(it)
            presetItems.append(it)
        }
        smoothItem.submenu = smoothMenu
        menu.addItem(smoothItem)

        autoStartItem = item("开机自启", #selector(menuAutoStart))
        modifierItem = item("修饰键透传", #selector(menuModifier))
        fnItem = item("Fn/Ctrl左右滚动", #selector(menuFnScroll))
        [autoStartItem, modifierItem, fnItem].forEach { menu.addItem($0!) }

        let excludeItem = item("排除应用", nil)
        excludeMenu = NSMenu()
        excludeMenu.autoenablesItems = false
        excludeMenu.delegate = self
        excludeItem.submenu = excludeMenu
        menu.addItem(excludeItem)
        menu.addItem(.separator())

        quitItem = item("退出 ButterWheel", #selector(menuQuit), key: "q")
        menu.addItem(quitItem)
        statusItem.menu = menu
    }

    private func refreshMenu() {
        let s = Settings.shared
        if router.tap == nil {
            infoItem.title = "等待辅助功能权限…"
        } else if router.enabled {
            infoItem.title = "运行中 · \(Int(s.step))px/格 · \(Int(s.tau * 1000))ms · 反转\(s.invert ? "开" : "关")"
        } else {
            infoItem.title = "已停止"
        }
        startItem.isEnabled = !router.enabled
        stopItem.isEnabled = router.enabled
        restartItem.isEnabled = router.tap != nil
        autoStartItem.state = AutoStart.isEnabled ? .on : .off
        modifierItem.state = s.modifierPassthrough ? .on : .off
        fnItem.state = s.fnHorizontal ? .on : .off
        for (idx, it) in presetItems.enumerated() {
            it.state = s.matches(Preset.all[idx]) ? .on : .off
        }
        rebuildExcludeMenu()
    }

    private func rebuildExcludeMenu() {
        excludeMenu.removeAllItems()
        let front = NSWorkspace.shared.frontmostApplication
        let bid = front?.bundleIdentifier
        let add = item("添加当前应用：\(front?.localizedName ?? "未知")", #selector(menuAddExclude))
        add.isEnabled = bid != nil && !Settings.shared.isExcluded(bid!)
        excludeMenu.addItem(add)
        let excluded = Settings.shared.excludedApps
        if !excluded.isEmpty {
            excludeMenu.addItem(.separator())
            for (id, name) in excluded.sorted(by: { $0.value < $1.value }) {
                let it = item("\(name)（点击移除）", #selector(menuRemoveExclude(_:)))
                it.representedObject = id
                it.state = .on
                excludeMenu.addItem(it)
            }
        }
    }

    func menuWillOpen(_ menu: NSMenu) { refreshMenu() }

    // —— 菜单动作 ——

    @objc private func menuStart() { start() }
    @objc private func menuStop() { stop() }
    @objc private func menuRestart() {
        stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.start() }
    }

    @objc private func menuPreset(_ sender: NSMenuItem) {
        let p = Preset.all[sender.tag]
        Settings.shared.apply(p)
        log("preset: \(p.name) step=\(p.step) tau=\(Int(p.tau * 1000))ms")
        refreshMenu()
    }

    @objc private func menuAutoStart() {
        AutoStart.isEnabled ? AutoStart.disable() : AutoStart.enable()
        refreshMenu()
    }

    @objc private func menuModifier() {
        Settings.shared.modifierPassthrough.toggle()
        log("modifier passthrough: \(Settings.shared.modifierPassthrough)")
        refreshMenu()
    }

    @objc private func menuFnScroll() {
        Settings.shared.fnHorizontal.toggle()
        log("fn horizontal scroll: \(Settings.shared.fnHorizontal)")
        refreshMenu()
    }

    @objc private func menuAddExclude() {
        guard let app = NSWorkspace.shared.frontmostApplication,
            let bid = app.bundleIdentifier else { return }
        Settings.shared.excludedApps[bid] = app.localizedName ?? bid
        log("excluded app added: \(bid)")
        refreshMenu()
    }

    @objc private func menuRemoveExclude(_ sender: NSMenuItem) {
        guard let bid = sender.representedObject as? String else { return }
        Settings.shared.excludedApps.removeValue(forKey: bid)
        log("excluded app removed: \(bid)")
        refreshMenu()
    }

    @objc private func menuQuit() { NSApp.terminate(nil) }
}

// MARK: - 图标资源（36px 黄油滴 PNG，base64 内嵌，不依赖外部文件）

let menubarIconB64 = "iVBORw0KGgoAAAANSUhEUgAAACgAAAAoCAYAAACM/rhtAAACnklEQVR42u2Yz0tUURTHHwxjP2QSJNHUmJVrqW0h6tIEFX/txU3/QO1cqe3buDOQXAiCtHIQXEhK7ULGheJChAgsiRo1pJnp9b3wvfHlMZXz3p15b+GBD8zce865583ce849z/OuJTnSBmZIWxIDNIGVyEzSgkuBVeCTVY4lRlpBXgLMcywx8gRcSIAXHEuE3AQrEpxlhXOxywD4zqB+Ep9jA0lILVvyq70j9vtWnCknDV6AIoM5B5PknGNF6qTjCHACfGUgv8AiuEUWOeZTZ6LewT0E+/JXfgBdMt/FMTu/T5u67bsNWfwzGKygN8g5q7dRj/1o0sZLljOz6CV49peqkeLcJXVLtK1p6pmSA1AGr0DmH/oZ6pTlIE3VKrhucCh/2Q7IXsEuS11rd0hfTuU2WJZFPoG+Kuz7aGPtl+nTmQyDM6kWz6u8raRoY6vMGX06kUawHqgOLSH8tASqzjp9R5Ye8I1Of4DxCL7G6cOnzx4XAc7KU78HzRF8NdOH9TfrIu9pUp5z8MBzgeQdKS+afbMnhX/EQYAjcsHYC7mf/0gHOJYk2+sgwF5J9sdcI7S0gyO5xvc7CLBf2oMjrhFa7oJdqaVjDgIck1q+yzVCyw2Qc3nqAlkhxzUiybw4fAuaIvhqog/rb95ztGcKclCGIvgakgNScLSnvTtgU556G3SG8NNJW+tnk76dyKhcFszd7nWVbw5aaVOWy8Ko65v0gpy+Ejf4o/90bGnq5AK2C7W4WZt+4o38CoYT/jKm1XzAy2mWnyc5dyL6ZfqoWW9isv6S9Bm+lMFT8JGcSjnzpX9Zilo5riKmz3jKN1jFCu9k/ArB52mTqWdvfB9MgzVwAL4wdRT4+YBz09SNTRrAPTZCj0k3xxq8a4lZfgPd1Prvnd1V7gAAAABJRU5ErkJggg=="

// MARK: - 启动

let app = NSApplication.shared
let controller = AppController()
app.delegate = controller
app.run()
