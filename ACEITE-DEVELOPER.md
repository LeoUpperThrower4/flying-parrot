# Aceite — Configurações → Developer · spec v2

Referência: [SPEC-DEVELOPER.md](SPEC-DEVELOPER.md), base original `3d21e88`. A v2 partiu da implementação v1 já presente na árvore de trabalho, sem substituir os demais ajustes locais de release. Resultado: implementação e testes automatizados verificados; aceite interativo em outro editor pendente.

## Evidência reproduzível

```sh
swift test --jobs 2 --filter DeveloperDiagnosticsTests
swift test --jobs 2
# Para repetir o empacotamento, escolha um caminho de .app que ainda não exista:
sh Scripts/build-app.sh 'dist/repeticao/Flying Parrot.app'
sh Scripts/check-app.sh 'dist/repeticao/Flying Parrot.app'
```

Na execução local, os seis testes em `Tests/FlyingParrotAppTests/DeveloperDiagnosticsTests.swift` passaram. Na suíte inteira: 59 passaram, seis ensaios acústicos opcionais ignorados, nenhuma falha. O bundle verificado por `check-app.sh` foi `dist/developer-v2/Flying Parrot.app`; a versão anterior não foi substituída.

| ID | Resultado observado | Evidência e limite |
| --- | --- | --- |
| DEV-1 | Duas sessões gravadas sem leitura prévia foram recuperadas em ordem decrescente por uma nova instância, depois de drenar as escritas. | `testSessionsSurviveReopenWithoutOpeningDeveloperOrPersistingContent`; reabriu o diretório, não o processo gráfico. |
| DEV-2 | As duas sessões tinham captura e transcrição concluídas com duração. Na inserção, uma leitura do campo confirmou o texto e a outra o rejeitou; só a última etapa divergiu. | Mesmo teste: `LiveDictation` e `PlainInsertion` reais, áudio, hipótese e respostas do campo simulados. `DeveloperPage` mostra o resultado de cada etapa, não o resultado da sessão inteira em todas as linhas. |
| DEV-3 | A consulta de sessões retornou só os dois ditados; a de eventos gerais, só preparo do modelo e inicialização. | Mesmo teste, com eventos gerais injetados. `Sources/FlyingParrotApp/Views.swift` mantém a tela Histórico ligada ao histórico de texto, não ao diário técnico. Apresentação no app instalado a confirmar. |
| DEV-4 | Os quatro arquivos continham apenas identificador, data, tipo e etapas (etapa, resultado, duração e motivo opcionais); nenhuma das sentinelas do ditado/campo apareceu, inclusive na falha. | Mesmo teste inspeciona cada JSON. `Sources/FlyingParrotApp/DeveloperPage.swift` formata datas, durações e rótulos fechados; `Views.swift` não exibe a mensagem livre do controlador nessa aba. Verificação da tela por inspeção de código, não por captura visual. |
| DEV-5 | Abaixo de 1 KB, o registro mais velho que sete dias foi removido do disco na reabertura. O registro com exatamente sete dias permaneceu e foi removido um segundo depois. | `testSevenDayCutoffPrunesDiskOnReopenEvenFarBelowCap`, relógio controlado. |
| DEV-6 | Com dois arquivos recentes totalizando exatamente 50.000.000 bytes, ambos permaneceram. A gravação seguinte removeu o mais antigo e preservou o intermediário e o novo, dentro do teto. | `testRealByteLimitEvictsOldestFirstBeforeSevenDays`, contagem dos bytes reais em disco; preenchimento com espaços válidos em JSON. |
| DEV-7 | O identificador de TextEdit persistiu após reabrir; caminho e título foram rejeitados. O JSON v1 continuou legível sem editor inventado. | `testEditorReasonAndUserObservationRemainIndependentAfterReopen` e `testV1SessionStillLoadsWithoutInventingContext`. O app de produção usa o `bundleIdentifier` da mesma aplicação usada para fixar o alvo. |
| DEV-8 | A confirmação divergente produziu `readback`; a recusa de escrita, `writeRefused`; a interrupção de captura, `interrupted`. O erro sem classificação produziu `unknown` sem persistir domínio ou descrição. | `testSessionsSurviveReopenWithoutOpeningDeveloperOrPersistingContent` e `testFailureReasonsDoNotPersistFreeFormErrors`. |
| DEV-9 | O sintoma “texto incorreto” persistiu com inserção bem-sucedida. Remover a anotação preservou a data e as etapas, mesmo com uma cópia desatualizada da sessão. | `testEditorReasonAndUserObservationRemainIndependentAfterReopen`; alterar pelo seletor na UI ainda requer ensaio manual. |

## Ensaio manual restante

1. No Mac com a nova versão, microfone e Acessibilidade autorizados, dite em um editor **sem visitar Developer**. Anote o horário; encerre e reabra o app. Em **Configurações → Developer**, abra a sessão daquele horário e confira as etapas, durações e resultados.
2. Compare com uma sessão em que o editor rejeite a **entrega final**, sem mudar o foco antes da transcrição: espera-se **Transcrição · OK** e **Inserção · Falhou**. Cancelar com Esc ou perder o foco antes da entrega não testa essa condição.
3. Confira **Eventos gerais** para inicialização/preparo e **Histórico** para o texto. Use uma frase de teste identificável: ela não deve aparecer na aba Developer nem em `~/Library/Application Support/FlyingParrot/Diagnostics/`.
4. Confira o app de destino, o motivo abaixo da etapa com falha e, em uma sessão bem-sucedida, marque **O texto saiu incorreto**. Reabra, confira a marcação e escolha **Não informado** para removê-la.

Não foi encerrada a instância de Flying Parrot já em uso no Mac, nem foram alteradas permissões ou campos de outro app para simular este ensaio.
