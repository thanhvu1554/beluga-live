import SwiftUI
import UIKit
import BelugaCore

enum MockScene: String, CaseIterable {
    // Live mode (camera, pill, board).
    case idle, listening, thinking, tool, lesson, ask, done, offline, review, longcaption
    // Chat mode and the v2 screens.
    case home, chat, chatfiles, drawer, sessions, settings, progress
    case folder, knowledge, ingest, folderreview, exams, models, usage, exampdf, replay, voices
    // Design pass: the computer page of Settings, and the composer with a long draft (Send instead of Live).
    case connection, typing
    // Call mode: speaking with a step on the stage, listening while a question waits, camera without multitasking
    // access, the board raised in a call; and the PiP window's content on its own at PiP sizes.
    case call, calllisten, callnocam, callboard, pip
    // v3: the new-folder sheet, Settings > Dữ liệu, a call ringing and a call that failed, the drawer offline with
    // an edit waiting.
    case newfolder, datasettings, calldial, callfailed, offlinedrawer

    var isLive: Bool {
        switch self {
        case .idle, .listening, .thinking, .tool, .lesson, .ask, .done, .offline, .review, .longcaption: return true
        default: return isCall
        }
    }

    var isCall: Bool {
        switch self {
        case .call, .calllisten, .callnocam, .callboard, .calldial, .callfailed: return true
        default: return false
        }
    }
}

/// A refused permission the user can fix in the system Settings.
enum PermissionIssue: Sendable, Equatable {
    case camera, microphone, speech

    var messageKey: String {
        switch self {
        case .camera: return "permission.camera"
        case .microphone: return "permission.microphone"
        case .speech: return "permission.speech"
        }
    }
}

/// Launch options: `-mock 1`, `-mockScene <name>`, `-mockMode live|chat` (start mode), `-mockChat 1`
/// (send a chat message by itself once connected), `-mockTour 1` (walk through the chat shell's transitions
/// for the screen recording).
struct LaunchOptions {
    var mock: Bool
    var scene: MockScene?
    var startMode: SessionMode?
    var autoChat: Bool
    var tour = false
    /// `-mockCall 1`: from the chat, start a call, run the mock lesson in it, raise the board, end the call.
    var callTour = false

    static func current() -> LaunchOptions {
        let d = UserDefaults.standard
        return LaunchOptions(mock: d.bool(forKey: "mock"),
                             scene: d.string(forKey: "mockScene").flatMap(MockScene.init(rawValue:)),
                             startMode: d.string(forKey: "mockMode").flatMap(SessionMode.init(rawValue:)),
                             autoChat: d.bool(forKey: "mockChat"),
                             tour: d.bool(forKey: "mockTour"),
                             callTour: d.bool(forKey: "mockCall"))
    }
}

enum FolderTab: String, CaseIterable, Hashable { case sessions, knowledge, review, exams }
struct KnowledgeSection: Hashable { let id: String; let title: String }
enum Route: Hashable { case folder(String) }

/// A file to show in QuickLook (exported exam PDF).
struct PreviewFile: Identifiable, Equatable {
    let url: URL
    var id: URL { url }
}

/// "Tạo đề" was tapped: the screen asks for an optional note, then calls `genExam`.
struct GenExamRequest: Identifiable, Equatable {
    let folderId: String
    let structureId: String
    var id: String { folderId + "/" + structureId }
}

/// Central coordinator: transport, timeline, pill, board, chat transcript, library, audio and camera.
@MainActor @Observable
final class LiveController {
    let settings: AppSettings
    let board = BoardBridge()
    let chatPage = WebPage(name: "chat")
    let knowledgePage = WebPage(name: "knowledge")
    let library: Library
    let composer = ChatComposer()
    /// Files picked for "Thêm đề" (knowledge ingest), uploaded like chat attachments.
    let ingestBasket = ChatComposer()
    let options: LaunchOptions

    var pill = PillMachine()
    var title = ""
    var caption = ""
    private(set) var askPrompt: String?
    var notice: String?
    var connected = false
    private(set) var shutterTick = 0
    var handsFreeActive = false
    var progress: LearningProgress?
    var permissionIssue: PermissionIssue?
    var boardVisible = false
    var showSettings = false
    var showProgress = false
    /// Scenes may force captions on for review.
    var captionsForced = false

    // Call mode: a calling-app face on the same live session (`LiveController+Call.swift`).
    /// The call screen is up (the session is in live mode underneath).
    var inCall = false
    var callStartedAt: Date?
    var callMuted = false
    var callCameraOn = true
    /// Step, blocks, spoken line and open question as native text (call stage and PiP window).
    var callStage = CallStage()
    var callRoute: CallRoute = .speaker
    /// The PiP window is showing.
    var pipActive = false
    var appInBackground = false
    /// The camera keeps running while the app is in PiP (multitasking camera access).
    var cameraMultitasking = false
    /// The capture session is interrupted (background without multitasking access, camera used elsewhere).
    var cameraInterrupted = false
    let pip = CallPiP()
    @ObservationIgnored var callObservers: [NSObjectProtocol] = []

