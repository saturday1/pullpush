import UIKit
import Capacitor
import ActivityKit
import AVFoundation

@objc(RestTimerPlugin)
public class RestTimerPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "RestTimerPlugin"
    public let jsName = "RestTimer"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "start", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "stop", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "playSound", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "setKeepAwake", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "scheduleSound", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "scheduleSoundSequence", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "cancelScheduledSounds", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "setWorkoutActive", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "pause", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "resume", returnType: CAPPluginReturnPromise),
    ]

    private var autoEndWorkItem: DispatchWorkItem?
    private var scheduledSoundTimers: [DispatchSourceTimer] = []
    private var beepPlayer: AVAudioPlayer?
    private var goPlayer: AVAudioPlayer?
    private var restPlayer: AVAudioPlayer?
    private var restEndPlayer: AVAudioPlayer?
    private var numberPlayers: [String: AVAudioPlayer] = [:]
    private var keepAlivePlayer: AVAudioPlayer?
    private var keepAliveWanted = false   // a workout is running: keep-alive must be playing
    /// Every sound and every audio-session change runs here, never on main. Scheduled sounds
    /// used to sit behind WKWebView layout on the main queue, which is what made "3, 2, 1"
    /// drift against the visual countdown. Serial, so a session change always lands before
    /// the sound it was scheduled for. All player properties belong to this queue.
    private let audioQueue = DispatchQueue(label: "com.pullpush.resttimer.audio", qos: .userInteractive)
    private var duckActive = false        // other audio is turned down — audioQueue only
    private var duckSafetyTimer: DispatchSourceTimer?
    private var duckRetryTimer: DispatchSourceTimer?   // holds the un-duck until GO is heard

    override public func load() {
        print("🟡 RestTimerPlugin loaded!")
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance()
        )
        // Plugging in headphones changes the output latency by 100 ms or more, which makes
        // every already-scheduled sound wrong. JS owns the anchor, so JS re-schedules.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRouteChange),
            name: AVAudioSession.routeChangeNotification,
            object: nil
        )
        // Belt and braces for a duck that is still on when the app goes away. It is not the
        // main protection: a swipe-kill suspends first and terminates without this notification.
        // What actually restores the volume then is process death — `.duckOthers` only holds
        // while our session is alive — and, on the next launch, load() configuring a plain
        // mixing session. This just covers the cases where the notification does arrive.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTermination),
            name: UIApplication.willTerminateNotification,
            object: nil
        )
        if #available(iOS 16.2, *) {
            enqueueActivityOp {
                for activity in Activity<RestTimerAttributes>.activities {
                    let state = activity.content.state
                    if !state.isPaused && state.endTime.addingTimeInterval(5) < Date() {
                        await activity.end(nil, dismissalPolicy: .immediate)
                    }
                }
            }
        }

        // The category must be set before any player prepares itself: prepareToPlay()
        // acquires the audio hardware, and under the default .soloAmbient category that
        // alone interrupts whatever the user is listening to. Off the main thread because
        // setCategory can take a few hundred ms; players are preloaded once it is in place.
        audioQueue.async { [weak self] in
            guard self?.configureSession(ducked: false) == true else { return }  // ensure* retries later
            self?.preloadAllPlayers()
        }
    }

    /// Create all players (file I/O + prepareToPlay) without activating audio session.
    /// Called at load time so players are ready before first use. audioQueue only —
    /// together with the ensure* fallbacks and playByName, that keeps every player
    /// property on a single queue.
    private func preloadAllPlayers() {
        func make(_ resource: String, _ ext: String = "mp3") -> AVAudioPlayer? {
            guard let url = Bundle.main.url(forResource: resource, withExtension: ext) else { return nil }
            let p = try? AVAudioPlayer(contentsOf: url)
            p?.prepareToPlay()
            return p
        }
        if beepPlayer == nil    { beepPlayer    = make("beep") }
        if goPlayer == nil      { goPlayer      = make("go") }
        if restPlayer == nil    { restPlayer    = make("rest") }
        if restEndPlayer == nil { restEndPlayer = make("rest_end") }
        for name in ["one", "two", "three", "four", "five"] {
            if numberPlayers[name] == nil { numberPlayers[name] = make(name) }
        }
    }

    private func ensureBeepPlayer() {
        if beepPlayer != nil { return }
        if let beepURL = Bundle.main.url(forResource: "beep", withExtension: "mp3") {
            beepPlayer = try? AVAudioPlayer(contentsOf: beepURL)
            configureSession()
            beepPlayer?.prepareToPlay()
        } else {
            print("🔴 beep.mp3 not found in bundle")
        }
    }

    private func ensureGoPlayer() {
        if goPlayer != nil { return }
        if let goURL = Bundle.main.url(forResource: "go", withExtension: "mp3") {
            goPlayer = try? AVAudioPlayer(contentsOf: goURL)
            configureSession()
            goPlayer?.prepareToPlay()
        } else {
            print("🔴 go.mp3 not found in bundle")
        }
    }

    private func ensureRestPlayer() {
        if restPlayer != nil { return }
        if let url = Bundle.main.url(forResource: "rest", withExtension: "mp3") {
            restPlayer = try? AVAudioPlayer(contentsOf: url)
            configureSession()
            restPlayer?.prepareToPlay()
        } else {
            print("🔴 rest.mp3 not found in bundle")
        }
    }

    private func ensureRestEndPlayer() {
        if restEndPlayer != nil { return }
        if let url = Bundle.main.url(forResource: "rest_end", withExtension: "mp3") {
            restEndPlayer = try? AVAudioPlayer(contentsOf: url)
            configureSession()
            restEndPlayer?.prepareToPlay()
        } else {
            print("🔴 rest_end.mp3 not found in bundle")
        }
    }

    private func ensureNumberPlayer(_ name: String) {
        if numberPlayers[name] != nil { return }
        if let url = Bundle.main.url(forResource: name, withExtension: "mp3") {
            let p = try? AVAudioPlayer(contentsOf: url)
            configureSession()
            p?.prepareToPlay()
            numberPlayers[name] = p
        } else {
            print("🔴 \(name).mp3 not found in bundle")
        }
    }

    /// A phone call (or any interruption) stops the silent keep-alive loop. Without it iOS
    /// suspends the app, the JS clock freezes and scheduled sounds fire late — so restart it
    /// as soon as the interruption ends. Nothing here ducks or resumes other audio.
    @objc private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
        // Posted on an arbitrary queue — read keep-alive state on main, where it is written
        // (setWorkoutActive hops to main before touching it).
        // .shouldResume is deliberately ignored: it is about being polite with the user's own
        // media, while this is silent infrastructure the workout clock depends on.
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.keepAliveWanted, self.keepAlivePlayer?.isPlaying != true else { return }
            self.audioQueue.async { [weak self] in
                guard self?.configureSession() == true else { return }
                try? AVAudioSession.sharedInstance().setActive(true, options: [])
                DispatchQueue.main.async { self?.keepAlivePlayer?.play() }
            }
        }
    }

    /// Configure the audio session. Our sounds always MIX with whatever else is playing;
    /// the only time other audio is turned down is the short `duckActive` window around the
    /// end of a countdown (see setDucked). We never use `.notifyOthersOnDeactivation`, so
    /// nothing ever bumps another app's volume back up.
    /// Idempotent and cheap once the category is in place — safe to call before every sound.
    /// `ducked` nil means "keep whatever the session already has". The session is the source
    /// of truth rather than `duckActive`, because this is called from the bridge queue, from
    /// main and from a background queue, while the flag is only ever written on main.
    @discardableResult
    private func configureSession(ducked: Bool? = nil) -> Bool {
        let session = AVAudioSession.sharedInstance()
        let duck = ducked ?? session.categoryOptions.contains(.duckOthers)
        let options: AVAudioSession.CategoryOptions = duck ? [.duckOthers, .mixWithOthers] : [.mixWithOthers]
        // mode is part of the test: .voiceChat/.spokenAudio would route to the earpiece
        if session.category == .playback && session.mode == .default && session.categoryOptions == options {
            return true
        }
        do {
            // .playback so scheduled sounds still play with the ring switch silenced and
            // while the screen is locked.
            try session.setCategory(.playback, mode: .default, options: options)
            return true
        } catch {
            // Happens e.g. during a phone call. Never fall through to prepareToPlay():
            // acquiring the audio hardware under the default .soloAmbient category is
            // exactly what interrupts the user's music.
            print("🔴 Audio session configuration failed: \(error)")
            return false
        }
    }

    /// One-shot timer on the audio queue with an explicit 2 ms leeway. `asyncAfter` lets the
    /// system coalesce by up to ~10% of the delay, which on a 9-second countdown offset is
    /// most of a second — the late numbers drifting away from the digits on screen.
    @discardableResult
    private func scheduleOnAudioQueue(afterMs: Double, _ handler: @escaping () -> Void) -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: audioQueue)
        timer.schedule(deadline: .now() + .milliseconds(Int(afterMs.rounded())), leeway: .milliseconds(2))
        timer.setEventHandler(handler: handler)
        timer.resume()
        return timer
    }

    /// How far ahead of the wanted moment a sound has to start playing to be HEARD then.
    /// Over the built-in speaker this is a few ms; over Bluetooth or AirPods it is 120–200 ms,
    /// which is exactly the "the voice lags the number" the user hears.
    private func outputLatencyMs() -> Double {
        let session = AVAudioSession.sharedInstance()
        // AirPlay (Apple TV, HomePod) reports 1–2 seconds. Compensating for that would fire
        // the whole countdown seconds early, which is worse than the lag it corrects.
        return min(max((session.outputLatency + session.ioBufferDuration) * 1000, 0), 300)
    }

    /// Turn other audio down, or back up. audioQueue only — it owns the duck state.
    /// The window is deliberately tiny (the last seconds of a countdown, through "GO"), and
    /// every exit path leads back here: the scheduled `unduck`, `stop`, `pause`, the end of
    /// the workout, app termination — plus a safety timer, so a duck can never get stuck.
    private func setDucked(_ ducked: Bool) {
        duckSafetyTimer?.cancel()
        duckSafetyTimer = nil
        duckRetryTimer?.cancel()
        duckRetryTimer = nil
        if ducked {
            // Independent of JS: if nothing un-ducks us in time, un-duck anyway
            duckSafetyTimer = scheduleOnAudioQueue(afterMs: 8000) { [weak self] in
                print("🟡 Duck safety timeout — restoring other audio")
                self?.setDucked(false)
            }
        }
        duckActive = ducked
        // Applied inline: we are already on the serial audio queue, so the duck scheduled
        // 400 ms before "three" is in place before "three" is allowed to run.
        configureSession(ducked: ducked)
    }

    /// For callers on any other queue (stop, pause, end of workout, the JS hardening path).
    private func setDuckedAsync(_ ducked: Bool) {
        audioQueue.async { [weak self] in self?.setDucked(ducked) }
    }

    /// True while one of our own workout sounds is audible (the silent keep-alive loop
    /// does not count) — used to hold the duck until "GO" has finished speaking.
    private func isAnySoundPlaying() -> Bool {
        if beepPlayer?.isPlaying == true || goPlayer?.isPlaying == true { return true }
        if restPlayer?.isPlaying == true || restEndPlayer?.isPlaying == true { return true }
        return numberPlayers.values.contains { $0.isPlaying }
    }

    /// The audio route changed (headphones in or out, Bluetooth connected). Sounds already
    /// pending on the audio queue were scheduled against the old output latency; JS re-schedules
    /// them from the plan anchor, which is the only place that knows the timeline.
    @objc private func handleRouteChange(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
        switch reason {
        case .newDeviceAvailable, .oldDeviceUnavailable, .override, .routeConfigurationChange:
            // notifyListeners reads Capacitor's listener dictionary, which belongs to main;
            // this notification can arrive on any queue.
            DispatchQueue.main.async { [weak self] in self?.notifyListeners("routeChanged", data: nil) }
        default:
            // .categoryChange fires for our own duck/un-duck. Re-scheduling every sound in
            // the 400 ms run-up to "three" is the last thing we want.
            return
        }
    }

    /// The app is being killed: make sure other audio is not left turned down. Runs on main
    /// and deliberately reads no state — setting a mixing category is idempotent, and there
    /// is no time to hop onto the audio queue.
    @objc private func handleTermination() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
    }

    /// Play a sound by name — used by both playSound and scheduleSound
    private func playByName(_ name: String) {
        // "duck"/"unduck" are scheduled like sounds so they ride the same JS anchor and keep
        // working with the screen locked — they just change the session instead of playing.
        if name == "duck" { setDucked(true); return }
        if name == "unduck" {
            // Hold the duck until our own voice has finished, otherwise "GO" ends up
            // competing with the music it was turned down for.
            if isAnySoundPlaying() {
                // Kept in a property: a DispatchSourceTimer nobody holds a reference to is
                // released by ARC and never fires. Not in scheduledSoundTimers — that array
                // belongs to the bridge queue and this timer is made here, on the audio queue.
                duckRetryTimer?.cancel()
                duckRetryTimer = scheduleOnAudioQueue(afterMs: 200) { [weak self] in self?.playByName("unduck") }
                return
            }
            // The player is finished, but over Bluetooth the last word is still travelling to
            // the ear. Give it the same head start the sounds themselves were given.
            let tail = outputLatencyMs()
            if tail > 5 {
                duckRetryTimer?.cancel()
                duckRetryTimer = scheduleOnAudioQueue(afterMs: tail) { [weak self] in self?.setDucked(false) }
                return
            }
            setDucked(false)
            return
        }
        configureSession()
        switch name {
        case "tick":
            ensureBeepPlayer()
            beepPlayer?.currentTime = 0
            beepPlayer?.play()
        case "go":
            ensureGoPlayer()
            goPlayer?.currentTime = 0
            goPlayer?.play()
        case "rest":
            ensureRestPlayer()
            restPlayer?.currentTime = 0
            restPlayer?.play()
        case "rest_end":
            ensureRestEndPlayer()
            restEndPlayer?.currentTime = 0
            restEndPlayer?.play()
        case "one", "two", "three", "four", "five":
            ensureNumberPlayer(name)
            numberPlayers[name]?.currentTime = 0
            numberPlayers[name]?.play()
        default:
            break
        }
    }

    @objc func playSound(_ call: CAPPluginCall) {
        let name = call.getString("name") ?? ""
        audioQueue.async { [weak self] in self?.playByName(name) }
        call.resolve()
    }

    @objc func scheduleSound(_ call: CAPPluginCall) {
        let name = call.getString("name") ?? ""
        let delayMs = call.getInt("delayMs") ?? 0
        scheduledSoundTimers.append(scheduleOnAudioQueue(afterMs: Double(delayMs)) { [weak self] in
            self?.playByName(name)
        })
        call.resolve()
    }

    /// Schedule an entire sequence in ONE bridge call, with a JS reference time
    /// so bridge latency doesn't drift sounds against the JS clock.
    /// items: [{ name: string, delayMs: number }]
    /// startTime: JS Date.now() at plan start — native computes absolute deadlines from it
    @objc func scheduleSoundSequence(_ call: CAPPluginCall) {
        guard let items = call.getArray("items") as? [[String: Any]] else {
            call.resolve()
            return
        }
        let nowMs = Date().timeIntervalSince1970 * 1000
        let startTimeMs = call.getDouble("startTime") ?? nowMs
        // Read together, with nothing in between: one wall-clock instant and the matching
        // monotonic instant that every deadline below is measured from.
        let latencyMs = outputLatencyMs()
        print("⏱️ scheduleSoundSequence lag: \(Int(nowMs - startTimeMs))ms, output latency: \(Int(latencyMs))ms")

        // No warm-up delay: the session is configured once at launch and never changes,
        // so every sound fires exactly at its offset from the JS anchor.
        audioQueue.async { [weak self] in self?.configureSession() }

        // Re-scheduling with no duck window in the list means the window is behind us (the
        // app was asleep past its end and the overdue un-duck was just cancelled). Don't wait
        // for the safety timer to give the volume back.
        if !items.contains(where: { ($0["name"] as? String) == "duck" }) {
            audioQueue.async { [weak self] in
                guard let self = self else { return }
                // Unless we are mid tail-wait: "GO" has left the player but is still on its
                // way to the ear, and duckRetryTimer is about to restore the volume anyway.
                guard self.duckRetryTimer == nil else { return }
                self.setDucked(false)
            }
        }

        for item in items {
            guard let name = item["name"] as? String else { continue }
            // NSNumber: JS may send a Double (fractional sec_per_rep) — `as? Int` would yield nil → 0 → sound at plan start
            let delayMs = (item["delayMs"] as? NSNumber).map { Int($0.doubleValue.rounded()) } ?? 0
            let targetMs = startTimeMs + Double(delayMs)
            // Start playing early by the output latency so the sound is HEARD at targetMs,
            // which is the instant the visual countdown changes to that number.
            let fireInMs = max(0, targetMs - nowMs - latencyMs)
            let scheduledAt = nowMs
            scheduledSoundTimers.append(scheduleOnAudioQueue(afterMs: fireInMs) { [weak self] in
                let firedAt = Date().timeIntervalSince1970 * 1000
                let drift = Int(firedAt - scheduledAt - fireInMs)
                if drift > 20 { print("⏱️ '\(name)' fired \(drift)ms late (fireInMs=\(Int(fireInMs)))") }
                self?.playByName(name)
            })
        }
        call.resolve()
    }

    /// Note: this does NOT un-duck. It is called both to tear a set down and to re-schedule
    /// the same plan (resync/resume), and the pending `unduck` item is re-added right after.
    /// The paths that really end a set — stop, pause, stopKeepAlive — un-duck explicitly.
    @objc func cancelScheduledSounds(_ call: CAPPluginCall) {
        for w in scheduledSoundTimers { w.cancel() }
        scheduledSoundTimers.removeAll()
        call.resolve()
    }

    /// Start a silent looping player so iOS keeps the app running between sets (scheduled
    /// sounds and the JS clock depend on it). The session mixes with other audio, so starting
    /// it neither lowers nor interrupts whatever the user is listening to. Main thread only.
    private func startKeepAlive(completion: (() -> Void)? = nil) {
        keepAliveWanted = true
        if keepAlivePlayer?.isPlaying == true {
            completion?()
            return
        }
        if keepAlivePlayer == nil, let url = Bundle.main.url(forResource: "silent", withExtension: "wav") {
            keepAlivePlayer = try? AVAudioPlayer(contentsOf: url)
            keepAlivePlayer?.numberOfLoops = -1
            keepAlivePlayer?.volume = 0.001
        }
        let player = keepAlivePlayer
        audioQueue.async { [weak self] in
            // configureSession, not a hardcoded category: it preserves an active duck and
            // keeps the session owned by one queue.
            self?.configureSession()
            do {
                try AVAudioSession.sharedInstance().setActive(true, options: [])
            } catch {
                print("🔴 Keep-alive session setup failed: \(error)")
            }
            DispatchQueue.main.async { [weak self] in
                // The workout may have ended while the session was being set up
                guard self?.keepAliveWanted == true else { completion?(); return }
                player?.play()
                completion?()
            }
        }
    }

    /// Main thread only (see setWorkoutActive).
    private func stopKeepAlive() {
        keepAliveWanted = false
        setDuckedAsync(false)
        keepAlivePlayer?.stop()
        // On the audio queue, so it lands after the un-duck queued just above. Sounds still
        // pending are timers that have not fired yet, so they are not ordered against this —
        // every real teardown path cancels them via RestTimer.stop() first.
        audioQueue.async {
            do {
                // Plain setActive(false): no .notifyOthersOnDeactivation, which is what used
                // to make other apps jump their volume back up when a workout ended. We were
                // only ever mixing, so leaving the session changes nothing for them. The
                // category is left as-is so the next set need not reconfigure anything.
                try AVAudioSession.sharedInstance().setActive(false, options: [])
            } catch {
                print("🔴 Keep-alive teardown failed: \(error)")
            }
        }
    }

    /// JS calls this when workoutId is set/cleared. Keeps silent audio running
    /// for the entire workout duration so iOS doesn't kill the app between sets.
    /// When active=true, resolves only after the audio session is ready so that
    /// JS can await this before scheduling sounds (guarantees session is warm).
    /// Hops to main: Capacitor calls plugin methods on the bridge queue, and all
    /// keep-alive state is confined to main so the interruption observer can read it.
    @objc func setWorkoutActive(_ call: CAPPluginCall) {
        let active = call.getBool("active") ?? false
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { call.resolve(); return }
            if active {
                self.startKeepAlive { call.resolve() }
            } else {
                self.stopKeepAlive()
                call.resolve()
            }
        }
    }

    @objc func setKeepAwake(_ call: CAPPluginCall) {
        let keep = call.getBool("keep") ?? false
        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = keep
        }
        call.resolve()
    }

    // MARK: - Live Activity
    //
    // Every Live Activity mutation goes through `enqueueActivityOp` so that operations are
    // applied strictly in the order JS issued them. Activity.request takes 0.5–2 s, so
    // without this a pause()/stop() sent right after start() would find no activity yet
    // and the new one would keep counting down on the lock screen, out of sync with the app.

    private var activityChain: Task<Void, Never>?

    private func enqueueActivityOp(_ op: @escaping () async -> Void) {
        DispatchQueue.main.async {
            let previous = self.activityChain
            self.activityChain = Task {
                await previous?.value
                await op()
            }
        }
    }

    /// Ends every running (non-paused) Live Activity five seconds after `endTime`.
    /// The grace period lets an autoplay start() update the activity in place before it is
    /// removed — with the screen locked WebKit aligns timers to 1 s, so the 300 ms autoplay
    /// delay plus the audio-session await can land ~2–3 s after endTime. Passing nil only cancels the pending auto-end (used
    /// while paused / on stop). Must be called on the main thread.
    private func scheduleAutoEnd(at endTime: Date?) {
        autoEndWorkItem?.cancel()
        autoEndWorkItem = nil
        guard let endTime = endTime else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.enqueueActivityOp {
                if #available(iOS 16.2, *) {
                    for a in Activity<RestTimerAttributes>.activities where !a.content.state.isPaused {
                        await a.end(nil, dismissalPolicy: .immediate)
                    }
                }
            }
        }
        autoEndWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, endTime.timeIntervalSinceNow) + 5.0, execute: work)
    }

    /// Start (or replace) the Live Activity.
    /// - seconds: total plan length (progress bar = endTime - seconds ... endTime)
    /// - endTime: absolute JS timestamp (ms) of the plan end — same anchor as the in-app timer
    /// - paused / pausedSecondsRemaining: create it already frozen (cold restart while paused)
    @objc func start(_ call: CAPPluginCall) {
        print("🟢 RestTimerPlugin.start() called")
        // getDouble: a fractional sec_per_rep makes JS send e.g. 117.5, which getInt would reject
        let seconds = Int((call.getDouble("seconds") ?? 90).rounded())
        let label = call.getString("label") ?? "PULLPUSH"
        let endTimeMs = call.getValue("endTime") as? Double
        let endTime: Date = endTimeMs.map { Date(timeIntervalSince1970: $0 / 1000.0) }
            ?? Date().addingTimeInterval(TimeInterval(seconds))
        let paused = call.getBool("paused") ?? false
        let pausedRemaining = call.getDouble("pausedSecondsRemaining") ?? max(0, endTime.timeIntervalSinceNow)

        // Resolve immediately so JS-side await unblocks before Live Activity creation
        // (Activity.request takes 0.5–2 s; blocking the bridge delays scheduleSoundSequence
        // and makes all early countdown sounds collapse to fireInMs=0).
        call.resolve()
        DispatchQueue.main.async { self.scheduleAutoEnd(at: paused ? nil : endTime) }

        guard #available(iOS 16.2, *) else { return }
        enqueueActivityOp {
            let state = RestTimerAttributes.ContentState(
                endTime: endTime,
                isPaused: paused,
                pausedSecondsRemaining: paused ? pausedRemaining : 0,
                totalSeconds: seconds,
                label: label
            )
            // No staleDate: the widget computes "done" from endTime itself, and a staleDate
            // would flip the activity to .stale right at set end — exactly when autoplay
            // wants to update it in place for the next set.
            let content = ActivityContent(state: state, staleDate: nil)

            // Prefer updating the activity that is already on the lock screen: no flicker
            // between sets, and — unlike Activity.request — allowed while the app is in the
            // background (autoplay with the screen locked, restore after a cold start).
            let live = Activity<RestTimerAttributes>.activities.filter {
                $0.activityState != .ended && $0.activityState != .dismissed
            }
            if let current = live.first {
                await current.update(content)
                for extra in live.dropFirst() { await extra.end(nil, dismissalPolicy: .immediate) }
                print("🟢 Live Activity updated in place: \(current.id) paused=\(paused)")
                return
            }
            for stale in Activity<RestTimerAttributes>.activities {
                await stale.end(nil, dismissalPolicy: .immediate)
            }
            do {
                let activity = try Activity.request(attributes: RestTimerAttributes(), content: content, pushType: nil)
                print("🟢 Live Activity started: \(activity.id) paused=\(paused)")
            } catch {
                print("🔴 Live Activity failed: \(error)")
            }
        }
    }

    @objc func stop(_ call: CAPPluginCall) {
        for w in scheduledSoundTimers { w.cancel() }
        scheduledSoundTimers.removeAll()
        setDuckedAsync(false)
        DispatchQueue.main.async { self.scheduleAutoEnd(at: nil) }
        call.resolve()
        guard #available(iOS 16.2, *) else { return }
        enqueueActivityOp {
            for activity in Activity<RestTimerAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    /// Freeze the Live Activity. JS passes the exact total seconds remaining it froze at,
    /// so the lock screen shows precisely the value the app resumes from.
    @objc func pause(_ call: CAPPluginCall) {
        let jsRemaining = call.getDouble("secondsRemaining")
        setDuckedAsync(false)
        DispatchQueue.main.async { self.scheduleAutoEnd(at: nil) }
        guard #available(iOS 16.2, *) else { call.resolve(); return }
        enqueueActivityOp {
            for activity in Activity<RestTimerAttributes>.activities {
                let state = activity.content.state
                if state.isPaused { continue }
                let remaining = max(0, jsRemaining ?? state.endTime.timeIntervalSinceNow)
                let newState = RestTimerAttributes.ContentState(
                    endTime: state.endTime,
                    isPaused: true,
                    pausedSecondsRemaining: remaining,
                    totalSeconds: state.totalSeconds,
                    label: state.label
                )
                await activity.update(.init(state: newState, staleDate: nil))
            }
            call.resolve()
        }
    }

    /// Un-freeze with a new absolute end time (JS re-anchors the plan on resume).
    @objc func resume(_ call: CAPPluginCall) {
        let secondsRemaining = call.getDouble("seconds") ?? 0
        let endTimeMs = call.getValue("endTime") as? Double
        let endTime: Date = endTimeMs.map { Date(timeIntervalSince1970: $0 / 1000.0) }
            ?? Date().addingTimeInterval(secondsRemaining)
        DispatchQueue.main.async { self.scheduleAutoEnd(at: endTime) }
        guard #available(iOS 16.2, *) else { call.resolve(); return }
        enqueueActivityOp {
            for activity in Activity<RestTimerAttributes>.activities {
                let state = activity.content.state
                let newState = RestTimerAttributes.ContentState(
                    endTime: endTime,
                    isPaused: false,
                    pausedSecondsRemaining: 0,
                    totalSeconds: state.totalSeconds,
                    label: state.label
                )
                await activity.update(.init(state: newState, staleDate: nil))
            }
            call.resolve()
        }
    }

}
