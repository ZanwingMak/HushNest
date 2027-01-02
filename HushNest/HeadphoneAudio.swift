import AVFoundation

enum AudioInterruption {
    case began
    case ended(shouldResume: Bool)
}

@MainActor
protocol RestAudio: AnyObject {
    var isHeadphoneConnected: Bool { get }
    var routeName: String { get }
    var onSafetyStop: ((String, Bool) -> Void)? { get set }
    var onRouteUpdate: (() -> Void)? { get set }
    var onInterruption: ((AudioInterruption) -> Void)? { get set }
    /// 无声激活会话并刷新系统路由。
    func refreshConnection() throws
    /// 用户确认后短暂启动零音量媒体，尝试请求系统切换耳机。
    func beginConnectionAttempt() throws
    /// 实际路由确认后在耳机内播放低音量提示。
    func playConnectionConfirmation() throws
    /// 在验证耳机路由后开始助眠音及按设备时钟预约的提醒。
    func start(preferences: Preferences, remaining: TimeInterval) throws
    /// 在耳机内短暂试听指定音轨，不创建计时会话。
    func preview(name: String, volume: Float) throws
    /// 即时修改试听播放器音量，不重启或重置进度。
    func updatePreviewVolume(_ volume: Float)
    /// 立即停止两条音轨并释放音频会话。
    func stop()
}

enum AudioFailure: LocalizedError {
    case noSpeaker, noHeadphones, missingResource, playbackFailed, customMissing
    var errorDescription: String? {
        switch self {
        case .noSpeaker: L("请先在系统中选择扬声器。")
        case .customMissing: L("自定义音轨无法读取，请重新导入或选择内置声音。")
        #if os(macOS)
        case .noHeadphones: L("请先在系统设置中选择耳机，再在耳憩中确认输出。")
        #else
        case .noHeadphones: L("请先连接有线耳机或蓝牙耳机。手机扬声器不会用于提醒。")
        #endif
        case .missingResource: L("声音资源无法读取，请重新安装应用。")
        case .playbackFailed: L("音频会话未能启动，请检查耳机连接后重试。")
        }
    }
}

@MainActor
final class HeadphoneAudio: NSObject, RestAudio {
    #if os(macOS)
    let output = MacOutput()
    private var selectedDevice: MacOutput.Device?
    private var activity: NSObjectProtocol?
    #else
    private let session = AVAudioSession.sharedInstance()
    #endif
    private(set) var speaker = false
    var outputReady: Bool {
        #if os(macOS)
        guard let device = allowedDevice else { return false }
        return selectedDevice == nil || selectedDevice == device
        #else
        let outputs = session.currentRoute.outputs
        if let selectedUID, outputs.first?.uid != selectedUID { return false }
        if speaker { return outputs.count == 1 && outputs.first?.portType == .builtInSpeaker }
        return isHeadphoneConnected
        #endif
    }

    /// 切换输出前销毁全部预约及试听，不能把原播放移交给另一种设备。
    func selectOutput(speaker: Bool) {
        stop()
        self.speaker = speaker
        #if os(iOS)
        confirmedUID = nil
        #else
        output.confirm(nil)
        #endif
    }

    private var ambience: AVAudioPlayer?
    private var alarm: AVAudioPlayer?
    private var observers: [NSObjectProtocol] = []
    private var active = false
    private var connecting = false
    private var interrupted = false
    var onSafetyStop: ((String, Bool) -> Void)?
    var onRouteUpdate: (() -> Void)?
    var onInterruption: ((AudioInterruption) -> Void)?

    #if os(macOS)
    private var allowedDevice: MacOutput.Device? { speaker ? output.device(speaker: true) : output.verified }
    var isHeadphoneConnected: Bool { !speaker && outputReady }
    var routeName: String { output.current?.name ?? L("尚未连接耳机") }

    /// 监听实际输出，断开时先停止再通知计时器。
    override init() {
        super.init()
        observeMacRoute()
    }

    /// 换设备后撤销之前的确认，并重新注册新设备的插孔监听。
    private func observeMacRoute() {
        output.observe { [weak self] in
            guard let self else { return }
            if output.current != output.confirmed { output.confirm(nil) }
            routeChanged()
            observeMacRoute()
        }
    }
    #else
    private var selectedUID: String?
    private var confirmedUID: String?
    var pendingBluetooth: AVAudioSessionPortDescription? {
        let outputs = session.currentRoute.outputs
        guard !speaker, outputs.count == 1, let port = outputs.first, port.portType != .headphones,
              Self.allOutputsArePrivate([port.portType]), !port.uid.isEmpty, port.uid != confirmedUID else { return nil }
        return port
    }

