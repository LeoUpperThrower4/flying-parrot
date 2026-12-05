import SwiftUI
import FlyingParrotCore
import FlyingParrotRuntime

private let actionGreen = Color(red: 0.09, green: 0.45, blue: 0.30)
private func pronKey(_ phrase: String) -> String { phrase.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased() }
struct Heading: View {
    let title: String, caption: String
    var body: some View { VStack(alignment: .leading, spacing: 6) { Text(title).font(.system(size: 22, weight: .semibold)); Text(caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } }
}
private struct ActionRow<Control: View>: View {
    let title: String, note: String; @ViewBuilder var control: () -> Control
    var body: some View { HStack(spacing: 12) { VStack(alignment: .leading, spacing: 4) { Text(title).fontWeight(.medium); if !note.isEmpty { Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } }; Spacer(minLength: 8); control() }.padding(.vertical, 7) }
}
struct SetupView: View {
    @ObservedObject var model: AppController
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch model.setup {
            case .ready:
                Heading(title: model.ready ? "Tudo pronto para ditar" : "Ative o ditado", caption: "Whisper e Gemma 4 instalados. Transcrição e revisão funcionam sem internet.")
                VStack(spacing: 0) {
                    ActionRow(title: "Microfone", note: "Captura a fala enquanto você segura o atalho.") { if model.microphoneAllowed { allowed } else { Button("Permitir", action: model.allowMic) } }; Divider()
                    ActionRow(title: "Acessibilidade", note: "Insere o ditado no campo em que está o cursor.") { if model.axAllowed { allowed } else { Button("Abrir Ajustes") { model.openSystem("com.apple.preference.security?Privacy_Accessibility") } } }
                }
                if model.prefs.previewEnabled {
                    Text(model.sourceHint).font(.callout)
                }
                Divider(); VStack(alignment: .leading, spacing: 5) { Text("Como ditar").fontWeight(.semibold); Text("Segure \(model.shortcutLabel), fale e solte para finalizar.") }
                HStack { Text("Esc cancela a parte provisória.").font(.callout).foregroundStyle(.secondary); Spacer(); Button("Configurar ditado…", action: model.openPreferences) }
            case let .failed(reason):
                Heading(title: "Preparo interrompido", caption: "O Whisper reconhece a fala e o Gemma 4 revisa o ditado neste Mac. Confira a conexão e o espaço disponível neste Mac.")
                Divider(); Text(reason).foregroundStyle(.secondary).textSelection(.enabled); Button("Tentar novamente", action: model.retrySetup).buttonStyle(.borderedProminent)
            default:
                Heading(title: "Ditado local no Mac", caption: "Vamos baixar o Whisper para transcrever e o Gemma 4 para revisar (3 GB no total). Sua voz e seu texto ficam neste Mac.")
                Divider(); VStack(alignment: .leading, spacing: 10) {
                    switch model.setup {
                    case let .progress(n,total): HStack { Text("Baixando \(model.preparingModel)").fontWeight(.medium); Spacer(); Text("\(Int(Double(n) * 100 / Double(max(1,total))))%").monospacedDigit() }; ProgressView(value: Double(n), total: Double(total))
                    case .verifying: busy("Verificando a integridade do modelo…")
                    case .loading: busy("Preparando \(model.preparingModel)…")
                    default: busy("Conferindo o modelo neste Mac…")
                    }
                }; Text("Assim que os modelos estiverem prontos, permita o acesso ao microfone e ao campo de texto.").foregroundStyle(.secondary)
            }
            if !model.message.isEmpty { Text(model.message).foregroundStyle(.red).font(.callout).lineLimit(3) }
        }.padding(28).frame(width: 474, alignment: .leading).fixedSize(horizontal: false, vertical: true).tint(actionGreen)
    }
    private var allowed: some View { Label("Permitido", systemImage: "checkmark").foregroundStyle(actionGreen).font(.callout) }
    private func busy(_ label: String) -> some View { HStack(spacing: 10) { ProgressView().controlSize(.small); Text(label) } }
}

