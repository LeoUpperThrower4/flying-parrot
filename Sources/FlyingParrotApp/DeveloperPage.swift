import SwiftUI

extension DiagnosticStage {
    var title: String {
        switch self {
        case .target: return "Preparação do campo"
        case .capture: return "Captura"
        case .transcription: return "Transcrição"
        case .insertion: return "Inserção"
        case .preview: return "Prévia no editor"
        case .focus: return "Verificação de foco"
        case .launch: return "Inicialização do app"
        case .model: return "Preparo do modelo"
        }
    }
}
extension DiagnosticResult {
    func title(for stage: DiagnosticStage) -> String {
        switch self {
        case .started: return "Início registrado"
        case .succeeded: return stage == .insertion ? "Confirmada" : "OK"
        case .failed: return "Falhou"
        case .cancelled: return "Cancelada"
        case .empty: return stage == .capture ? "Sem áudio" : "Sem texto"
        case .clipboard: return "Área de transferência"
        }
    }
}

struct DeveloperPage: View {
    @ObservedObject var journal: DeveloperDiagnostics
    @State private var kind = DiagnosticRecord.Kind.session
    @State private var count = 30
    @State private var rows = [DiagnosticRecord]()
    @State private var more = false
    @State private var loading = true
    @State private var failed = false
    private struct Query: Equatable { let revision: Int, count: Int, kind: DiagnosticRecord.Kind }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Heading(title: "Developer", caption: "Consulte o que aconteceu neste Mac. Os registros não contêm áudio nem texto e ficam aqui por até 7 dias, com limite de 50 MB.")
            Picker("Tipo de registro", selection: $kind) {
                Text("Sessões de ditado").tag(DiagnosticRecord.Kind.session)
                Text("Eventos gerais").tag(DiagnosticRecord.Kind.general)
            }.pickerStyle(.segmented)
            if journal.writeFailed { Text("Não foi possível salvar ou limpar alguns registros locais.").foregroundStyle(.secondary) }
            if failed {
                Text("Não foi possível ler os registros locais.")
            } else if loading {
                ProgressView().controlSize(.small)
            } else if rows.isEmpty {
                Text(kind == .session ? "Nenhuma sessão neste período. Ao usar o atalho, procure o horário do ditado aqui." : "Nenhum evento geral neste período.").foregroundStyle(.secondary)
            } else {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(rows) { row in
                        if row.kind == .session {
                            DisclosureGroup {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("App de destino: \(row.editor?.rawValue ?? "não identificado")").font(.callout).foregroundStyle(.secondary)
                                    ForEach(row.steps, id: \.stage) { step in stepLine(step) }
                                    Picker("O que você observou?", selection: Binding(get: { row.symptom }, set: { journal.annotate(row, with: $0) })) {
                                        Text("Não informado").tag(nil as DiagnosticSymptom?)
                                        ForEach(DiagnosticSymptom.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                                    }.pickerStyle(.menu)
                                }.padding(.vertical, 6)
                            } label: {
                                HStack { Text(stamp(row)); Spacer(); Text(summary(row)).foregroundStyle(.secondary) }
                            }
                        } else if let step = row.steps.first {
                            VStack(alignment: .leading, spacing: 4) { Text(stamp(row)).font(.callout).foregroundStyle(.secondary); stepLine(step) }
                        }
                        Divider()
                    }
                    if more { Button("Mostrar registros anteriores") { count += 30 } }
                }
            }
        }
        .onChange(of: kind) { _ in loading = true; count = 30 }
        .task(id: Query(revision: journal.revision, count: count, kind: kind)) {
            do {
                let records = try await journal.latest(kind, count: count + 1)
                guard !Task.isCancelled else { return }
                rows = Array(records.prefix(count)); more = records.count > count; failed = false
            } catch { guard !Task.isCancelled else { return }; failed = true }
            loading = false
        }
    }
    private func stamp(_ row: DiagnosticRecord) -> String { row.date.formatted(date: .abbreviated, time: .standard) }
    private func summary(_ row: DiagnosticRecord) -> String {
        guard let step = row.steps.first(where: { $0.result == .failed }) ?? row.steps.last else { return "" }
        return "\(step.stage.title) · \(step.result.title(for: step.stage))"
    }
    private func stepLine(_ step: DiagnosticStep) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                Text(step.stage.title); Spacer(); Text(step.result.title(for: step.stage))
                if let ms = step.milliseconds { Text("\(ms) ms").monospacedDigit().foregroundStyle(.secondary) }
            }
            if step.result == .failed { Text((step.reason ?? .unknown).title).font(.callout).foregroundStyle(.secondary) }
        }.accessibilityElement(children: .combine)
    }
}
