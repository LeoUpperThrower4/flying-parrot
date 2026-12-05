import AppKit
import SwiftUI
import UniformTypeIdentifiers
import AVFoundation
import FlyingParrotCore
import FlyingParrotRuntime
import ParrotComposition

enum SectionPage: String, CaseIterable { case dictation = "Ditado", vocabulary = "Vocabulário", history = "Histórico", developer = "Developer" }
enum SetupState: Equatable { case checking, progress(Int64, Int64), verifying, loading, ready, failed(String) }

@MainActor final class AppController: NSObject, ObservableObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    @Published private(set) var prefs = Preferences()
    @Published private(set) var personal = [VocabularyEntry]()
    @Published private(set) var history = [HistoryEntry]()
    @Published var page: SectionPage = .dictation
    @Published var preparingModel = "Whisper"
    @Published var setup: SetupState = .checking
    @Published var message = ""
    @Published var microphones = [Microphone]()
    @Published var microphoneAllowed = false
    @Published var axAllowed = false
    @Published var recordingShortcut = false
    @Published var saving = false
    @Published private(set) var sourceActive = false
    @Published private(set) var floatingChosen = UserDefaults.standard.bool(forKey: "floatingWithoutInputSource")
    var sourceHint: String { sourceActive ? "Fonte opcional conectada para entrega final em outros editores." : "A escrita ao vivo usa Acessibilidade. A fonte é opcional para entrega final em outros editores." }
    let diagnostics = DeveloperDiagnostics()
    private var cleanupTimer: Timer?
    private let writes = PendingHistoryWrites()
    private var terminating = false
    private var pendingRecordings = [PendingRecording]()
    private var recovering = false
    private let indicator = Indicator()
    private var store: TextStore?, runtime: LiveDictation?, installTask: Task<Void, Never>?, helperHash: Data?
    private var keys: GlobalHotkey?, assigned: Hotkey?, recorder: Any?, status: NSStatusItem?, settings: NSWindow?, onboarding: NSWindow?
    private var session: UUID?, failureID: UUID?, target: FocusTarget?, focusTimer: Timer?, permissionTimer: Timer?
    private var down = false, loaded = false
    var shortcutLabel: String { prefs.hotkey.label }
    var ready: Bool { setup == .ready && microphoneAllowed && axAllowed && loaded && !terminating }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bundle = Bundle.main.bundleIdentifier, let other = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first(where: { $0.processIdentifier != getpid() }) {
            other.activate(); NSApp.terminate(nil); return
        }
        let launch = UUID(); diagnostics.mark(launch, .launch, .succeeded, kind: .general); diagnostics.end(launch)
        cleanupTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.diagnostics.prune() }
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength); status = item
        item.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Flying Parrot"); item.button?.toolTip = "Flying Parrot"
        let menu = NSMenu(); menu.delegate = self; item.menu = menu
        let main = NSMenu(), appItem = NSMenuItem(), appMenu = NSMenu(title: "Flying Parrot"); appItem.submenu = appMenu; main.addItem(appItem)
        appMenu.addItem(withTitle: "Configurações…", action: #selector(openPreferences), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: "Encerrar Flying Parrot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "Editar"), editItem = NSMenuItem(); editItem.submenu = edit; main.addItem(editItem)
        for (title, action, key) in [("Recortar", #selector(NSText.cut(_:)), "x"), ("Copiar", #selector(NSText.copy(_:)), "c"), ("Colar", #selector(NSText.paste(_:)), "v"), ("Selecionar tudo", #selector(NSText.selectAll(_:)), "a")] { edit.addItem(withTitle: title, action: action, keyEquivalent: key) }
        NSApp.mainMenu = main
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sleeping), name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(checkFocus), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sleeping), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        helperHash = try? CompositionLink.signingHash(of: CompositionLink.component)
        refreshPermissions(); if !microphoneAllowed || !axAllowed { openSetup() }; permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refreshPermissions() } }
        loadData()
    }
    func retrySetup() { message = ""; if loaded { installModel() } else { loadData() } }
    private func loadData() {
        setup = .checking
        Task {
            do {
                let data = try TextStore.applicationSupport(); store = data
                prefs = try await data.preferences(); personal = try await data.personalVocabulary(); history = try await data.history(); loaded = true
                applyDock(); installModel()
            } catch { setup = .failed(failureText(error)); openSetup(); report(error) }
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { if !flag { ready ? openPreferences() : openSetup() }; return true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !pendingRecordings.isEmpty {
            let alert = NSAlert(); alert.messageText = "Descartar o áudio pendente e sair?"
            alert.informativeText = "O áudio só está na memória. Para tentar transcrevê-lo, volte ao menu do Flying Parrot."
            alert.addButton(withTitle: "Voltar"); alert.addButton(withTitle: "Descartar e sair")
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        }
        terminating = true; cancel(); keys?.suspend()
        cleanupTimer?.invalidate()
        Task { await writes.drain(); await diagnostics.drain(); sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
    func applicationWillTerminate(_ notification: Notification) { cancel(); endRecorder(); installTask?.cancel(); keys = nil }
    func applicationDidResignActive(_ notification: Notification) { endRecorder() }
    func windowDidResignKey(_ notification: Notification) { if recordingShortcut, (notification.object as? NSWindow) === settings { endRecorder() } }
    func windowWillClose(_ notification: Notification) { if (notification.object as? NSWindow) === settings { endRecorder() } }
    @objc private func sleeping() { cancel(); down = false }
    @objc private func checkFocus() { guard let target else { return }; do { try target.validate() } catch { if let session { diagnostics.mark(session, .focus, .failed, reason: DiagnosticReason(error)) }; cancel(); indicator.message(AppIssue.focus.localizedDescription) } }
    private func report(_ error: Error) { message = failureText(error); indicator.message(message, seconds: 4) }
    private func failureText(_ error: Error) -> String {
        switch error {
        case ModelInstallError.insufficientSpace: return "Libere espaço para baixar e verificar o modelo."
        case ModelInstallError.integrity: return "O arquivo recebido não passou pela verificação. Baixe novamente."
        case ModelInstallError.invalidResponse: return "O servidor não entregou o modelo. Tente novamente quando houver conexão."
        case is URLError: return "Download interrompido. Confira a conexão e tente novamente."
        case MicrophoneError.noInput, MicrophoneError.unavailable: return "Não há uma entrada de áudio disponível. Conecte um microfone e tente novamente."
        case MicrophoneError.interrupted: return "A captura foi interrompida. Verifique o microfone e inicie outro ditado."
        case MicrophoneError.permission: return "Permita o microfone nos Ajustes do Sistema."
        case MicrophoneError.invalidPCM: return "O microfone enviou áudio em um formato ou tempo inesperado. Tente outra entrada nas configurações."
        case RecognitionError.audioBacklog: return "O reconhecimento não acompanhou a captura. Tente ditar um trecho mais curto."
        case is PendingRecording: return "O áudio capturado está na memória. Use “Recuperar ditado” no menu antes de sair."
        case DictationError.ambiguousCommitBoundary: return "Não foi possível juntar a prévia ao texto já confirmado. Confira o campo antes de continuar."
        case is RecognitionError: return "O reconhecimento local não conseguiu concluir. Tente um novo ditado."
        default: return error.localizedDescription
        }
    }
    func installModel() {
        guard loaded, installTask == nil else { return }; setup = .checking
        let attempt = UUID(); diagnostics.mark(attempt, .model, .started, kind: .general)
        installTask = Task { [self] in
            defer { diagnostics.end(attempt); installTask = nil }
            do {
                let models = try await LocalModels.prepare { [weak self] kind, progress in DispatchQueue.main.async {
                    guard let self, self.installTask != nil, self.setup != .ready else { return }
                    self.preparingModel = kind == .whisper ? "Whisper" : "Gemma 4"
                    switch progress { case .checking: self.setup = .checking; case let .downloading(n, total): self.setup = .progress(n,total); if self.onboarding == nil { self.openSetup() }; case .verifying: self.setup = .verifying; case .ready: self.setup = .loading }
                } }
                runtime = LiveDictation(decoder: models.decoder, reviewer: models.reviewer) { [weak self] id, event in self?.receive(id, event) }; setup = .ready; diagnostics.mark(attempt, .model, .succeeded); refreshPermissions()
            } catch { diagnostics.mark(attempt, .model, .failed, reason: DiagnosticReason(error)); setup = .failed(failureText(error)); openSetup() }
        }
    }
    private func registerKeys() throws {
        if keys == nil { keys = try GlobalHotkey(); keys?.action = { [weak self] key, press, time in self?.key(key, pressed: press, at: time) } }
    }
    func refreshPermissions() {
        if session == nil {
            let active = InputSourceSetup.selected && helperHash.map { hash in
                (try? CompositionSocket.client(helperHash: hash).request(.status)) == .accepted
            } == true
            if active != sourceActive { sourceActive = active }
        }
        let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, ax = AXIsProcessTrusted()
        if mic != microphoneAllowed { microphoneAllowed = mic }; if ax != axAllowed { axAllowed = ax }
        if ready && !recordingShortcut && !saving && assigned == nil {
            do { try registerKeys(); try keys?.set(prefs.hotkey); assigned = prefs.hotkey; message = "" } catch { message = error.localizedDescription }
        } else if !ready && assigned != nil { cancel(); keys?.suspend(); assigned = nil; down = false }
    }
    func allowMic() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { Task { _ = await Microphone.requestPermission(); refreshPermissions() } }
        else { openSystem("com.apple.preference.security?Privacy_Microphone") }
    }
    func openSystem(_ pane: String) { if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) } }
    func chooseFloating(_ value: Bool) { floatingChosen = value; UserDefaults.standard.set(value, forKey: "floatingWithoutInputSource") }
    func installSource() {
        do { try InputSourceSetup.install(); message = "Aguardando confirmação da fonte de entrada…"; refreshPermissions() }
        catch { report(error); openSystem("com.apple.Keyboard-Settings.extension") }
    }
    private func key(_ key: UInt32, pressed: Bool, at time: Double) {
        if key == 2 { if pressed { cancel() }; return }
        if !pressed { down = false; if let session { indicator.beginProcessing(); runtime?.release(id: session, at: time) }; return }
        guard !down else { return }; down = true
        guard ready, session == nil, !recovering, let runtime else { return }
        let front = NSWorkspace.shared.frontmostApplication
        let id = UUID(); diagnostics.mark(id, .target, .started, editor: front?.bundleIdentifier.flatMap(EditorIdentifier.init(rawValue:)))
        do {
            let pin = try FocusTarget(front: front, preview: prefs.previewEnabled && !floatingChosen, helperHash: helperHash)
            let context: String?
            if prefs.reviewerEnabled { context = try pin.reviewContext() }
            else { try pin.validate(); context = nil }
            try keys?.armEscape()
            diagnostics.mark(id, .target, .succeeded)
            session = id; target = pin; failureID = nil
            guard runtime.press(id: id, target: pin.target, previewEnabled: prefs.previewEnabled, reviewerEnabled: prefs.reviewerEnabled, vocabulary: Vocabulary(personal: personal), microphoneID: prefs.microphoneID, context: context, at: time) != nil else { pin.cancel(); finish(); return }
            guard session == id else { return }; indicator.start()
            focusTimer = Timer.scheduledTimer(withTimeInterval: 0.22, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.checkFocus() } }
        } catch { diagnostics.mark(id, .target, .failed, reason: DiagnosticReason(error)); diagnostics.end(id); report(error) }
    }
    private func cancel() {
        guard let id = session else { return }; runtime?.cancel(id: id)
        if session == id { target?.cancel(); finish() }
    }
    private func finish() { if let session { diagnostics.end(session) }; target = nil; session = nil; focusTimer?.invalidate(); focusTimer = nil; keys?.disarmEscape(); indicator.stop() }
    private func receive(_ id: UUID, _ event: DictationEvent) {
        if case let .failure(error) = event, session == id || failureID == id {
            if let recording = error as? PendingRecording { pendingRecordings.append(recording) }
            report(error); failureID = nil; return
        }
        guard session == id, let target else { return }
        switch event {
        case let .milestone(point): diagnostics.receive(id, point)
        case .failure: break
        case let .input(_, fallback): if fallback && down { indicator.message("Usando o microfone padrão do Mac") }
        case let .level(value): indicator.level(value)
        case let .delivery(effects, timing):
            var notice: String?
            do {
                for effect in effects {
                    switch effect {
                    case let .updateField(delta, tail):
                        try target.updateField(delta, tail); DeliveryTrace.point(timing.reviewedPreview ? "reviewed-field-ack" : "live-field-ack", timing)
                    case let .finishField(tail):
                        try diagnostics.inserting(id) { try target.updateField(tail, "") }; DeliveryTrace.point("final-field-ack", timing)
                    case .cancelField:
                        do { try target.updateField("", "") } catch {
                            diagnostics.mark(id, .preview, .failed, reason: .previewRemoval)
                            notice = "O trecho recente foi mantido. Confira o campo."
                        }
                    case let .compose(delta, tail):
                        if try target.compose(delta, tail, final: false) == .firstMarkIgnored {
                            guard runtime?.useFloatingPreview(id: id) == true else { throw AppIssue.delivery }
                            if down { indicator.preview = tail.split(whereSeparator: \.isWhitespace).suffix(6).joined(separator: " "); DeliveryTrace.point("floating-view-model", timing) }
                        } else { DeliveryTrace.point("marked-ack", timing) }
                    case let .finishMarked(tail): try diagnostics.inserting(id) { _ = try target.compose(tail, "", final: true) }; DeliveryTrace.point("final-marked-ack", timing)
                    case .cancelMarked: if !target.cancel() { diagnostics.mark(id, .preview, .failed, reason: .previewRemoval); notice = "O editor não confirmou a remoção da prévia. Confira o campo." }
                    case let .floatingPreview(words): try target.validate(); if down { indicator.preview = words; DeliveryTrace.point("floating-view-model", timing) }
                    case let .insertFinal(words): try diagnostics.inserting(id) { try target.insert(words) }; DeliveryTrace.point("final-field-ack", timing)
                    case let .clipboard(words, note): try diagnostics.inserting(id, result: .clipboard) { try target.validate(); try Self.copyText(words) }; DeliveryTrace.point("final-clipboard-ack", timing); notice = note
                    case let .record(completion):
                        saveCompletion(completion)
                    case .ended: failureID = id; finish(); if let notice { indicator.message(notice) }
                    }
                }
            } catch {
                if !effects.contains(.ended) { diagnostics.mark(id, .preview, .failed, reason: DiagnosticReason(error)) }
                target.cancel(); cancel(); report(error)
                // A rejected final insert must not be retried in the editor, but
                // the completed transcript is still useful independently of delivery.
                for case .record(let completion) in effects { saveCompletion(completion, deliveryFailed: true) }
            }
        }
    }
    private func saveCompletion(_ completion: CompletedDictation, deliveryFailed: Bool = false) {
        guard let store else { return }
        writes.enqueue { [self] in
            do {
                try await store.record(completion); history = try await store.history()
                if deliveryFailed {
                    message = "A entrega não foi confirmada. O texto completo está no Histórico."
                    indicator.message(message, seconds: 4)
                }
            } catch { report(error) }
        }
    }
    private static func copyText(_ text: String) throws {
        let board = NSPasteboard.general; board.clearContents(); guard board.setString(text, forType: .string) else { throw AppIssue.clipboard }
    }
    func copy(_ text: String) { do { try Self.copyText(text); indicator.message("Texto copiado", seconds: 1.5) } catch { report(error) } }
    @objc private func recoverRecording() {
        guard !recovering, session == nil, let recording = pendingRecordings.first, let store else { return }
        recovering = true
        writes.enqueue { [self] in
            defer { recovering = false }
            do {
                let completion = try await recording.transcribe()
                try await store.record(completion); history = try await store.history()
                pendingRecordings.removeFirst(); indicator.message("Ditado recuperado no Histórico")
            } catch {
                message = "A recuperação falhou. O áudio continua na memória para outra tentativa."
                indicator.message(message, seconds: 4)
            }
        }
    }
    @objc private func exportRecording() {
        guard !recovering, session == nil, let recording = pendingRecordings.first else { return }
        recovering = true
        let panel = NSSavePanel(); panel.allowedContentTypes = [.wav]; panel.nameFieldStringValue = "Ditado.wav"
        guard panel.runModal() == .OK, let url = panel.url else { recovering = false; return }
        writes.enqueue { [self] in
            defer { recovering = false }
            do {
                try await recording.exportWAV(to: url); pendingRecordings.removeFirst()
                indicator.message("Áudio salvo")
            } catch { report(error) }
        }
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems(); menu.addItem(withTitle: "Flying Parrot", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: ready && assigned != nil ? "Pronto para ditar offline" : "Configurar ditado…", action: ready && assigned != nil ? nil : #selector(openSetup), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Segure \(shortcutLabel) para falar", action: nil, keyEquivalent: ""); menu.addItem(.separator())
        if !pendingRecordings.isEmpty {
            menu.addItem(withTitle: recovering ? "Recuperando ditado…" : "Recuperar ditado no Histórico (\(pendingRecordings.count))",
                         action: !recovering && session == nil ? #selector(recoverRecording) : nil, keyEquivalent: "").target = self
            menu.addItem(withTitle: "Salvar áudio pendente como WAV…", action: !recovering && session == nil ? #selector(exportRecording) : nil, keyEquivalent: "").target = self
        }
        for (title, action, key) in [("Histórico", #selector(openHistory), ""), ("Configurações…", #selector(openPreferences), ","), (prefs.hideDockIcon ? "Mostrar ícone do Dock" : "Ocultar ícone do Dock", #selector(toggleDock), "")] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: key).target = self
        }; menu.addItem(.separator()); menu.addItem(withTitle: "Encerrar Flying Parrot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }
    private func window<V: View>(_ title: String, minimumSize: NSSize? = nil, content: V) -> NSWindow {
        let host = NSHostingView(rootView: content)
        let size = minimumSize ?? host.fittingSize
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if minimumSize != nil { style.insert(.resizable) }
        let w = NSWindow(contentRect: .init(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        w.title = title; w.contentView = host; w.setContentSize(size)
        if let minimumSize { w.contentMinSize = minimumSize }
        w.isReleasedWhenClosed = false; w.delegate = self; w.center(); return w
    }
    @objc func openSetup() { if onboarding == nil { onboarding = window("Flying Parrot", content: SetupView(model: self)) }; NSApp.activate(ignoringOtherApps: true); onboarding?.makeKeyAndOrderFront(nil) }
    @objc func openHistory() { page = .history; showSettings() }
    @objc func openPreferences() { page = .dictation; showSettings() }
    private func showSettings() { microphones = Microphone.available(); if settings == nil { settings = window("Flying Parrot", minimumSize: .init(width: 744, height: 482), content: PreferencesView(model: self)) }; NSApp.activate(ignoringOtherApps: true); settings?.makeKeyAndOrderFront(nil) }
    func refreshDevices() { microphones = Microphone.available() }
    @objc func toggleDock() { changePrefs { $0.hideDockIcon.toggle() } }
    private func applyDock() { NSApp.setActivationPolicy(prefs.hideDockIcon ? .accessory : .regular) }
    func changePrefs(_ edit: (inout Preferences) -> Void) {
        guard loaded, let store, !saving else { return }; var next = prefs; edit(&next); saving = true
        Task { do { try await store.savePreferences(next); prefs = next; applyDock() } catch { report(error) }; saving = false; refreshPermissions() }
    }
    func recordShortcut() {
        guard loaded, !saving, !recordingShortcut, !down else { return }; recordingShortcut = true; keys?.suspend(); assigned = nil
        var capture = HotkeyCapture()
        recorder = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self, self.settings?.isKeyWindow == true else { return event }
            let input: HotkeyCapture.Event
            switch event.type {
            case .keyDown:
                if event.keyCode == 53 { self.endRecorder(); return nil }
                input = .keyDown(event.keyCode, isRepeat: event.isARepeat)
            case .keyUp: input = .keyUp(event.keyCode)
            case .flagsChanged: input = .modifiersChanged
            default: return event
            }
            let mods = event.modifierFlags.hotkeyModifiers
            if let key = capture.handle(input, modifiers: mods) {
                do {
                    try self.registerKeys(); try self.keys?.set(key); self.keys?.suspend()
                    self.changePrefs { $0.hotkey = key }; self.endRecorder(refresh: false)
                } catch { self.message = AppIssue.hotkey.localizedDescription }
            }
            return event.type == .flagsChanged ? event : nil
        }
    }
    func endRecorder(refresh: Bool = true) { if let recorder { NSEvent.removeMonitor(recorder); self.recorder = nil }; recordingShortcut = false; if refresh { refreshPermissions() } }
    func saveWords(_ entries: [VocabularyEntry]) {
        guard loaded, let store, !saving else { return }; saving = true
        Task { defer { saving = false }; do { try await store.savePersonalVocabulary(entries); personal = entries } catch { report(error) } }
    }
    func erase(_ id: UUID?) {
        guard let store, !saving else { return }; saving = true
        Task { defer { saving = false }; do { if let id { try await store.deleteHistoryEntry(id: id) } else { try await store.clearHistory() }; history = try await store.history() } catch { report(error) } }
    }
}