struct PreferencesView: View {
    @ObservedObject var model: AppController
    @State private var pronunciation = ""
    @State private var spelling = ""
    @State private var confirmClear = false
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Configurações").font(.callout).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.bottom, 9)
                ForEach(SectionPage.allCases, id: \.self) { page in Button { model.endRecorder(); model.page = page } label: {
                    Text(page.rawValue).fontWeight(model.page == page ? .semibold : .regular).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 7)
                        .background(model.page == page ? actionGreen.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain) }; Spacer()
            }.padding(.horizontal, 10).padding(.vertical, 24).frame(width: 154).background(.quaternary.opacity(0.55))
            Divider()
            ScrollView { VStack(alignment: .leading, spacing: 19) {
                switch model.page { case .dictation: dictation; case .vocabulary: words; case .history: log; case .developer: DeveloperPage(journal: model.diagnostics) }
                if model.page != .developer && !model.message.isEmpty { Text(model.message).font(.callout).foregroundStyle(.red) }
            }.padding(26).frame(maxWidth: .infinity, alignment: .leading) }
        }.tint(actionGreen).alert("Limpar todo o histórico?", isPresented: $confirmClear) {
            Button("Cancelar", role: .cancel) {}; Button("Limpar histórico", role: .destructive) { model.erase(nil) }
        } message: { Text("As transcrições serão removidas deste Mac. Não é possível desfazer esta ação.") }
    }
    @ViewBuilder private var dictation: some View {
        Heading(title: "Ditado", caption: "Escolha como iniciar o ditado e acompanhar a fala.")
        VStack(spacing: 0) {
            ActionRow(title: "Atalho", note: model.recordingShortcut ? "Combine ⌃, ⌥, ⇧ ou ⌘, com ou sem outra tecla. Solte para salvar. Esc cancela." : "Segure para falar. Solte para finalizar.") {
                if model.recordingShortcut { Button("Cancelar") { model.endRecorder() } } else { Text(model.shortcutLabel).font(.system(.body, design: .monospaced)); Button("Alterar…", action: model.recordShortcut) }
            }; Divider()
            ActionRow(title: "Microfone", note: "Padrão acompanha o macOS.") {
                Picker("Microfone", selection: Binding(get: { model.prefs.microphoneID ?? "" }, set: { value in model.changePrefs { $0.microphoneID = value.isEmpty ? nil : value } })) {
                    Text("Padrão do sistema").tag(""); ForEach(model.microphones, id: \.id) { Text($0.name).tag($0.id) }
                    if let id = model.prefs.microphoneID, !model.microphones.contains(where: { $0.id == id }) { Text("Entrada indisponível").tag(id) }
                }.labelsHidden().frame(maxWidth: 200)
            }; Divider()
            ActionRow(title: "Revisor", note: "Desative para entregar a transcrição sem revisão pelo Gemma 4.") {
                Toggle("Revisor", isOn: Binding(get: { model.prefs.reviewerEnabled }, set: { value in model.changePrefs { $0.reviewerEnabled = value } })).labelsHidden().toggleStyle(.switch)
            }; Divider()
            ActionRow(title: "Mostrar enquanto falo", note: "Desative para inserir o texto apenas ao soltar o atalho.") {
                Toggle("Mostrar enquanto falo", isOn: Binding(get: { model.prefs.previewEnabled }, set: { value in model.changePrefs { $0.previewEnabled = value } })).labelsHidden().toggleStyle(.switch)
            }
        }.disabled(model.saving).onAppear { model.refreshDevices() }
        Divider()
        if model.prefs.previewEnabled {
            ActionRow(title: "Onde mostrar", note: "Campos compatíveis recebem texto normal. Só as últimas palavras podem mudar.") {
                Picker("Onde mostrar", selection: Binding(get: { model.floatingChosen }, set: model.chooseFloating)) {
                    Text("No cursor").tag(false); Text("Flutuante").tag(true)
                }.labelsHidden()
            }
        }
        VStack(alignment: .leading, spacing: 9) { Text("Compatibilidade").fontWeight(.semibold); Text(model.sourceHint).foregroundStyle(.secondary); Button("Instalar e selecionar fonte", action: model.installSource) }
        Divider(); HStack { VStack(alignment: .leading, spacing: 4) { Text(model.setup == .ready ? "Whisper e Gemma 4 · Disponíveis offline" : "Preparar o ditado local").fontWeight(.medium); Text("Só o texto final fica salvo.").foregroundStyle(.secondary) }; Spacer(); Button("Ver estado…", action: model.openSetup) }
    }
    @ViewBuilder private var words: some View {
        Heading(title: "Vocabulário", caption: "Cadastre a pronúncia e a grafia dos termos que você usa.")
        HStack(alignment: .bottom, spacing: 9) {
            VStack(alignment: .leading) { Text("Como você fala"); TextField("Parrot kit", text: $pronunciation) }
            VStack(alignment: .leading) { Text("Como deve sair"); TextField("ParrotKit", text: $spelling) }
            Button("Adicionar") {
                let entry = VocabularyEntry(pronunciation: pronunciation.trimmingCharacters(in: .whitespacesAndNewlines), spelling: spelling.trimmingCharacters(in: .whitespacesAndNewlines))
                model.saveWords(model.personal.filter { pronKey($0.pronunciation) != pronKey(pronunciation) } + [entry]); pronunciation = ""; spelling = ""
            }.disabled(pronKey(pronunciation).isEmpty || pronKey(spelling).isEmpty || model.saving)
        }
        VStack(alignment: .leading, spacing: 8) { Text("Pessoal").font(.headline); if model.personal.isEmpty { Text("Nenhum termo pessoal ainda.").foregroundStyle(.secondary) } else {
            ForEach(Array(model.personal.enumerated()), id: \.offset) { i, entry in row(entry, note: nil) { model.saveWords(model.personal.enumerated().filter { $0.offset != i }.map(\.element)) } }
        } }
        VStack(alignment: .leading, spacing: 8) { Text("Do app").font(.headline); ForEach(Vocabulary.distributed, id: \.pronunciation) { entry in
            row(entry, note: model.personal.contains { pronKey($0.pronunciation) == pronKey(entry.pronunciation) } ? "Substituído pelo pessoal" : nil, remove: nil)
        } }
    }
    private func row(_ entry: VocabularyEntry, note: String?, remove: (() -> Void)?) -> some View {
        VStack(alignment: .leading, spacing: 6) { HStack { Text(entry.pronunciation).frame(maxWidth: .infinity, alignment: .leading); Text(entry.spelling).font(.system(.body, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading)
            if let remove { Button("Remover", action: remove).disabled(model.saving) } }; if let note { Text(note).font(.caption).foregroundStyle(.secondary) }; Divider() }
    }
    @ViewBuilder private var log: some View {
        Heading(title: "Histórico", caption: "As transcrições ficam neste Mac. O áudio não é armazenado.")
        if model.history.isEmpty { Divider(); VStack(alignment: .leading, spacing: 8) { Text("Nenhum ditado ainda").font(.headline); Text("Segure \(model.shortcutLabel), fale e solte. O texto final aparecerá aqui.").foregroundStyle(.secondary) }.padding(.vertical, 14) }
        else {
            ForEach(model.history) { entry in VStack(alignment: .leading, spacing: 8) { Divider(); HStack { Text(entry.completedAt.formatted(.dateTime.day().month().year().hour().minute())).foregroundStyle(.secondary); Spacer(); Button("Copiar") { model.copy(entry.text) }; Button("Apagar", role: .destructive) { model.erase(entry.id) }.disabled(model.saving) }; Text(entry.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) } }
            Button("Limpar histórico…", role: .destructive) { confirmClear = true }.disabled(model.saving)
        }
    }
}
