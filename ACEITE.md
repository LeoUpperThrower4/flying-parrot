# Evidência da v1 — não é um aceite em M1

Nos registros abaixo, `./comando` é o nome histórico do script de empacotamento. Para reproduzir os comandos na árvore atual, use `./package-macos.sh` em seu lugar.

Referência: [SPEC.md](SPEC.md), SHA-256 `88f49017e8423353a858565e65fe75a90f31f4757b695ade740760c148f950a6`. A spec, `skills-lock.json` e os 22 arquivos de `.agents/` conferem com as somas de entrada desta etapa. Não havia revisão Git; não há URL de release, execução de CI nem instalação em Mac limpo. **Nenhuma linha abaixo significa aceite integral da regra nas condições da spec.**

## Candidato para ensaio no M1: `dist/v1-fp17/Flying-Parrot-arm64.dmg`

**A falha histórica foi corrigida para o PCM original, não para toda troca de idioma. FP-17 continua sem aceite.** O candidato com small Q5_1 entrega `Vou revisar o PR. because the tests are failing.` no efeito final do núcleo. Com as mesmas palavras, encurtando apenas a pausa entre as vozes, entrega **`Vuhiv is atu bihihi because the tests are failing.`** Não se exige pausa ou seleção de língua do usuário. Use o novo DMG para o ensaio humano, não `dist/v1-revisado/` (preservado).

### O que mudou e por quê

Apple M5, macOS 27.2.1 (26B131), Swift 6.4.2, Metal. AVSpeechSynthesizer em RAM, vozes compactas `com.apple.voice.compact.pt-BR.Luciana` e `com.apple.voice.compact.en-US.Samantha`, mesmo texto/vozes/ritmo do teste anterior. PT isolado: 28.261 amostras, EN: 26.817, soma: 55.078 a 16 kHz. A voz PT isolada foi identificada como `pt` pelo base (0,976), que errou artigo/sigla; o small acertou sem mudar a síntese. Na mistura, o base detectou `en` tanto na primeira janela (0,753) como na revisão final (0,931). A hipótese **bruta** já perdia o PT: não foi a correção de vocabulário, a junção de timestamps nem falta da sobra final.

O Whisper decide uma língua por chamada. `WhisperDecoder` agora redetecta por trecho quando há pausa interior com fala dos dois lados (limiares e fallback no [runtime](RUNTIME.md)). Não há separador recebido do sintetizador, transcrição de referência, preferência PT/EN nem tradução na implementação. A cauda continua sendo revisada por inteiro: na frase da spec, o avanço 1 do small entrega `Vou revisar o PR. because the test` e o 2 completa o inglês. O texto inclui a pontuação espontânea do modelo; o oráculo original não exige caixa/pontuação. Os offsets das palavras continuam absolutos, sem criar ou descartar amostras. Um corte experimental **no meio** do silêncio gerou `the` com início e fim iguais (13.120 amostras no trecho): não adotado. Corte no fim da pausa; se qualquer trecho apresentar alinhamento inválido, tenta a janela íntegra uma vez, sem aprovar intervalos inválidos.

### Comparação acústica

Cada célula é **efeito `.insertFinal` observado** e tempo de decoder por avanço em ms (`1 / 2` quando há sobra), sem tempo de tela. Referências: PT `Vou revisar o PR`; EN `because the tests are failing`; mista PT→EN concatena as duas; outro conteúdo, EN→PT: `Open the window para sentir o vento` (43.580 amostras). Um contexto novo por frase, mesmo estado acústico nos avanços de cada sessão, sem encoder Core ML separado. Uma passagem por configuração não é benchmark sustentado.

