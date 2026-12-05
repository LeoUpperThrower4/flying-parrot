import Foundation
import FlyingParrotRuntime

/// Accept only an app's bundle identifier, never its window title, path or URL.
struct EditorIdentifier: RawRepresentable, Codable, Equatable {
    let rawValue: String
    init?(rawValue: String) {
        let parts = rawValue.split(separator: ".", omittingEmptySubsequences: false)
        guard rawValue.utf8.count <= 255, parts.count > 1, parts.allSatisfy({ part in
            !part.isEmpty && part.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }) else { return nil }
        self.rawValue = rawValue
    }
}

enum DiagnosticSymptom: String, Codable, CaseIterable {
    case missing, incorrect, misplaced, slow, duplicated
    var title: String {
        switch self {
        case .missing: return "O texto não apareceu"
        case .incorrect: return "O texto saiu incorreto"
        case .misplaced: return "A inserção ficou no lugar errado"
        case .slow: return "A entrega demorou"
        case .duplicated: return "O texto apareceu duplicado"
        }
    }
}

/// Codes describe the observed boundary, not a guess about an editor's internals.
enum DiagnosticReason: String, Codable {
    case focus, secure, shortcut, unconfirmed, writeRefused, readback, caret, clipboard, previewRemoval
    case micPermission, noInput, interrupted, invalidAudio, decoder, modelUnavailable, alignment, backlog
    case space, integrity, download, unknown

    init(_ error: Error) {
        switch error {
        case AppIssue.focus: self = .focus
        case AppIssue.secureField: self = .secure
        case AppIssue.hotkey: self = .shortcut
        case AppIssue.delivery: self = .unconfirmed
        case AppIssue.writeRefused: self = .writeRefused
        case AppIssue.readback: self = .readback
        case AppIssue.caret: self = .caret
        case AppIssue.clipboard: self = .clipboard
        case MicrophoneError.permission: self = .micPermission
        case MicrophoneError.noInput, MicrophoneError.unavailable: self = .noInput
        case MicrophoneError.interrupted: self = .interrupted
        case MicrophoneError.invalidPCM: self = .invalidAudio
        case RecognitionError.decoderFailed: self = .decoder
        case RecognitionError.modelUnavailable, RecognitionError.multilingualModelRequired: self = .modelUnavailable
        case RecognitionError.invalidAlignment: self = .alignment
        case RecognitionError.audioBacklog: self = .backlog
        case ModelInstallError.insufficientSpace: self = .space
        case ModelInstallError.integrity: self = .integrity
        case ModelInstallError.invalidResponse, is URLError: self = .download
        default: self = .unknown
        }
    }
    var title: String {
        switch self {
        case .focus: return "Não foi possível validar o foco ou a seleção original."
        case .secure: return "O campo é protegido."
        case .shortcut: return "Não foi possível registrar o atalho."
        case .unconfirmed: return "O editor não confirmou a entrega."
        case .writeRefused: return "A API de Acessibilidade recusou a escrita."
        case .readback: return "A leitura após a escrita não confirmou a inserção esperada."
        case .caret: return "Não foi possível confirmar a posição final do cursor."
        case .clipboard: return "A área de transferência não aceitou o texto."
        case .previewRemoval: return "O editor não confirmou a remoção da prévia."
        case .micPermission: return "O microfone não está autorizado."
        case .noInput: return "Nenhuma entrada de áudio disponível."
        case .interrupted: return "A captura foi interrompida."
        case .invalidAudio: return "A captura recebeu formato ou tempo de áudio inválido."
        case .decoder: return "O reconhecedor local não concluiu a decodificação."
        case .modelUnavailable: return "O modelo está indisponível ou é incompatível."
        case .alignment: return "O alinhamento de palavras é inválido."
        case .backlog: return "O reconhecimento não acompanhou a captura."
        case .space: return "Espaço insuficiente para o modelo."
        case .integrity: return "O modelo não passou na verificação de integridade."
        case .download: return "Não foi possível obter o modelo."
        case .unknown: return "Motivo não identificado."
        }
    }
}