    /// 蓝牙协议也用于音箱，授权只对当前连接的设备有效。
    func confirmBluetooth(_ uid: String) {
        if pendingBluetooth?.uid == uid { confirmedUID = uid }
    }

    var isHeadphoneConnected: Bool {
        let outputs = session.currentRoute.outputs
        guard !speaker, outputs.count == 1, let port = outputs.first, !port.uid.isEmpty else { return false }
        return Self.allOutputsArePrivate([port.portType]) && (port.portType == .headphones || port.uid == confirmedUID)
    }
    var routeName: String { isHeadphoneConnected ? session.currentRoute.outputs.map(\.portName).joined(separator: "、") : L("尚未连接耳机") }

    /// 只接受明确的耳机输出，并拒绝任何包含扬声器、车载或 AirPlay 的混合路由。
    static func allOutputsArePrivate(_ outputs: [AVAudioSession.Port]) -> Bool {
        !outputs.isEmpty && outputs.allSatisfy { [.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP].contains($0) }
    }

    /// 注册路由、中断与媒体服务重置监听，禁止自动恢复到手机扬声器。
    override init() {
        super.init()
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self else { return }
                let removed = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
                if removed || self.session.currentRoute.outputs.first?.uid != self.confirmedUID { self.confirmedUID = nil }
                if removed && self.active { self.safetyStop(L("输出已变化，声音已停止。"), disconnected: !self.speaker) }
                self.routeChanged()
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated { self?.handleInterruption(note) }
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.confirmedUID = nil
                self?.stop()
                self?.onSafetyStop?(L("系统音频服务已重置，请重新连接耳机并继续。"), false)
            }
        })

    }

    /// 中断时只释放音轨，不主动停用已被系统中断的会话，保留结束通知的恢复机会。
    func handleInterruption(_ note: Notification) {
        guard let value = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: value) else { return }
        switch type {
        case .began:
            guard active || connecting || interrupted else { return }
            if note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt == AVAudioSession.InterruptionReason.routeDisconnected.rawValue {
                safetyStop(L("输出已变化，声音已停止。"), disconnected: !speaker)
                return
            }
            interrupted = true
            releasePlayers()
            onInterruption?(.began)
        case .ended:
            guard interrupted else { return }
            interrupted = false
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            onInterruption?(.ended(shouldResume: options.contains(.shouldResume)))
        @unknown default: break
        }
    }

    #endif

    /// 准备音轨和预约提醒时重复验证当前模式及实际输出。
    func start(preferences: Preferences, remaining: TimeInterval) throws {
        stop()
        do {
            try activateOutput()
            let sleepPlayer = preferences.sleepSound == .none ? nil : try player(named: preferences.sleepSound == .custom ? "custom-sleep.\(preferences.customSleepID?.uuidString ?? "")" : preferences.sleepSound.rawValue)
            let alarmPlayer = try prepareAlarm(preferences: preferences)
            sleepPlayer?.numberOfLoops = -1
            sleepPlayer?.volume = preferences.sleepVolume
            ambience = sleepPlayer
            alarm = alarmPlayer
            active = true
            #if os(macOS)
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "HushNest timer")
            #endif
            guard outputReady else { throw speaker ? AudioFailure.noSpeaker : AudioFailure.noHeadphones }
            if remaining > 0 {
                guard (sleepPlayer?.play() ?? true), outputReady, alarmPlayer.play(atTime: alarmPlayer.deviceCurrentTime + remaining) else { throw AudioFailure.playbackFailed }
            } else {
                guard alarmPlayer.play() else { throw AudioFailure.playbackFailed }
            }
        } catch {
            stop()
            throw error
        }
    }

    /// 准备真实铃声播放器但不播放，持续提醒对内置及自定义音轨都使用无限循环。
    func prepareAlarm(preferences: Preferences) throws -> AVAudioPlayer {
        let name = preferences.alarmSound == .custom ? "custom-alarm.\(preferences.customAlarmID?.uuidString ?? "")" : preferences.alarmSound.rawValue
        let player = try player(named: name)
        player.numberOfLoops = preferences.repeatAlarm ? -1 : 2
        player.volume = preferences.alarmVolume
        alarm = player
        return player
    }

    /// 试听与计时遵守同一输出限制，任何启动错误均停止音频。
    func preview(name: String, volume: Float) throws {
        stop()
        do {
            try activateOutput()
            let preview = try preparePreview(name: name, volume: volume)
            active = true
            guard outputReady else { throw speaker ? AudioFailure.noSpeaker : AudioFailure.noHeadphones }
            guard preview.play() else { throw AudioFailure.playbackFailed }
        } catch {
            stop()
            throw error
        }
    }

    /// 准备试听播放器但不播放，用于先加载资源再执行耳机门禁。
    func preparePreview(name: String, volume: Float) throws -> AVAudioPlayer {
        let preview = try player(named: name)
        preview.volume = min(1, max(0.01, volume))
        ambience = preview
        return preview
    }

    /// 调整现有播放器增益，滑动时立即生效且不从头播放。
    func updatePreviewVolume(_ volume: Float) {
        if active && !outputReady { routeChanged(); return }
        ambience?.volume = min(1, max(0.01, volume))
    }

    #if os(macOS)
    /// 在 Mac 上重新检查输出，不主动接管系统音频。
    func refreshConnection() throws { routeChanged() }

    /// Mac 由系统选择设备，不播放用于 iPhone 切换的探测音。
    func beginConnectionAttempt() throws { try refreshConnection() }

    /// 仅认可已确认的当前路由。
    func playConnectionConfirmation() throws { guard outputReady else { throw speaker ? AudioFailure.noSpeaker : AudioFailure.noHeadphones } }

    /// 在创建音轨前固定本轮输出设备。
    private func activateOutput() throws {
        guard let device = allowedDevice else { throw speaker ? AudioFailure.noSpeaker : AudioFailure.noHeadphones }
        selectedDevice = device
    }
    #else
    /// 手动刷新时只激活混音会话，不播放探测音，也不申请麦克风权限。
    func refreshConnection() throws {
        guard !active else { onRouteUpdate?(); return }
        try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try session.setActive(true)
        onRouteUpdate?()
    }

    /// 仅在用户确认后临时申请独占媒体会话，路由未确认前播放器始终为零音量。
    func beginConnectionAttempt() throws {
        stop()
        do {
            connecting = true
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setPrefersInterruptionOnRouteDisconnect(true)
            guard session.prefersInterruptionOnRouteDisconnect else { throw AudioFailure.playbackFailed }
            try session.setActive(true)
            let probe = try player(named: "piano")
            probe.volume = 0
            probe.numberOfLoops = -1
            ambience = probe
            guard probe.play() else { throw AudioFailure.playbackFailed }
        } catch {
            stop()
            throw error
        }
    }

    /// 复用探测播放器，只有真实耳机输出才允许两秒轻柔确认音。
    func playConnectionConfirmation() throws {
        guard connecting, let player = ambience, !speaker, isHeadphoneConnected else { throw AudioFailure.noHeadphones }
        selectedUID = session.currentRoute.outputs.first?.uid
        connecting = false
        active = true
        player.currentTime = 0
        player.numberOfLoops = 0
        guard isHeadphoneConnected else { stop(); throw AudioFailure.noHeadphones }
        player.setVolume(0.12, fadeDuration: 0.4)
    }

    /// 激活后锁定唯一输出，禁止覆盖系统路由或回退到扬声器。
    private func activateOutput() throws {
        try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try session.setPrefersInterruptionOnRouteDisconnect(true)
        guard session.prefersInterruptionOnRouteDisconnect else { throw AudioFailure.playbackFailed }
        try session.setActive(true)
        selectedUID = session.currentRoute.outputs.first?.uid
        guard outputReady else { throw speaker ? AudioFailure.noSpeaker : AudioFailure.noHeadphones }
    }

    #endif

    /// 提醒开始后停止助眠音，避免两条音轨叠加。
    func stopAmbienceIfRinging() { ambience?.stop() }

    /// 在停止后清除预约音轨，不留下可外放的通知声音。
    func stop() {
        interrupted = false
        releasePlayers()
        #if os(macOS)
        selectedDevice = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        #else
        selectedUID = nil
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    /// 清除播放对象及预约，不改变系统会话的激活状态。
    private func releasePlayers() {
        active = false
        connecting = false
        ambience?.volume = 0
        ambience?.stop()
        alarm?.volume = 0
        alarm?.stop()
        ambience = nil
        alarm = nil
    }

    /// 长助眠音优先读取 M4A，原有铃声继续读取 PCM，不改变保存的声音标识。
    nonisolated static func bundledURL(named name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: "m4a") ?? Bundle.main.url(forResource: name, withExtension: "wav")
    }

    /// 从应用内读取实录音景或合成铃声，不需要网络或麦克风权限。
    private func player(named name: String) throws -> AVAudioPlayer {
        let url: URL
        if name.hasPrefix("custom-") {
            let parts = name.split(separator: ".", maxSplits: 1)
            guard parts.count == 2, let id = UUID(uuidString: String(parts[1])) else { throw AudioFailure.customMissing }
            url = MediaLibrary.directory.appendingPathComponent(id.uuidString + (parts[0] == "custom-alarm" ? "-alarm.m4a" : ".m4a"))
            guard FileManager.default.fileExists(atPath: url.path) else { throw AudioFailure.customMissing }
        } else {
            guard let resource = Self.bundledURL(named: name) else { throw AudioFailure.missingResource }
            url = resource
        }
        let player = try AVAudioPlayer(contentsOf: url)
        #if os(macOS)
        guard let device = selectedDevice, device == allowedDevice else { throw speaker ? AudioFailure.noSpeaker : AudioFailure.noHeadphones }
        player.currentDevice = device.uid
        guard player.prepareToPlay(), player.currentDevice == device.uid else { throw AudioFailure.playbackFailed }
        #else
        player.prepareToPlay()
        #endif
        return player
    }

    /// 输出变化时立即关闭非耳机播放，并通知会话层判断重连续响。
    private func routeChanged() {
        if active && !outputReady { safetyStop(L("输出已变化，声音已停止。"), disconnected: !speaker) }
        onRouteUpdate?()
    }

    /// 统一执行安全停止，并通知会话层标记中断。
    private func safetyStop(_ reason: String, disconnected: Bool = false) {
        guard active || connecting || interrupted else { onRouteUpdate?(); return }
        stop()
        onSafetyStop?(reason, disconnected)
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }
}