| Pesos / detecção | PT | EN | PT→EN | EN→PT |
| --- | --- | --- | --- | --- |
| base / janela (reprodução) | `Vou revisar um pnr.` 167 | `because the tests are failing.` 152 | `Who gives his out in the movie? Because the tests are failing.` 210 / 153 | `Open the window, para sentir ojinto.` 272 / 143 |
| small Q5_1 / janela | `Vou revisar o PR.` 465 | `because the tests are failing.` 452 | `Vuhiv is atu bihihi, because the tests are failing.` 545 / 466 | `Open the window, para sentir un viento.` 520 / 444 |
| medium Q5_0 / janela | `Vou revisar o UPR.` 1.328 | `Because the tests are failing.` 1.342 | `I'll check the P.R. Because the tests are failing.` 1.351 / 1.438 | `Open the window para sentir o vento.` 1.386 / 1.290 |
| base / após pausa | `Vou revisar um pnr.` 168 | `because the tests are failing.` 151 | `Vou revisar um pn. because the tests are failing.` 314 / 269 | `Open the window. para sentir o vento.` 292 / 260 |
| **small Q5_1 / após pausa** | `Vou revisar o PR.` 463 | `because the tests are failing.` 455 | `Vou revisar o PR. because the tests are failing.` 866 / 854 | `Open the window. para sentir o vento.` 883 / 848 |
| medium Q5_0 / após pausa | `Vou revisar o UPR.` 1.317 | `Because the tests are failing.` 1.309 | `Vou revisar o UPR. Because the tests are failing.` 2.564 / 2.533 | `Open the window. para sentir o vento.` 2.637 / 2.521 |

Escolha para o candidato, **não homologação de modelo M1**: só o small com redetecção preservou todas as palavras nas quatro referências. Custa mais tempo que base mas menos que medium neste chip. Logs: `.build/fp17-{base,small-q5_1,medium-q5_0}.log` e `.build/fp17-final-{base,small-q5_1,medium-q5_0}.log` (o filtro de comparação foi `swift test --jobs 2 --filter 'SyntheticSpeechTests.testPinnedModelPreserves'`, com `FP_VERIFIED_MODEL` para cada peso verificado).

**Limite reproduzido com teste estrito:** a voz PT acaba com ~0,20 s de quietude. Sem trocar palavra/modelo/voz, `testPinnedModelPreservesMixedReferenceWithShortPause` removeu 2.560 amostras finais abaixo do limiar (160 ms). Restaram 52.518 amostras na mistura. Sem pausa distintiva, `en` nas duas janelas: `I will give you that all be a hit because the tests are...` (571 ms), depois `Vuhiv is atu bihihi because the tests are failing.` (466 ms). Mais contexto não recuperou o PT. **O teste está vermelho com pesos**, não foi removido ou marcado como falha esperada. Ruído que esconda pausas, fala rápida, pontuação, custo de múltiplas chamadas em janelas longas e estabilidade dos tempos ainda exigem ensaio. Não orientar o usuário a pausar para passar no teste.

### Integridade, reprodução e pacote

