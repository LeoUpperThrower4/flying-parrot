# Flying Parrot — ditado local para macOS

Em um **Mac Apple Silicon com macOS 13.3 ou posterior**, segure **⌃⌥ Espaço** em outro app, fale e solte para finalizar. O reconhecimento roda no próprio Mac. O app, o helper de composição e o motor Whisper estão incluídos no pacote; **os pesos não**. A precisão da frase mista de PT-BR/inglês ainda não está validada: veja o [resultado acústico e a matriz FP-01–25](ACEITE.md).

### Instalar sem Xcode

1. Use o `Flying-Parrot-arm64.dmg` e `SHA256SUMS` **da mesma versão e de uma origem em que confie**. Para um build local, use a pasta indicada no fim de `./comando`; as pastas de builds anteriores não são atualizadas. Não há release público. Num futuro GitHub Release, os dois arquivos estarão em **Assets**, não em *Source code*. Na pasta dos arquivos, rode `shasum -a 256 -c SHA256SUMS`: deve mostrar `Flying-Parrot-arm64.dmg: OK`. A soma detecta alteração de bytes; uma soma obtida da mesma fonte comprometida não autentica o autor.
2. Abra o DMG no Finder. Arraste **Flying Parrot** para **Aplicativos**, ejete o volume e abra a cópia instalada, não a da imagem. A assinatura é **ad hoc**, sem Developer ID nem notarização. Se o macOS bloquear **apenas por ser de um desenvolvedor não identificado/não verificado**, cancele o aviso. Somente se confiar no arquivo, em **Ajustes do Sistema → Privacidade e Segurança**, use **Abrir Mesmo Assim** para esse app e confirme. O botão aparece após a tentativa de abertura; os rótulos variam por versão. Se houver aviso de malware, dano, política de administrador ou divergência de SHA, **pare**. Não remova quarentena, não altere Gatekeeper/TCC e não desative proteções globais. [Orientação da Apple](https://support.apple.com/pt-br/102445).
3. Na primeira abertura há download do **Whisper small Q5_1 multilíngue (190.085.487 bytes)** por HTTPS, com progresso e verificação SHA-256. Reserve espaço para download e instalação (duas cópias temporárias + margem). Mantenha a janela aberta. O app permite tentar de novo após falha. Com o modelo instalado, não precisa de conexão para reconhecer fala.
4. Autorize **Microfone** (captura enquanto segura) e **Acessibilidade** (acompanhar o foco/seleção e entregar no outro app) nas opções de Privacidade e Segurança. Não são necessários Xcode, Homebrew, Python, ffmpeg, conta ou chave de API para o ditado. Recusar permissões impede o ditado; é possível revogá-las pelos mesmos ajustes.

### Ditar e recuperar o texto

- Para **prévia no cursor**, no primeiro uso autorize **Instalar e selecionar fonte** e aguarde a confirmação de seleção e conexão. Se preferir não instalá-la, escolha **Usar flutuante**. Ela usa marcação nativa e só atua em clientes compatíveis; não é uma colagem a cada parcial. Sem a fonte ativa a prévia é flutuante. Ao soltar, o final entra na seleção gravável, ou vai para o clipboard com `transcript on clipboard` se não há destino. Esc cancela a cauda e preserva o já confirmado. [Detalhes, vídeo a registrar e remoção da fonte](APP.md).
- O menu da onda abre **Histórico** (copiar, apagar uma entrada, limpar tudo) e **Configurações** (atalho, microfone, prévia, vocabulário pessoal) e permite ocultar o Dock. O áudio é processado em RAM; **textos finais e vocabulário não são secretos por padrão**: ficam em JSON na sua pasta de Application Support, e itens copiados podem ficar no clipboard do sistema. O modelo fica em `~/Library/Application Support/FlyingParrot/Models/`. O pareamento opcional usa `Composition/` no mesmo diretório e um helper em `~/Library/Input Methods/`. Não há serviço remoto de transcrição. Para remover dados, encerre o app, faça backup do que deseja manter, use o Finder para remover somente os dados do Flying Parrot e siga [APP.md](APP.md) para desinstalar a fonte.

### Compilar, testar e empacotar a partir dos fontes

Na raiz, em Apple Silicon com Xcode selecionado e ferramentas de linha de comando disponíveis (pacote Swift tools 5.9; ambiente efetivamente testado abaixo):

```sh
./comando                        # sem abrir o Xcode, sem baixar modelo nem pacotes
swift test --jobs 2              # 39 testes sem pesos; 4 ensaios acústicos opt-in ignorados
sh Scripts/test-embedded-runtime.sh
sh Scripts/test-package.sh dist/arm64/Flying-Parrot-arm64.dmg  # requer montagem de imagens permitida
```

Na primeira execução, saem `dist/arm64/Flying Parrot.app`, `dist/arm64/Flying-Parrot-arm64.dmg` e `dist/arm64/SHA256SUMS`. Se a pasta já existir, **não é sobrescrita**: o comando imprime uma nova pasta irmã. `./comando dist/rebuild` escolhe um destino novo explícito. O build confere o binário vendorado, inclui só a fatia arm64, remove caminhos de busca da toolchain, assina framework/helper/app de dentro para fora e verifica dependências e assinaturas. Cria a imagem HFS+ diretamente a partir do staging assinado e verifica o checksum interno do UDZO. Datas/metadados podem mudar o hash entre builds; use a soma correspondente à imagem. O teste separado verifica o pacote **montado em leitura apenas**; não aprova Gatekeeper nem abre a UI. O loader de teste é um executável mínimo relocável, não um ditado.

- [Matriz e protocolo M1](ACEITE.md): ambiente real, comandos, limites e ensaios pendentes.
- [SPEC.md](SPEC.md) v1, [guia da interface e pareamento](APP.md), [motor, pesos e licenças de terceiros](RUNTIME.md). Código do app: [MIT](LICENSE).
- [Workflow de release](.github/workflows/release.yml): para uso futuro em um repositório GitHub, **manual**, exigindo tag existente `v*` selecionada ao executar. Testa em runner macOS arm64, monta e verifica a imagem; só então anexa o DMG e a soma a um **rascunho**, nunca publica automaticamente. Não foi executado nem foi criado repositório remoto nesta entrega.

## Contrato da sessão

`DictationSession` é um redutor em memória. O controlador deve serializar o acesso e a aplicação dos efeitos, fixar o cliente/seleção no início e cancelar se perder o alvo. A hotkey inicial nas preferências é Control–Option–Espaço; o núcleo não registra atalhos nem requer permissões.

1. No key-down chame `press(target:previewEnabled:vocabulary:)` e guarde o UUID retornado. `nil` significa repetição ou sessão ainda ocupada. Conte somente amostras desta pressão (mono, 16 kHz). Informe os avanços cumulativos em `captured(id:through:)`.
2. Consulte `nextWindow`: a cada 40.000 novas amostras (2,5 s) há uma janela lógica. Despache **uma inferência por vez**; a consulta não retira a janela da fila. `newSamples` delimita o avanço, `decoderSamples` inclui a cauda inteira mais até 0,5 s de contexto já congelado. Use a inferência multilíngue local em **transcrição, não tradução**. O produto `FlyingParrotCore` é independente do reconhecedor; `FlyingParrotRuntime` liga estas APIs ao áudio e ao motor reais.
3. `accept(_:for:)` espera a hipótese inteira para `decoderSamples` em palavras com pontuação adjacente, ordenadas, intervalos absolutos de amostras não sobrepostos. O adaptador precisa alinhar os tempos à sessão/âncora antes da chamada. Contexto anterior a `mutableFrom` é somente leitura; o núcleo reconcilia as ocorrências na borda usando grafia, posição e proximidade com a hipótese anterior. Um cruzamento não resolvido causa `ambiguousCommitBoundary`, sem consumir a janela: realinhe ou cancele. A junção substitui a cauda por tempo, sem eliminar repetições por igualdade de texto. Resultados atrasados/repetidos não produzem efeitos. Consulte a próxima janela após aceitar a anterior.
4. Nos três primeiros avanços nada é confirmado. No quarto, confirma-se até o fim do segundo intervalo, e depois o limite avança um intervalo por atualização. Palavras ou substituições lexicais que cruzem o limite pertencem ao intervalo em que terminam: não são cortadas. O vocabulário trabalha por palavras/maior expressão, com a grafia pessoal vencendo a mesma pronúncia. A correção de dia da semana exige uma retratação explícita (`na terça… não, na quinta`); uma negação ambígua não autoriza reescrita.
5. Em cliente com composição nativa, `.compose` substitui **apenas o marcado** por `newlyCommitted`, seguido do novo `marked`. Os fragmentos já contêm o espaço necessário; não faça `trim` nem reinsira o prefixo. `.finishMarked` confirma a última substituição. Nos demais modos, `.floatingPreview` é só apresentação e `.insertFinal`/`.clipboard` só ocorrem na conclusão. `.ended` encerra os indicadores. O núcleo não escreve em campos nem na área de transferência.
6. No key-up sele a captura imediatamente e chame `release(id:through:)` com a contagem final. Drene as janelas prontas e a sobra curta; é preciso consumir tanto os efeitos de `release` quanto os de `accept`. No Esc/falha chame `cancel(id:)`: remova apenas o marcado, descarte o áudio volátil, não aplique entrega final nem grave histórico. Key-up e callbacks do UUID cancelado ficam inertes.

## Dados locais

`TextStore.applicationSupport()` usa `~/Library/Application Support/FlyingParrot/` (ou o equivalente no contêiner); `TextStore(directory:)` permite outro destino. Use uma instância por diretório. `preferences` / `savePreferences` controlam prévia, hotkey, identificador opcional de microfone e ícone no Dock. `personalVocabulary` / `savePersonalVocabulary` persistem pronúncia/grafia; forme `Vocabulary(personal:)` antes de cada sessão.

Depois da entrega, passe o valor do efeito `.record` a `TextStore.record(_:at:)` **uma vez**. Uma repetição com o mesmo UUID não duplica a entrada. `history()` lista por data decrescente; `HistoryEntry.text` é o texto integral para copiar. `deleteHistoryEntry(id:)` apaga só a selecionada; `clearHistory()` limpa a lista. O `TextStore` só grava JSON (`preferences.json`, `vocabulary.json`, `history.json`); não há tipo de persistência para áudio ou parciais. Erros de I/O são propagados para o chamador.

## Limites do ensaio

Os testes **do núcleo** injetam hipóteses datadas, não áudio. Verificam as regras do núcleo de FP-06–10, FP-14–15 e FP-18–25, e preservação de texto PT/EN na saída. Não são evidência de captura, reconhecimento automático (FP-17), composição em outro app, clipboard do sistema, qualidade linguística ou latência real. O adaptador de captura, o instalador de modelo, o alinhamento e a distribuição do motor estão em `FlyingParrotRuntime`. A interface e a entrega do app estão integradas conforme [APP.md](APP.md); os ensaios interativos e a medição em M1 de `SPEC.md` continuam necessários.