    // v2 state
    /// Chat (default) or live, for the current session (PROTOCOL section 7).
    var mode: SessionMode
    var transcript = ChatTranscript()
    /// Folder of the current session.
    var folderId: String?
    var drawerOpen = false
    var path: [Route] = []
    var folderTab: FolderTab = .sessions
    var showUsage = false
    /// The new-folder sheet (drawer).
    var showNewFolder = false
    var showModels = false
    var showReplay = false
    var showIngest: String?
    /// Navigation inside the Settings sheet (voices, crash report).
    var settingsPath: [SettingsRoute] = []
    /// Preview clips of the voice screen.
    let voicePreview = VoicePreviewPlayer()
    var genExamRequest: GenExamRequest?
    var preview: PreviewFile?
    /// Exam being turned into a PDF.
    var exporting: String?
    var weeklyLoading: Set<String> = []

    var pillState: PillState { pill.state }
    var isMock: Bool { options.mock }
    var captionsOn: Bool { settings.captions || captionsForced }
    var hasHost: Bool { settings.webSocketURL != nil }
    /// True after a fatal server error (wrong pairing code): no automatic retry until settings change.
    var connectionStopped: Bool { fatalStop }

    @ObservationIgnored var transport: Transport?
    @ObservationIgnored var timeline = Timeline()
    @ObservationIgnored private var backoff = Backoff()
    @ObservationIgnored var ready: Ready?
    @ObservationIgnored var sessionId: String?
    @ObservationIgnored var needsRebuild = false
    @ObservationIgnored var openingSession = false
    @ObservationIgnored var forceDeviceSTT = false
    @ObservationIgnored var speakTask: Task<Void, Never>?
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var gapSince: Date?
    @ObservationIgnored private var fatalStop = false
    @ObservationIgnored private var vad = VoiceActivityDetector()
    @ObservationIgnored private(set) var audio: AudioHub?
    let camera: CameraController?
    @ObservationIgnored private let mockLevels = MockLevels()
    @ObservationIgnored var mockScriptedLevel: PillState?
    /// Turns that carried live-lesson events: their `ask`/`done` belong on the board.
    @ObservationIgnored var liveTurns: Set<Int> = []
    /// Highest seq already handed to the chat transcript.
    @ObservationIgnored var chatSeq = 0
    /// Sequenced events shown in the chat page, to redraw it if its web process dies.
    @ObservationIgnored var chatLog: [JSONValue] = []
    /// Folder whose data is on the knowledge page.
    @ObservationIgnored var knowledgeFolder: String?
    /// What the knowledge page shows now (folder, data, review) and the ingest panel, to skip identical redraws.
    @ObservationIgnored var renderedKnowledge: JSONValue?
    @ObservationIgnored var renderedIngest: JSONValue?
    /// Sections of the knowledge page, for the jump menu in the folder's navigation bar.
    var knowledgeSections: [KnowledgeSection] = []
    /// Open the folder the server creates next (created from the drawer).
    @ObservationIgnored var openCreatedFolder = false
    /// `clientId` of that folder (v3 echoes it in `folder_created`), and when the create sheet is down.
    @ObservationIgnored var createdFolderClientId: String?
    @ObservationIgnored var openCreatedFolderAfter = Date.distantPast
    /// Folder the last `get_greeting` was scoped to.
    @ObservationIgnored var greetingRequestedFor: String?

    // Replica and sync (`LiveController+Sync.swift`, PROTOCOL section 19).
    let replica: ReplicaStore
    var sync = SyncStatus()
    /// The server has been unreachable for a moment (the quiet offline state of the screens).
    var linkDown = false
    @ObservationIgnored var book = EtagBook()
    @ObservationIgnored var ops = OpQueue()
    @ObservationIgnored var syncQueue = SyncQueue()
    @ObservationIgnored var manifestEtags: [SyncItem: String] = [:]
    /// The lists as the server (or the replica) gave them, before offline edits are laid over.
    @ObservationIgnored var serverFolders: [Folder] = []
    @ObservationIgnored var serverSessions: [SessionItem] = []
    @ObservationIgnored var gotServerFolders = false
    @ObservationIgnored var gotServerSessions = false
    @ObservationIgnored var syncRunning = false
    @ObservationIgnored var replaying = false
    @ObservationIgnored var folderWaiters: [String: CheckedContinuation<String?, Never>] = [:]
    @ObservationIgnored var linkDownTask: Task<Void, Never>?
    @ObservationIgnored var replicaLoaded = false

    // Wait clips (`LiveController+WaitClips.swift`, PROTOCOL section 21).
    @ObservationIgnored var waitClips = WaitClips()
    /// The soft ting and the bed under the thinking glow (`LiveController+ThinkingSound.swift`).
    @ObservationIgnored var thinkingBed = ThinkingBed()
    @ObservationIgnored var fillerFiles: [String: URL] = [:]
    @ObservationIgnored var fillerVoice: String?
    @ObservationIgnored var fillerTask: Task<Void, Never>?
    @ObservationIgnored var fillerCaption: String?
    @ObservationIgnored var photoSentAt: Date?

