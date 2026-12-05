# Revisão local — resultados do candidato v1

Referência: [SPEC-REVISAO-LOCAL.md v1](../SPEC-REVISAO-LOCAL.md), SHA-256 `047eee0374569ebad70998da2a57704e5eb5a7197e671a7e88ba09aa4a288708`. Partida: `d414812c6bd6cbb02ffee3725b592e4fb29df1cc`, apenas a spec não rastreada. A diferença é o preparo do segundo modelo, o revisor local empacotado, a revisão por frase/no fim da pressão, sua integração ao campo/histórico e os testes. Não foi feita publicação de release.

**Condição do ensaio:** Apple M5, macOS 27.2.1 (26B131), Whisper small Q5_1 multilíngue / whisper.cpp v1.7.6 e Gemma 4 E2B IT Q4_0 / llama.cpp b13019. Identificadores e hashes dos pesos em [RUNTIME.md](../RUNTIME.md). **Aceite global em aberto:** não houve ensaio no M1.

### O que cada ensaio prova

- **Pipeline:** [SyntheticSpeechTests.testLocalSpeechThroughReviewerToEditor](../Tests/FlyingParrotRuntimeTests/SyntheticSpeechTests.swift) usa o preparo de produção, PCM sintetizado por voz local, os dois motores reais e inserção em `NSTextView`. No teste offline o bloqueio de rede é do processo e seus filhos, não do Wi-Fi do sistema. Não simula a primeira abertura pelo Finder, a concessão de permissões nem o microfone físico.
- **Campo:** [ReviewedFieldTests](../Tests/FlyingParrotAppTests/ReviewedFieldTests.swift) usa hipóteses conhecidas, o núcleo de sessão, respostas retidas/controladas, o escritor de campo em `NSTextView` e os estados do indicador real. Confere o texto **no destino** e o registro final. São observações em processo, não automação AX em aplicativo externo nem filmagem da animação.
- **Qualidade:** [ReviewQualityTests](../Tests/FlyingParrotRuntimeTests/ReviewQualityTests.swift) passa transcrições conhecidas diretamente à revisão final real. Lê o resultado do editor nos caminhos de cursor e flutuante (dez inserções). O teste não atribui uma correção do Whisper ao Gemma. Logs de laboratório nesta máquina em `.build/review-lab/`; comandos abaixo para reproduzir.

| ID | Resultado observado | Evidência |
| --- | --- | --- |
| REV-01 | Diretório vazio: download, verificação e carga dos dois modelos; primeiro ditado entregue revisado, sem ativação. Verificado no preparo e ditado integrados, não na interface do onboarding. | Pipeline; `clean-final.log` |
| REV-02 | Com rede negada, modelos existentes passaram de verificação a prontos. Whisper produziu “I got you. Eu acho que a gente podia testar isso amanhã.”; Gemma entregou ao editor “Eu acho que a gente podia testar isso amanhã.” | Pipeline; `offline-final.log` com o helper do pacote final |
| REV-03 | Antes de liberar a resposta o campo já continha “faltou com texto para entender a decisão”; ainda durante a pressão passou a “Faltou contexto para entender a decisão.”, uma única vez no campo. | Campo: `testPauseContinuationAndObsoleteResponse` |
| REV-04 | Três novas janelas sem mudança mantiveram “faltou com texto” provisório. A continuação permitiu corrigir o início; a resposta da hipótese curta foi ignorada. | Mesmo teste |
| REV-05 | A partir de “depois”, o prefixo “Faltou contexto para entender a decisão.” ficou idêntico, inclusive no final “Depois volto.”. Noutro ensaio, a resposta tardia da primeira frase também não alterou o prefixo. | Campo: teste anterior e `testFirstSentenceLateAndSilentFallbackInBothModes` |
| REV-06 | Prévia no indicador e nada inserido no campo durante a pressão. A solicitação final continha “faltou com texto para entender a decisão. vou perguntar”; inserção única “Faltou contexto para entender a decisão. Vou perguntar.” | Campo: `testFloatingWholeResponseAndUnreadableField` e teste de fallback |
| REV-07 | Nos dois modos: “faltou com texto para entender a decisão” → “Faltou contexto para entender a decisão.”; “mande o slide com texto e imagem” → “Mande o slide com texto e imagem.” | Qualidade; `quality.log` |
| REV-08 | Nos dois modos, “ahn eu acho que a gente podia talvez testar isso amanhã” → “Eu acho que a gente podia talvez testar isso amanhã.” | Qualidade; `quality.log` |
| REV-09 | Nos dois modos: “Para amanhã preciso fazer três coisas: revisar o PR, testar o login e publicar a versão.”, um parágrafo. | Qualidade; `quality.log` |
| REV-10 | Nos dois modos, o pedido “Coloca em tópicos” gerou três linhas, nesta ordem: `- Revisar o PR`, `- Testar o login`, `- Publicar a versão`. | Qualidade; `quality.log` |
| REV-11 | Cursor entre “Pista anterior 🪶\n\n‹” e “›\n\nOutra pista.”: os dois lados chegaram juntos como contexto antes da escrita. Os testes comparam o campo inteiro e conservam os vizinhos em ambos os modos. | Campo: `ReviewField`, teste de continuação e teste de fallback; leitura com faixa UTF-16 |
| REV-12 | Sem valor nem contagem legíveis, contexto `nil`; solicitação e entrega continuam. O ensaio de qualidade também usa Gemma real sem contexto. | Campo: `testFloatingWholeResponseAndUnreadableField`; Qualidade |
| REV-13 | Resposta final retida: indicador em `.processing`, sem registro final; ao liberar, entrega revisada e indicador em `.idle`, nos dois modos. | Campo: testes de continuação e de resposta flutuante |
| REV-14 | Erro final nos dois modos: “faltou com texto. vamos revisar” entregue uma vez, prefixo preservado, indicador inativo e aviso vazio. Cancelamento com resposta tardia também não entrega. | Campo: `testFirstSentenceLateAndSilentFallbackInBothModes` e `testCancelWhileFinalIsPending` |
| REV-15 | **Pendente: Apple M1 indisponível.** Não há tempos de prévia/revisão/final em ms no hardware acordado. | Roteiro abaixo |