#if DEBUG
@MainActor
final class PreviewAudio: RestAudio {
    var isHeadphoneConnected = true
    var routeName: String { isHeadphoneConnected ? L("测试耳机（无声模拟）") : L("尚未连接耳机") }
    var onSafetyStop: ((String, Bool) -> Void)?
    var onRouteUpdate: (() -> Void)?
    var onInterruption: ((AudioInterruption) -> Void)?
    var starts = 0
    var previews = 0
    var stops = 0
    var previewVolume: Float = 0
    var failure: Error?
    var connectionAttempts = 0
    var connectionConfirmations = 0
    var lastRemaining: TimeInterval?
    var lastPreferences: Preferences?
    var onStart: (() -> Void)?

    /// 无声替身只刷新可观察连接状态。
    func refreshConnection() throws { onRouteUpdate?() }
    /// 记录主动连接请求，始终保持无声且不模拟虚假成功。
    func beginConnectionAttempt() throws {
        if let failure { throw failure }
        connectionAttempts += 1
    }
    /// 仅在模拟路由真实为耳机时记录确认音请求。
    func playConnectionConfirmation() throws {
        guard isHeadphoneConnected else { throw AudioFailure.noHeadphones }
        connectionConfirmations += 1
    }
    /// 测试替身仅记录启动，不访问任何音频设备。
    func start(preferences: Preferences, remaining: TimeInterval) throws {
        onStart?()
        guard isHeadphoneConnected else { throw AudioFailure.noHeadphones }
        if let failure { throw failure }
        starts += 1
        lastRemaining = remaining
        lastPreferences = preferences
    }
    /// 无声验证试听门禁，不向模拟器或 Mac 输出声音。
    func preview(name: String, volume: Float) throws {
        guard isHeadphoneConnected else { throw AudioFailure.noHeadphones }
        if let failure { throw failure }
        previews += 1
        previewVolume = volume
    }
    /// 记录实时增益，验证 UI 调节确实传递至音频层。
    func updatePreviewVolume(_ volume: Float) { previewVolume = volume }
    /// 记录停止次数以验证断连和暂停的行为。
    func stop() { stops += 1 }
    /// 注入断连事件，验证会话立即阻止播放。
    func disconnect() {
        isHeadphoneConnected = false
        onSafetyStop?(L("耳机已断开，声音已停止。重新连接后请手动继续。"), true)
        onRouteUpdate?()
    }
    /// 注入重连事件，由会话层根据阶段决定是否续响。
    func reconnect() { isHeadphoneConnected = true; onRouteUpdate?() }
    /// 模拟系统开始中断，替身不访问真实音频会话。
    func interrupt() { onInterruption?(.began) }
    /// 模拟系统是否建议恢复，由会话层决定能否重新预约。
    func endInterruption(shouldResume: Bool = true) { onInterruption?(.ended(shouldResume: shouldResume)) }
}
#endif