    // Call phases (PROTOCOL section 22): dialing, connected, ended.
    var callPhase = CallPhaseMachine()
    @ObservationIgnored var ringTask: Task<Void, Never>?
    @ObservationIgnored var helloTask: Task<Void, Never>?

    /// "Sao lưu ngay" was pressed and the server has not reported the new backup yet.
    var backupRunning = false
    @ObservationIgnored var backupTimeout: Task<Void, Never>?
    /// Folder for the session the next `hello` starts (new chat while offline).
    @ObservationIgnored var pendingFolderId: String?
    /// Scene work still running (screenshot marker waits for it).
    @ObservationIgnored var sceneBusy = 0
    @ObservationIgnored var dictationTimeout: Task<Void, Never>?

    init(settings: AppSettings, options: LaunchOptions) {
        self.settings = settings
        self.options = options
        library = Library(lang: settings.lang)
        replica = ReplicaStore(mock: options.mock)
        if let start = options.startMode { mode = start }
        else if let scene = options.scene { mode = scene.isLive ? .live : .chat }
        else { mode = settings.defaultMode }
        if options.mock {
            camera = nil
            audio = nil
        } else {
            camera = CameraController()
            audio = AudioHub()
        }
        Haptics.enabled = settings.haptics && !options.mock
        board.setLang(settings.lang)
        chatPage.setLang(settings.lang)
        knowledgePage.setLang(settings.lang)
        chatPage.invoke("setInsets", 8, 24)
        knowledgePage.invoke("setInsets", 8, 32)
        chatPage.onMessage = { [weak self] body in self?.chatPageMessage(body) }
        knowledgePage.onMessage = { [weak self] body in self?.knowledgePageMessage(body) }
        chatPage.onReload = { [weak self] in self?.redrawChat() }
        knowledgePage.onReload = { [weak self] in
            if let self, let folder = self.knowledgeFolder { self.renderKnowledge(folder, force: true) }
        }
        installCallObservers()
    }

    var strings: Strings { Strings(lang: settings.lang) }

    // MARK: Start

    func start() {
        startTicker()
        loadReplica()
        if isMock {
            signalCaptureReady()
            let mock = MockTransport()
            if options.scene == .offline || options.scene == .offlinedrawer || UserDefaults.standard.bool(forKey: "mockUnreachable") {
                mock.reachable = false
            }
            attach(mock)
            if let scene = options.scene { applyScene(scene, mock: mock) } else { connect() }
            if options.tour { runMockTour() }
            if options.callTour { runMockCallTour() }
            return
        }
        sessionId = settings.lastSessionId
        // Cold start in a known session: what was already heard is restored silently.
        if sessionId != nil { timeline.reset(lastPlayed: settings.lastPlayedSeq) }
        // The camera is only needed in live mode; microphone and speech recognition are asked on first use.
        if mode == .live { startCamera() }
        if hasHost { connect() } else { settingsPath = [.connection]; showSettings = true }
    }

    func startCamera() {
        guard !isMock, let camera else { return }
        Task { [weak self] in
            let granted = await CameraController.requestAccess()
            guard let self else { return }
            if granted {
                if self.mode == .live { camera.start() }
            } else { self.permissionIssue = .camera }
        }
    }