### Pacote e regressões

- Candidato: `dist/revisao-local-v1/Flying-Parrot-arm64.dmg`, SHA-256 `29b8dc787d30519c8ad566b75e274f23e8a4f65f4a99fbba8c190825877bc44b`. Imagem verificada e montada somente leitura. Assinaturas ad hoc, arquitetura arm64, alvo mínimo 13.3, dependências relativas, avisos e ausência de pesos conferidos no bundle montado; volume desmontado. Logs: `package-v1.log` e `mount.log`. Não houve notarização nem execução em macOS 13.3.
- Suíte completa com todos os modelos habilitados: **74 passaram, 1 falhou**, nenhum ignorado (`suite.log`). A única falha é a limitação acústica de FP-17 [já registrada no projeto](../ACEITE.md): com a pausa curta entre PT e EN, o Whisper retorna “Vuhiv is atu bihihi because the tests are failing.” em vez de “Vou revisar o PR because the tests are failing.” O teste compara o reconhecimento antes do Gemma; não foi afrouxado. Os testes de revisão passaram.

### Reproduzir

Use o app gerado ou, em um checkout sem esse diretório de saída, gere-o com `./package-macos.sh dist/revisao-local-v1`. Para experimentar pelo atalho, siga [APP.md](../APP.md). Para repetir os ensaios em diretório **isolado** (a primeira execução baixa ~3 GB):

```sh
export FP_GEMMA_HELPER="$PWD/dist/revisao-local-v1/Flying Parrot.app/Contents/Helpers/GemmaReview"
export FP_REVIEW_MODELS="$(mktemp -d)"
swift test --filter testLocalSpeechThroughReviewerToEditor
export FP_GEMMA_MODEL="$FP_REVIEW_MODELS/gemma-4-E2B-it-Q4_0.gguf"
export FP_VERIFIED_MODEL="$FP_REVIEW_MODELS/ggml-small-q5_1.bin"
swift test --filter ReviewQualityTests
swift test --filter ReviewedFieldTests
sandbox-exec -p '(version 1)(allow default)(deny network*)' "$(xcrun -f xctest)" \
  -XCTest 'FlyingParrotRuntimeTests.SyntheticSpeechTests/testLocalSpeechThroughReviewerToEditor' \
  .build/debug/FlyingParrotRuntimeTests.xctest
```

**Para fechar REV-15:** num M1 com os pesos prontos, use um editor local e `FLYING_PARROT_TIMING=1` conforme [APP.md](../APP.md). Anote chip, macOS e versões acima. Cronometre separadamente em cada modo: (1) fim da janela de áudio → primeiro frame com a prévia; (2) soltura → confirmação final. No cursor, anote também o frame da substituição ainda provisória. Use `live-field-ack`, `reviewed-field-ack`, `floating-view-model` e `final-field-ack` para correlacionar com frames no mesmo relógio; publicação de estado não é frame visível. Registre ms e incerteza por sessão; não há limite numérico de aprovação. Confira ainda o onboarding real, permissões, atalho e entrega no editor externo. Não use duração de teste no M5 como substituto.