[Árvore HF fixada](https://huggingface.co/ggerganov/whisper.cpp/tree/5359861c739e955e79d9a303bcbc70fb988958b1); [model card MIT na mesma revisão](https://huggingface.co/ggerganov/whisper.cpp/blob/5359861c739e955e79d9a303bcbc70fb988958b1/README.md); licença OpenAI no bundle. Tamanhos e SHA-256 conferidos localmente; candidatos comparados com tamanho/OID LFS dos metadados da revisão. 13 GiB livres no começo, verificado >3 GiB antes de cada candidato adicional, total adicional **729.297.954 bytes**. Staging `mktemp -d` privado removido após o ensaio; sem áudio em disco, microfone, TCC, instalação na conta, publicação ou Git.

| Arquivo GGML multilíngue | Bytes | SHA-256 |
| --- | ---: | --- |
| `ggml-base.bin` | 147.951.465 | `60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe` |
| **`ggml-small-q5_1.bin`** | 190.085.487 | `ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb` |
| `ggml-medium-q5_0.bin` | 539.212.467 | `19fea4b380c3a618ec4723c3eef2eb785ffba0d0538cf43f8f235e7b3b34220f` |

- `swift test --jobs 2`: **39 passaram, 4 acústicos opt-in ignorados**, 0 falhas. Inclui segmentação sem pesos, verificação/reabertura offline e reconciliação de cauda. `.build/fp17-suite.log`.
- Com o small já verificado em staging: `FP_VERIFIED_MODEL="$model_dir/ggml-small-q5_1.bin" swift test --jobs 2 --filter SyntheticSpeechTests`: **4 passaram, 1 falhou** (pausa curta acima). O teste verifica os bytes e o SHA fixados, não baixa. No teste original: carga do modelo para mista 47 ms, inferência 869 / 858 ms, sem pré-carregar o estado C. `.build/fp17-selected.log`.
- `sh Scripts/test-embedded-runtime.sh`; `./comando dist/v1-fp17`; `sh Scripts/test-package.sh dist/v1-fp17/Flying-Parrot-arm64.dmg`; `(cd dist/v1-fp17 && shasum -a 256 -c SHA256SUMS)`: passaram. DMG UDZO, **1.412.513 bytes**, CRC32 `6DECF39D`, SHA-256 `5568f3d19771bff38c6a76e5fb61098f5d686455510a93b6c488c21465399993`. Assinaturas ad hoc strict/deep, links, arm64, minOS e avisos conferidos no volume montado somente leitura; ejetado. Sem pesos no bundle. Logs `.build/fp17-{engine,package,mounted}.log`.

**Menor próxima decisão:** autorizar e executar o ensaio humano no M1 com este candidato: frase mista em ritmo natural, inclusive sem pausa na troca; PT e EN isolados, ao cursor, offline, com as medidas da spec. Se persistir a perda sem pausa, será preciso avaliar detecção de mudança de língua em fala contínua em vez de só fronteiras de silêncio. Não há medida de ACK, quadro visível, fala humana ou latência M1 nesta comparação; nem assinatura montada nem texto do efeito são esses resultados.

## Histórico da revisão independente anterior (candidato com base)

Nesta passada: Apple M5, `df -h .` indicou **13 GiB livres**. Sem pesos locais verificados, sem download grande. Sem Git/remote, publicação, instalação da fonte, alteração de permissões ou abertura do produto. As evidências históricas abaixo continuam identificadas; o artefato desta revisão é **`dist/v1-revisado/Flying-Parrot-arm64.dmg`**, não o DMG de `dist/arm64`.

| Comando na raiz | Resultado observado / registro |
| --- | --- |
| `shasum -a 256 -c .build/originals.sha256` | Originais inalterados (24 OK); `.build/review-originals.log`. |
| `swift test --jobs 2` | 38 passaram: 18 núcleo, 8 composição/app, 12 runtime; mais 2 acústicos opt-in ignorados, 0 falhas. `.build/review-test.log`. Não houve inferência nova com pesos. |
| `sh Scripts/test-embedded-runtime.sh` | Loader relocável recuperou os IDs PT/EN; sem modelo/ditado. `.build/review-engine.log`. |
| `./comando dist/revisao-v1` + `sh Scripts/test-package.sh dist/revisao-v1/Flying-Parrot-arm64.dmg` | Primeira imagem montou, mas `codesign --verify --strict --deep` rejeitou o framework no volume criado por `makehybrid` (Finder information/resource fork); `.build/review-mount.log`. A saída intermediária inválida criada nesta passada foi removida. |
| `./comando dist/v1-revisado` + `sh Scripts/test-package.sh dist/v1-revisado/Flying-Parrot-arm64.dmg` | Após trocar a criação da imagem por `hdiutil create -srcfolder`, release gerado; imagem UDZO **1.410.596 bytes**, CRC32 `F72C5248`, SHA-256 `e9aa92a3305a7fe83e5e6a2351f71f949908812c85398c8bcf6fe38840d42d01`. Verificação de assinatura, arquitetura, links e licenças passou **também no volume montado somente leitura**, depois ejetado. `.build/review-package-final.log`, `.build/review-mount-final.log`. |
| `(cd dist/v1-revisado && shasum -a 256 -c SHA256SUMS)` | `Flying-Parrot-arm64.dmg: OK`. Não equivale a instalação pelo Finder sem Xcode nem a teste de Gatekeeper. |
| Cópia temporária apenas dos fontes (sem `.build`, `dist` e `.git`): `swift test --jobs 2 && sh Scripts/test-embedded-runtime.sh && ./comando && sh Scripts/test-package.sh dist/arm64/Flying-Parrot-arm64.dmg && (cd dist/arm64 && shasum -a 256 -c SHA256SUMS)` | Nova compilação limpa: mesmos 38 passes + 2 skips; montagem e soma OK (`.build/review-clean.log`). A cópia temporária foi removida; a imagem de entrega continua sendo `dist/v1-revisado/`. |

**Bloqueador acústico FP-17:** smoke de carregamento/saída não vazia separado de `testPinnedModelPreservesPortugueseEnglishAndMixedReference` em `Tests/FlyingParrotRuntimeTests/SyntheticSpeechTests.swift`. Este último compara as palavras do efeito final às referências PT, EN e mista, em ordem, sem exigir pontuação/caixa. O teste sem pesos `testFidelityOracleRejectsRecordedMixedLanguageLoss` rejeitou a transcrição ruim histórica; isso valida o critério, **não** melhora o modelo nem mede o cursor. Reavaliar com o modelo local verificado e concluir o protocolo no M1 antes de aceitar. Não foi feita troca especulativa de pesos nem imposta seleção de idioma.

## Ensaios históricos (antes da revisão)

| Ensaio local | O que se observou |
| --- | --- |
| Ambiente | Apple M5 arm64, macOS 27.2.1 (26B131), Xcode 27.2 (27B52), Apple Swift 6.4.2. A entrada desta etapa tinha 4,4 GiB livres (`df -h .`); antes do único download autorizado: 4.598.060 KiB. A disponibilidade do volume oscilou. Não é o M1. |
| Build + suíte sem pesos | Em **cópia só dos fontes**, sem `.build/`, `dist/` ou `.git/`: `swift test --jobs 2`, `sh Scripts/test-embedded-runtime.sh`, `./comando`. **30 passaram** (15 núcleo, 9 runtime, 6 composição/app), 1 acústico opt-in ignorado, 0 falhas. Build de produção das duas partes completou. O probe relocável carregou o whisper embutido e encontrou os idiomas PT/EN, sem carregar pesos. Não é uma abertura do produto pelo Finder. |
| Pacote entregue | `dist/arm64/Flying Parrot.app`, `dist/arm64/Flying-Parrot-arm64.dmg`, `dist/arm64/SHA256SUMS`. Imagem UDZO, HFS+, **1.373.110 bytes**, SHA-256 `54aafc24e9458e37a8e982fda1783db83f21ea032a2c83077fc1d9cdbbfcd02c`. `hdiutil verify` → `VALID` (CRC32 `3946B03F`); soma externa → `OK`. Inspeção no HFS+ convertido sem montar: os conteúdos/modos dos arquivos e os destinos dos links conferiram com o staging (31 arquivos/links contando `Applications`). |
| Assinatura e dependências | `sh Scripts/check-app.sh 'dist/arm64/Flying Parrot.app'` verifica ad hoc/strict/deep, arquitetura e load commands. App, fonte de entrada e motor **somente arm64**, `minos 13.3`; framework via `@executable_path/../Frameworks`, demais dependências de sistema. Licenças no bundle, nenhuma dependência de Homebrew/Xcode/peso empacotado. Isso não executa em macOS 13.3. |
| Limite de montagem | `sh Scripts/test-package.sh dist/arm64/Flying-Parrot-arm64.dmg`: passou a verificação da imagem; **`hdiutil: attach failed - Device not configured`** neste ambiente. O teste exige montagem real e falha se ela não for possível. Não houve montagem, abertura de UI, alteração de TCC/Gatekeeper, instalação da fonte nem comparação interativa com Paper. O workflow exige esse teste antes de criar o rascunho. |

Para reproduzir o ensaio limpo a partir desta árvore sem tocar no original (em um clone limpo basta usar os comandos do README):

```sh
( set -eu
  t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
  tar cf - --exclude=.build --exclude=dist --exclude=.git . | tar xf - -C "$t"
  cd "$t"; swift test --jobs 2; sh Scripts/test-embedded-runtime.sh; ./comando
  (cd dist/arm64 && shasum -a 256 -c SHA256SUMS)
)
```

### Ensaio acústico sintético — houve reconhecimento, mas a frase mista **não** ficou fiel

Um teste separado, **explicitamente habilitado**, usou o único `ggml-base.bin` fixado no [manifesto do runtime](RUNTIME.md): 147.951.465 bytes, SHA-256 `60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe`. `AVSpeechSynthesizer` gerou as metades `Vou revisar o PR` (pt-BR) e `because the tests are failing` (en-US) com as vozes locais. Só PCM em RAM, sem microfone nem arquivo de áudio. 55.078 amostras, mono 16 kHz (3,442 s), apresentadas sem aguardar o relógio de captura. `WhisperDecoder` e `DictationSession` de produção; Metal M5, língua automática, sem tradução, sem encoder Core ML separado. Carga do contexto: 81 ms. O modelo baixado para staging foi removido após o ensaio.

| Avanço | Novas amostras | Tempo dentro do decoder | Hipótese bruta, sem edição |
| --- | ---: | ---: | --- |
| 1 | 40.000 (2,500 s) | 12.618 ms | `Who gives his out of the beard? Because the test...` |
| 2, sobra final | 15.078 (0,942 s) | 160 ms | `Who gives his out in the movie? Because the tests are failing.` |

Efeito `.insertFinal` do núcleo: **`Who gives his out in the movie? Because the tests are failing.`** O motor detectou `en` nas duas janelas. O smoke passou por ter usado pesos reais e produzido texto não vazio; a metade portuguesa foi reconhecida incorretamente. Não houve inserção observada no cursor, rede desligada no sistema, ditado humano, medida da latência visível/final, comparação de modelos ou ensaio M1. O primeiro `decodeMS` inclui inicialização do estado acústico; uma execução não caracteriza desempenho sustentado.

O teste deste histórico usava o base. Para reproduzir **o candidato atual** use o comando do ensaio small acima; o manifesto atual não aceita base como se fosse small.

## Matriz por regra

`Core` = [DictationSessionTests](Tests/FlyingParrotCoreTests/DictationSessionTests.swift), `Store` = [TextStoreTests](Tests/FlyingParrotCoreTests/TextStoreTests.swift), `Live` = [LiveDictationTests](Tests/FlyingParrotRuntimeTests/LiveDictationTests.swift), `Model` = [ModelStoreTests](Tests/FlyingParrotRuntimeTests/ModelStoreTests.swift), `Mark` = [MarkedTransactionTests](Tests/FlyingParrotAppTests/MarkedTransactionTests.swift). As hipóteses em Core/Live são **injetadas**, não são evidência acústica. Mark usa um `NSTextView` real **fora da tela**, não um processo de editor externo.

| ID | Evidência disponível | Falta para aceitar |
| --- | --- | --- |
| FP-01 | Fontes Swift + MIT, app/helper/motor arm64, mínimo declarado e inspecionado 13.3. | Repositório/revisão públicos e executar no M1. |
| FP-02 | DMG/compressão/SHA reais e guia de autorização individual. | Montagem verificada nesta revisão; instalar a partir de release e abrir pelo Finder sem Xcode. |
| FP-03 | Um `./comando` em árvore fonte limpa gerou o app e o DMG. | Clone de revisão e abertura funcional do app. |
| FP-04 | Model verifica progresso, erro, retry, promoção só após hash; UI tem barra. Download real do ensaio foi para staging fora da UI. | Filmar primeira abertura sem modelo, barra avançando e primeiro ditado. |
| FP-05 | Model reabre pesos válidos sem HTTP no teste; decoder rodou com modelo local e PCM sintético. | Desconectar a rede e reabrir o produto, ditar e inserir no editor. |
| FP-06 | Live cobre pacote cruzando key-up nas duas ordens: recorta PCM recebido, refaz cauda decodificada; corte anterior ao prefixo gera `.failure`. | Configurar outro atalho e comprovar no foco externo que só a fala durante a pressão entra. |
| FP-07 | Preparo da fonte no primeiro uso por consentimento + checagem TIS/socket. Core simula cinco avanços e as duas migrações da borda; Mark verifica vizinhos Unicode. | Conta nova sem fonte, consentir e confirmar seleção/conexão; no TextEdit, gravação de ≥5 avanços, inclusive 1º/4º/5º/soltura. |
| FP-08 | Janelas lógicas de 40.000 amostras e sobra; Core reconcilia eco deslocado em ambas as direções e preserva repetição legítima; tempos do decoder acima. | Linha do tempo real M1 da fala à exibição e autocorreção entre trechos mutáveis. |
| FP-09 | Core emite texto, aviso exato e registro no caminho `.noField`. | Foco não editável, conferir aviso, conteúdo colado e histórico do sistema real. |
| FP-10 | Core cobre três cancelamentos e callback obsoleto; Mark verifica remoção e rejeita ACK se ignorada ou se a marca mudou de dono, sem apagar a alheia. | Campo, clipboard e histórico antes/depois de Esc e key-up nos três cenários. |
| FP-11 | Live verifica resolução de IDs/padrão em lista controlada; implementação usa AVFoundation. | Dois inputs reais com frases distinguíveis, mudar o padrão entre sessões e voltar. |
| FP-12 | Resolução faz fallback quando ID não está na lista; controlador apresenta aviso. | Desconectar o USB selecionado antes da pressão, ver aviso e reconhecer a fala do padrão. |
| FP-13 | Live calcula nível em PCM injetado; indicador consome RMS. | Vídeo da onda com fala/silêncio e desaparecimento no encerramento. |
| FP-14 | Primeira marca ignorada com documento/caret comprovadamente intactos permite prévia flutuante e uma inserção final. Mutação ambígua é recusada (Mark/Core). | Observar UI em campo IMK, campo gravável incompatível e sem destino; momento da inserção. |
| FP-15 | Store persiste preferência; Core sem prévia só entrega final. | Desligar e religar em campo compatível e observar duas sessões. |
| FP-16 | Menu muda política de ativação; preferência do Dock persiste. | Ocultar ícone, continuar acessando a Menu Bar e ditar sem reiniciar. |
| FP-17 | No candidato small: PT, EN e duas misturas sintéticas com pausa preservados; **com pausa curta, perda do PT reproduzida**. | Ditados humanos PT, EN e misto, texto no cursor. Não inferir fidelidade pela tabela de idiomas. |
| FP-18 | Core preserva hipótese/negação e corrige retração explícita na parte mutável. | Ditar as duas falas da spec e conferir que correção tardia não reescreve o confirmado. |
| FP-19 | Core verifica vocabulário distribuído por palavras (`use state` → `useState`). | Frase falada sem vocabulário pessoal, grafia entregue no cursor. |
| FP-20 | Store reabre entradas pessoais; Live aplica grafia pessoal antes do efeito. | Cadastrar nome do projeto na UI e pronunciá-lo em ditado real. |
| FP-21 | Core testa `use state` e `useState` → `useEstate`, preserva `useStateful`; Live testa aplicação antes da entrega. | Registrar o conflito da spec e conferir `useEstate` na frase sobre React. |
| FP-22 | Gravação enfileirada após entrega; saída normal aguarda a fila. Store testa gravação atrasada, drenagem e reabertura com uma única entrada idêntica. | Concluir sessões com e sem campo; comparar texto entregue, histórico e arquivos após reabrir. |
| FP-23 | Store devolve mais recentes primeiro; UI possui ação de cópia. | Copiar entrada anterior no histórico do app e conferir a colagem. |
| FP-24 | Store exclui por ID e preserva demais entradas no disco em diretório de teste. | Apagar uma pela UI e conferir a lista após reabertura. |
| FP-25 | Store limpa e reabre lista vazia; interface pede confirmação. | Limpar na UI, encerrar e reabrir o app. |

## Protocolo no M1 — a executar, não medido aqui

1. **Identificar ambiente.** Em M1 (não M5 nem simulador), anotar revisão/tag, SHA do DMG, `sw_vers`, `sysctl -n machdep.cpu.brand_string`, RAM, versão do editor, microfones e fonte de entrada. Usar conta/documento de teste sem conteúdo pessoal. Para FP-02, Mac sem Xcode. Não mudar políticas de segurança nem forçar consentimentos. Registrar também se o modelo estava frio ou já carregado.
2. **Instalar e observar.** Seguir o [README](README.md). Na primeira abertura, registrar download/progresso/prontidão; conferir SHA do modelo. Permitir mic e Acessibilidade manualmente. Começar sem fonte pré-configurada; autorizar “Instalar e selecionar fonte” no primeiro uso e registrar seleção/conexão ou falha. Deixar um texto-sentinela e cursor entre dois vizinhos Unicode no editor. Não gravar áudio do usuário. Captura de tela só com consentimento, sem microfone. Comparar estados de onboarding/onda/menu/preferências com o [mockup da spec](https://app.paper.design/file/01M9358WWR69WZC0ZA04RFEYGG).
3. **Medir, não estimar pelo throughput.** Com o app encerrado e a rede desconectada, execute a cópia **já autorizada e instalada** conforme [APP.md](APP.md), com `FLYING_PARROT_TIMING=1`. Recolha só as linhas `FP` do stderr em um arquivo novo de ensaio. Rode uma sessão após a abertura e ao menos duas quentes, incluindo uma pressão por ≥5 avanços (mais de 12,5 s de fala) e sobra final curta. Dite a frase alvo **“Vou revisar o PR because the tests are failing”** e também uma sessão mais longa em que seja possível retratar uma data antes da confirmação. Não traduza nem corrija manualmente a saída. Coloque a referência e a transcrição lado a lado **mesmo quando houver erro**.
4. **Tabela por sessão e sequência.** Use a base monotônica `DictationClock` (segundos); anote `seq`, fim da janela `audio`, `decodeStart`, `decodeEnd`, `corrected`, tipo do ponto e `at`. Calcule `(decodeEnd−decodeStart)×1000` (inferência), `(corrected−decodeEnd)×1000` (retorno/correção), `(at−audio)×1000` (até ACK/publicação). A soltura é o evento Carbon; no ponto final `releaseToPointMS` já mede soltura→ACK. Correlacione a captura de tela com a mesma base temporal (timestamp host do frame ou âncora compartilhada registrada). Identifique o primeiro frame com a parcial e o primeiro com o final confirmado: **janela→frame visível** e **soltura→frame final**, ambos em ms; registre taxa de quadros/incerteza. `marked-ack`/`final-marked-ack`/`final-field-ack` não são pixels, `floating-view-model` nem sequer é ACK de editor. Se só houver ACK ou não houver sincronia mensurável, deixe a coluna de frame **não medida** e não dê aceite. Anote fila, falhas, repetições, palavras cortadas e alteração de vizinhos. Os 2–3 s valem para **nova fala por processamento**; não há limite numérico de latência visível/final na spec.

   | Sessão, seq | Fala esperada → texto exibido | Áudio até (s) | Inferência início/fim (s) | Corrigido (s) | ACK/tipo (s) | Janela→frame (ms) | Soltura→ACK / →frame final (ms) |
   | --- | --- | --- | --- | --- | --- | --- | --- |
   | A preencher no M1 | — | — | — | — | — | — | — |

5. **Exercitar o fluxo, não apenas ASR.** Repetir offline com o atalho alterado, fala antes/durante/depois, default/segundo mic/fallback, prévia desligada e reativada, IMK inativo e foco não editável. Comparar três Esc (cedo, após duas confirmações, flutuante), mudanças de foco, clipboard e histórico antes/depois. Testar Dock oculto, onda, frases PT/EN, retração/hesitação e vocabulário pessoal conflitante. Copiar um histórico, excluir uma entrada, limpar todas; reabrir e inspecionar persistência. Usar os passos e as condições exatas de cada linha da [spec](SPEC.md). Guardar evidência por ID, modelo, equipamento e status observado; não usar o smoke nem a suíte como substituto.