    /// Mock runs only: once the web pages are ready and had time to paint (and scene work is over), drop a
    /// marker file so the screenshot script can capture a settled frame instead of guessing a delay.
    private func signalCaptureReady() {
        let marker = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("shot-ready")
        try? FileManager.default.removeItem(at: marker)
        Task { [weak self] in
            for _ in 0..<200 {
                guard let self else { return }
                let pagesReady = self.board.ready && (!self.chatPage.available || self.chatPage.ready)
                if pagesReady && self.sceneBusy == 0 { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            try? await Task.sleep(for: .milliseconds(1500))
            try? Data("ready".utf8).write(to: marker)
        }
    }

    /// Back in the foreground: pick up permissions changed in Settings and retry a dropped connection.
    func appBecameActive() {
        let wasAway = appInBackground
        appInBackground = false
        guard !isMock else { return }
        if wasAway, inCall {
            Diagnostics.log("call: foreground (pip \(pipActive), engine \(audio?.isRunning ?? false), connected \(connected))")
        }
        audio?.endBackgroundHold()
        if mode == .live { audio?.resumeIfNeeded() }
        // Live (not a call) paused its sentence when the app left: say it again from the start.
        if wasAway, mode == .live, !inCall, let current = timeline.current { speak(current) }
        if CameraController.accessGranted {
            if permissionIssue == .camera { permissionIssue = nil }
            if mode == .live, camera?.isRunning == false, !inCall || callCameraOn { camera?.start() }
        }
        if permissionIssue == .microphone || permissionIssue == .speech, micPermissionsGranted() { permissionIssue = nil }
        if !connected, !fatalStop, hasHost {
            backoff.reset()
            connect()
        } else if connected, wasAway {
            syncNow()
        }
    }

    func needsDeviceSTT() -> Bool { !(ready?.serverSTT == true && !forceDeviceSTT) }

    private func micPermissionsGranted() -> Bool {
        AudioHub.microphoneGrant() == .granted && (!needsDeviceSTT() || AudioHub.speechGrant() == .granted)
    }

    /// True when the mic may open now. Undetermined permissions are requested (the press does nothing else);
    /// refused ones raise the banner.
    func canListen() -> Bool {
        guard !isMock else { return true }
        let needSpeech = needsDeviceSTT()
        let mic = AudioHub.microphoneGrant()
        let speech = needSpeech ? AudioHub.speechGrant() : .granted
        if mic == .denied { permissionIssue = .microphone; return false }
        if speech == .denied { permissionIssue = .speech; return false }
        if mic == .undetermined || speech == .undetermined {
            Task { [weak self] in
                _ = await AudioHub.requestPermissions(needSpeech: needSpeech)
                guard let self else { return }
                if AudioHub.microphoneGrant() == .denied { self.permissionIssue = .microphone }
                else if needSpeech, AudioHub.speechGrant() == .denied { self.permissionIssue = .speech }
                else { self.showNotice(self.strings("permission.asked")) }
            }
            return false
        }
        if permissionIssue == .microphone || permissionIssue == .speech { permissionIssue = nil }
        return true
    }

    private func attach(_ t: Transport) {
        transport?.disconnect()
        transport = t
        t.onEvent = { [weak self] e in self?.handle(e) }
    }

    func connect() {
        reconnectTask?.cancel()
        if !isMock {
            guard let url = settings.webSocketURL else { return }
            Diagnostics.log("ws: connect")
            attach(WebSocketTransport(url: url))
        }
        transport?.connect()
        let hasHistory = board.hasContent || !transcript.isEmpty
        let lastSeq = (hasHistory && !needsRebuild) ? timeline.lastPlayed : 0
        if !hasHistory, sessionId != nil { needsRebuild = true }
        transport?.send(.hello(pairCode: settings.pairCode, pairToken: settings.pairToken,
                               device: UIDevice.current.model, sessionId: sessionId,
                               lastSeq: sessionId == nil ? nil : lastSeq, settings: settings.tutor(mode: mode),
                               folderId: sessionId == nil ? pendingFolderId : nil))
    }

    /// Settings that need a new connection changed (host, pair code).
    func reconnectNow() {
        fatalStop = false
        backoff.reset()
        transport?.disconnect()
        connect()
    }

    func settingsChanged() {
        Haptics.enabled = settings.haptics && !isMock
        board.setLang(settings.lang)
        chatPage.setLang(settings.lang)
        knowledgePage.setLang(settings.lang)
        if connected { transport?.send(.settings(settings.tutor(mode: mode))) }
    }

    // MARK: Incoming

    private func handle(_ event: TransportEvent) {
        switch event {
        case .closed(let reason):
            Diagnostics.log("ws: closed \(reason ?? "")")
            let wasConnected = connected
            connected = false
            linkChanged(up: false)
            pauseSync()
            stopAudioForDisconnect()
            pill.handle(.disconnected)
            if wasConnected { cue(.offline) }
            scheduleReconnect()
        case .message(let m):
            handle(m)
        }
    }

    func handle(_ m: ServerMessage) {
        switch m {
        case .ready(let r):
            Diagnostics.log("ws: ready v\(r.v) mode \(r.mode.rawValue) tts \(r.tts) stt \(r.stt) board \(r.boardVersion)")
            let reconnect = r.sessionId == sessionId && (board.hasContent || !transcript.isEmpty)
            ready = r
            connected = true
            fatalStop = false
            backoff.reset()
            pill.handle(.connected)
            if let token = r.pairToken, !token.isEmpty { settings.pairToken = token }
            if r.sessionId != sessionId {
                sessionId = r.sessionId
                startFreshSession()
                needsRebuild = false
                openingSession = false
            }
            pendingFolderId = nil
            if !isMock { settings.lastSessionId = r.sessionId }
            if !r.title.isEmpty { title = r.title }
            folderId = r.folderId
            linkChanged(up: true)
            readyV2(r)
            catchUp()
            if r.boardVersion > BoardBridge.bundledVersion, let url = settings.boardURL { board.loadRemote(url) }
            if reconnect {
                showNotice(strings("notice.reconnected"))
                // Resume a say cut by the disconnect.
                if let current = timeline.current { speak(current) }
            }
            if isMock && options.scene == nil {
                if mode == .live { runMockStudent() } else if options.autoChat { runMockChat() }
            }
        case let .state(state, tool):
            pill.handle(.server(state: state, tool: tool))
            if tool == "capture" { waitClip(.photo) }
            toChat(["t": "state", "state": .string(state)])
        case let .heard(text, _, draft):
            if draft { dictationTimeout?.cancel(); composer.insertDictation(text) }
            else if captionsOn { caption = text }
        case .event(let e):
            if e.isLiveEvent { liveTurns.insert(e.turn) }
            toChat(e)
            process(timeline.receive(e))
        case let .chatDelta(turn, text):
            toChat(["t": "chat_delta", "turn": .number(Double(turn)), "text": .string(text)])
        case let .audio(seq, _, data):
            timeline.receiveAudio(seq: seq, data: data)
        case .audioSkip(let seq):
            timeline.receiveAudioSkip(seq: seq)
        case .title(let text):
            title = text
        case .captureRequest(let requestId):
            Task { await takePhoto(requestId: requestId) }
        case .snapshot(let events):
            for e in events where e.isLiveEvent { liveTurns.insert(e.turn) }
            if openingSession || needsRebuild { loadChatHistory(events) } else { for e in events { toChat(e) } }
            if openingSession {
                // A reopened session is history: rebuild the board, speak nothing.
                timeline.reset(lastPlayed: events.map(\.seq).max() ?? 0)
                openingSession = false
            }
            process(timeline.applySnapshot(events, rebuildBoard: needsRebuild))
            needsRebuild = false
        case .sessions(let items):
            applyServerSessions(items)
        case .progress(let report):
            progress = report
        case let .notice(code, text):
            toChat(["t": "notice", "code": .string(code), "text": .string(text)])
            switch code {
            case "reconnected": break
            case "stt_empty":
                pill.handle(.utteranceRejected)
                composer.transcribing = false
                showNotice(strings("notice.sttEmpty"))
            case "stt_failed":
                // Next utterance uses on-device recognition.
                forceDeviceSTT = true
                pill.handle(.utteranceRejected)
                composer.transcribing = false
                showNotice(strings("notice.sttFailed"))
            default: showNotice(text.isEmpty ? code : text)
            }
        case let .error(code, text, fatal):
            Diagnostics.log("server error \(code) fatal \(fatal)")
            if code == "bad_pair" {
                // Drop the stale token and take the user to the pairing code field.
                settings.pairToken = nil
                showNotice(strings("error.badPair"))
                closeDrawer()
                settingsPath = [.connection]
                showSettings = true
            } else { showNotice(text.isEmpty ? code : text) }
            if fatal { fatalStop = true; transport?.disconnect(); connected = false; pill.handle(.disconnected) }
        case .folders, .folderCreated, .ingest, .knowledge, .review, .exam, .exams, .usage, .greeting, .voices,
             .home, .sync, .backup:
            handleLibrary(m)
        case .unknown:
            break
        }
    }

    func startFreshSession() {
        timeline.reset()
        board.reset()
        boardVisible = false
        title = ""
        askPrompt = nil
        callStage.reset()
        liveTurns.removeAll()
        chatSeq = 0
        chatLog.removeAll()
        transcript.reset()
        chatPage.clearQueue()
        chatPage.call("chat.reset()")
    }

    private func scheduleReconnect() {
        guard !fatalStop, !(isMock && options.scene == .offline) else { return }
        let delay = backoff.next()
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, !self.connected else { return }
            self.connect()
        }
    }

    // MARK: Timeline actions

    func process(_ actions: [TimelineAction]) {
        for a in actions {
            switch a {
            case .speak(let e):
                speak(e)
            case .apply(let e):
                apply(e, live: true)
                transport?.send(.played(seq: e.seq))
            case .restore(let e):
                apply(e, live: false)
            }
        }
        if !isMock { settings.lastPlayedSeq = timeline.lastPlayed }
    }

    private func apply(_ e: LessonEvent, live: Bool) {
        // ask/done of a chat turn stay in the chat transcript.
        let lessonTurn = liveTurns.contains(e.turn)
        switch e.kind {
        case .step, .show:
            guard e.isBoardEvent else { break }
            board.apply(e, restoring: !live)
            applyToStage(e)
            // In a call the stage shows the step; the board only rises when asked for.
            if live, !boardVisible, !inCall { withAnimation(Motion.panel) { boardVisible = true } }
            if !live, !inCall { boardVisible = true }
        case .ask(_, let prompt):
            guard lessonTurn else { break }
            board.apply(e, restoring: !live)
            if live, mode == .live {
                askPrompt = prompt
                applyToStage(e)
                pill.handle(.askReached)
                cue(.ask)
                if handsFreeOn && handsFreeActive { reopenHandsFree() }
            }
        case .done:
            guard lessonTurn else { break }
            board.apply(e, restoring: !live)
            applyToStage(e)
            if live, mode == .live {
                pill.handle(.doneReached)
                cue(.done)
                Haptics.success()
                if options.scene != .done {
                    Task { [weak self] in
                        try? await Task.sleep(for: .seconds(1.4))
                        self?.pill.handle(.doneSettled)
                    }
                }
            }
        case .turnEnd:
            if live {
                waitClip(.turnEnded)
                pill.handle(.turnEnded)
                if mode == .live, handsFreeOn && handsFreeActive && askPrompt == nil { reopenHandsFree() }
            }
        case .say, .user, .chat:
            break
        }
    }

    func speak(_ e: LessonEvent) {
        guard case .say(let text, let hasAudio) = e.kind else { return }
        speakTask?.cancel()
        speakTask = Task { [weak self] in
            guard let self else { return }
            // Chat mode is text only: a stray spoken line is shown in the transcript, never played.
            if self.mode == .live {
                let source = await self.waitForAudio(seq: e.seq, serverAudio: hasAudio)
                guard !Task.isCancelled, self.timeline.current?.seq == e.seq else { return }
                // A wait clip still talking finishes its sentence (briefly) or fades out first.
                await self.holdForWaitClip()
                guard !Task.isCancelled, self.timeline.current?.seq == e.seq else { return }
                self.pill.handle(.sayStarted)
                if self.captionsOn { self.caption = text }
                self.setStageCaption(text)
                await self.play(text: text, source: source)
                guard !Task.isCancelled, self.timeline.current?.seq == e.seq else { return }
                self.pill.handle(.sayFinished)
            } else {
                _ = self.timeline.takeAudio(seq: e.seq)
            }
            self.transport?.send(.played(seq: e.seq))
            self.process(self.timeline.finishedSpeaking(seq: e.seq))
        }
    }

    /// Server voice: wait (from now, when the say is due) for its `audio` or `audio_skip`,
    /// at most `ready.audioWaitMs`. The pill shows `thinking` meanwhile.
    private func waitForAudio(seq: Int, serverAudio: Bool) async -> SayAudio {
        guard serverAudio, ready?.serverTTS == true else { return .skip }
        if let known = timeline.takeAudio(seq: seq) { return known }
        pill.handle(.server(state: "thinking", tool: nil))
        let deadline = Date().addingTimeInterval(Double(ready?.audioWaitMs ?? 3000) / 1000)
        while Date() < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(40))
            if let known = timeline.takeAudio(seq: seq) { return known }
        }
        // Paused (app left Live) rather than timed out: keep late audio for when the sentence is said again.
        guard !Task.isCancelled else { return .skip }
        timeline.abandonAudio(seq: seq)
        return .skip
    }

    private func play(text: String, source: SayAudio) async {
        if isMock {
            mockScriptedLevel = .speaking
            let seconds = max(1.2, Double(text.count) * 0.045)
            try? await Task.sleep(for: .seconds(seconds))
            mockScriptedLevel = nil
            return
        }
        guard let audio else { return }
        if case .mp3(let data) = source, await audio.play(mp3: data) { return }
        guard !Task.isCancelled else { return }
        await audio.speak(text, lang: settings.lang)
    }

    private func stopAudioForDisconnect() {
        waitClip(.interrupted)
        speakTask?.cancel()
        audio?.stopSpeaking()
        if timeline.isSpeaking { pill.handle(.sayFinished) }
    }

    // MARK: Talking (live)

    /// Pill pressed (hold-to-talk) or tapped (hands-free).
    func pillPressBegan() {
        let wasSpeaking = pill.state == .speaking
        if wasSpeaking { interrupt() }
        if handsFreeOn {
            // Tapping while the tutor speaks interrupts and keeps hands-free listening on.
            handsFreeActive = wasSpeaking ? true : !handsFreeActive
            if handsFreeActive {
                if !openMic() { handsFreeActive = false }
            } else {
                Task { await closeMic(send: false) }
            }
            return
        }
        openMic()
    }

    func pillPressEnded() {
        guard !handsFreeOn else { return }
        Task { await closeMic(send: true) }
    }

    func interrupt() {
        guard timeline.isSpeaking || pill.state == .thinking || pill.state == .tool else { return }
        speakTask?.cancel()
        audio?.stopSpeaking()
        waitClip(.interrupted)
        transport?.send(.interrupt)
        process(timeline.interrupt())
        transport?.send(.played(seq: timeline.lastPlayed))
        pill.handle(.interrupted)
        caption = ""
        Haptics.light()
    }

    @discardableResult
    func openMic() -> Bool {
        guard connected || isMock else { return false }
        guard canListen() else { return false }
        // The bed is gone before the microphone opens: it is never heard as the student's voice.
        thinkingSound(.stop)
        if !isMock {
            guard audio?.startListening(lang: settings.lang, serverSTT: !needsDeviceSTT()) == true else {
                showNotice(strings("notice.micUnavailable"))
                return false
            }
        }
        vad.reset()
        waitClip(.userSpoke)
        pill.handle(.micOpened)
        cue(.listen)
        Haptics.tap()
        if isMock { mockScriptedLevel = .listening }
        return true
    }

    func closeMic(send: Bool) async {
        guard pill.micOpen else { return }
        if isMock {
            mockScriptedLevel = nil
            pill.handle(.micClosed(sent: false))
            return
        }
        guard let audio else { return }
        let heard = await audio.stopListening(discard: !send)
        switch heard {
        case .text(let text):
            forceDeviceSTT = false
            sendUtterance(text)
        case .wav(let wav):
            sendWav(wav, draft: false)
            afterSend()
        case .nothing:
            pill.handle(.micClosed(sent: false))
        }
    }

    /// WAV PCM16 in 64 KB frames between `audio_start` and `audio_end`.
    func sendWav(_ wav: Data, draft: Bool) {
        transport?.send(.audioStart(sampleRate: 16_000, draft: draft))
        var offset = 0
        while offset < wav.count {
            let end = min(offset + 64 * 1024, wav.count)
            transport?.sendBinary(wav.subdata(in: offset..<end))
            offset = end
        }
        transport?.send(.audioEnd)
    }

    private func sendUtterance(_ text: String) {
        transport?.send(.userText(text, via: "voice"))
        if captionsOn { caption = text }
        afterSend()
    }

    private func afterSend() {
        askPrompt = nil
        if callStage.prompt != nil { withAnimation(Motion.snappy) { callStage.prompt = nil } }
        pill.handle(.micClosed(sent: true))
        // The ting that opens the thinking sound is this moment's cue; the plain send note would sit on top of it.
        if !thinkingSoundWanted { cue(.send) }
        waitClip(.thinkingStarted)
    }

    private func reopenHandsFree() {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, self.handsFreeActive, !self.timeline.isSpeaking, !self.pill.micOpen else { return }
            self.openMic()
        }
    }

    /// Leaving live: hands-free off, mic closed.
    func stopLiveListening() {
        handsFreeActive = false
        Task { [weak self] in
            await self?.closeMic(send: false)
            // Back in chat: stop the engine so the microphone is released until Live or dictation needs it.
            guard let self, self.mode == .chat, !self.composer.dictating else { return }
            self.audio?.suspend()
        }
    }

    // MARK: Camera

    func manualCapture() {
        Task { await takePhoto(requestId: nil) }
    }

    private func takePhoto(requestId: String?) async {
        // In a call the camera may be off, or unusable while the app is in PiP: the tutor's request gets a clear
        // answer now instead of waiting out its 8 seconds.
        if inCall, let reason = callCaptureBlocker() {
            Diagnostics.log("call: capture refused (\(reason.rawValue), background \(appInBackground))")
            answerCaptureFailure(requestId: requestId, reason: reason)
            return
        }
        shutterTick += 1
        cue(.shutter)
        Haptics.light()
        let image: UIImage?
        if isMock {
            image = UIImage(named: "mock-problem")
        } else {
            image = await camera?.capture()
        }
        guard let image, let encoded = PhotoEncoder.jpeg(image) else {
            if inCall {
                answerCaptureFailure(requestId: requestId, reason: appInBackground ? .background : .unavailable)
            } else {
                showNotice(strings("notice.cameraUnavailable"))
                let why: CaptureFailure
                if !isMock, !CameraController.accessGranted { why = .permission }
                else if appInBackground { why = .background }
                else if camera?.isInterrupted == true { why = .interrupted }
                else { why = .failed }
                answerCaptureError(requestId: requestId, why)
            }
            return
        }
        transport?.send(.photo(requestId: requestId, jpeg: encoded.0, w: encoded.1, h: encoded.2))
        photoSentAt = Date()
        if requestId != nil { waitClip(.photo) }
    }

    // MARK: Sessions

    func open(_ item: SessionItem, keepPath: Bool = false) {
        closeDrawer()
        if !keepPath { path = [] }
        guard item.sessionId != sessionId else { return }
        audio?.stopSpeaking(); speakTask?.cancel()
        thinkingSound(.stop)
        startFreshSession()
        sessionId = item.sessionId
        title = item.title
        folderId = item.folderId
        needsRebuild = true
        openingSession = true
        transport?.send(.openSession(sessionId: item.sessionId))
        // Without the server the transcript comes from the replica (the snapshot replaces it on reconnect).
        if !connected { showReplicaSession(item.sessionId) }
    }

    /// Asks the server for the progress report (the page shows what arrived last until the new one lands).
    func requestProgress() {
        transport?.send(.getProgress)
    }

    func showBoard(_ show: Bool) {
        withAnimation(Motion.panel) { boardVisible = show }
    }

    // MARK: Feedback

    /// Earcons belong to Live. In chat they would start the whole voice-processing engine (and its microphone)
    /// just to beep, e.g. on every dropped connection.
    func cue(_ e: Earcon) {
        guard !isMock, mode == .live else { return }
        audio?.play(e)
    }

    func showNotice(_ text: String) {
        withAnimation(.easeOut(duration: Motion.standard)) { notice = text }
        noticeTask?.cancel()
        guard options.scene != .offline else { return }
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: Motion.standard)) { self?.notice = nil }
        }
    }

    // MARK: Levels for the pill (real audio, or scripted in mock mode)

    func level(at date: Date) -> Float {
        if isMock {
            // Screenshot scenes hold a steady mid level so the frame shows the glow; live mock runs use speech-like levels.
            if options.scene != nil { return mockScriptedLevel == nil ? 0 : 0.6 }
            switch mockScriptedLevel {
            case .listening: return mockLevels.voice(at: date.timeIntervalSinceReferenceDate, rate: 1.0)
            case .speaking: return mockLevels.voice(at: date.timeIntervalSinceReferenceDate, rate: 1.3)
            default: return 0
            }
        }
        switch pill.state {
        case .listening: return audio?.inputLevel.value ?? 0
        case .speaking: return audio?.outputLevel.value ?? 0
        default: return 0
        }
    }

    /// Microphone level while dictating in chat (0 in mock).
    var dictationLevel: Float { audio?.inputLevel.value ?? 0 }

    // MARK: Ticker: thinking announcement, gap recovery, hands-free VAD

    private func startTicker() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                self?.tick()
            }
        }
    }

    private func tick() {
        let now = Date()
        if mode == .live {
            run(waitClips.handle(.tick, now: now))
            tickThinkingSound(now)
        }
        // Scenes hold their call phase still for the screenshot.
        if callPhase.isActive, options.scene == nil { tickCall(now) }
        if timeline.hasGap {
            if gapSince == nil { gapSince = now }
            if let g = gapSince, now.timeIntervalSince(g) > 1.2 { gapSince = nil; process(timeline.skipGap()) }
        } else {
            gapSince = nil
        }
        if handsFreeOn, handsFreeActive, pill.micOpen, let audio {
            let db = audio.inputLevel.value * 45 - 55
            if vad.feed(level: db, at: now.timeIntervalSinceReferenceDate) == .speechEnded {
                Task { await closeMic(send: true) }
            }
        }
    }

    // MARK: Mock

    /// Fake student: speaks the scripted line, later answers the `ask`.
    func runMockStudent() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            await self?.mockSpeakNextLine()
        }
    }

    private func mockSpeakNextLine() async {
        guard let mock = transport as? MockTransport, let line = mock.nextUserLine else { return }
        pill.handle(.micOpened)
        mockScriptedLevel = .listening
        if captionsOn { caption = line }
        try? await Task.sleep(for: .seconds(1.8))
        mockScriptedLevel = nil
        sendUtterance(line)
        // Answer the next ask after a pause.
        Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                if self.pill.state == .asking {
                    try? await Task.sleep(for: .seconds(2.5))
                    await self.mockSpeakNextLine()
                    return
                }
            }
        }
    }

    /// Live scenes (camera, pill, board) as in v1, plus the read-only board for `replay`.
    func applyLiveScene(_ scene: MockScene, mock: MockTransport) {
        captionsForced = false
        if scene != .offline {
            pill.handle(.connected)
            connected = true
        } else {
            showNotice(strings("notice.offline"))
        }
        let events = mock.script.allEvents
        func restore(upTo seq: Int) {
            for e in events where e.seq <= seq && e.isBoardEvent { board.apply(e, restoring: true) }
            boardVisible = true
        }
        let lessonTitle = "Toán · Bất phương trình bậc hai"
        switch scene {
        case .idle, .offline:
            break
        case .listening:
            pill.handle(.micOpened)
            mockScriptedLevel = .listening
        case .thinking:
            pill.handle(.userSent)
        case .tool:
            pill.handle(.server(state: "tool", tool: "capture"))
        case .lesson:
            title = lessonTitle
            restore(upTo: 12)
            captionsForced = true
            caption = "Hệ số a dương, nên đồ thị là parabol quay lên."
            pill.handle(.sayStarted)
            mockScriptedLevel = .speaking
        case .longcaption:
            // A subtitle far longer than the glass card can show: it must scroll, not get cut.
            title = lessonTitle
            restore(upTo: 12)
            captionsForced = true
            caption = "Đầu tiên cậu nhìn vào hệ số a của tam thức nhé. Vì a lớn hơn 0 nên parabol quay bề lõm lên trên, nghĩa là f(x) chỉ âm ở khoảng giữa hai nghiệm thôi. Hai nghiệm ở đây là x bằng một và x bằng ba, nên f(x) âm khi x nằm giữa một và ba. Ngoài khoảng đó thì f(x) dương, còn đúng tại hai nghiệm thì f(x) bằng không. Cậu thử tự lấy một giá trị x bằng bốn để kiểm tra lại dấu giúp tớ xem nào."
            pill.handle(.sayStarted)
            mockScriptedLevel = .speaking
        case .ask:
            title = lessonTitle
            restore(upTo: 14)
            askPrompt = "Vậy f(x) dương trên những khoảng nào?"
            pill.handle(.askReached)
        case .done:
            title = lessonTitle
            restore(upTo: 22)
            pill.handle(.doneReached)
        case .review:
            // Session start with an offer to review: spoken line as caption, one card on the board.
            let offer = mock.script.review.compactMap(LessonEvent.from)
            for e in offer where e.isBoardEvent { board.apply(e, restoring: true) }
            if let say = offer.first(where: \.isSay), case .say(let text, _) = say.kind {
                captionsForced = true
                caption = text
            }
            boardVisible = true
        case .replay:
            title = lessonTitle
            restore(upTo: 22)
        default:
            break
        }
    }
}

/// Scripted, speech-like level envelope for mock mode (syllables and short pauses).
final class MockLevels {
    func voice(at t: Double, rate: Double) -> Float {
        let tt = t * rate
        // Syllables (about 5 per second, wobbling), loud and soft words, and real pauses between phrases.
        let syllable = pow(abs(sin(tt * 5.6 + 0.8 * sin(tt * 0.9))), 1.3)
        let word = 0.45 + 0.55 * abs(sin(tt * 1.7 + 1.1))
        let speaking = sin(tt * 0.75) > -0.5
        guard speaking else { return 0 }
        return Float(max(0, min(1, 0.08 + 0.85 * syllable * word)))
    }
}
