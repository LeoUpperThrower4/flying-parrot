# Usar o Flying Parrot

**macOS 13.3+, Apple Silicon.** Para compilar, use Xcode com o SDK do macOS 14 ou posterior e as ferramentas de linha de comando. O mínimo para executar o app continua sendo macOS 13.3:

```sh
./package-macos.sh                       # → dist/arm64/ (primeira execução)
swift test --jobs 2                     # sem modelo, microfone nem mudanças no sistema
```

O build não faz download. Para outra saída, passe um **diretório novo** como argumento. Veja no [README](README.md) a instalação pelo DMG e a autorização individual do Gatekeeper. O bundle inclui o motor arm64, os avisos de licença e `Contents/Helpers/ParrotInput.app`. A assinatura é **ad hoc**, não Developer ID/notarizada. Mova o app para um local definitivo antes de abrir ou conceder permissões. Não desative Gatekeeper ou TCC.

Na primeira abertura, o app baixa **Whisper small Q5_1 multilíngue** (190 MB), verifica o SHA-256 e carrega o motor. Deixe a janela aberta para acompanhar o progresso; **Tentar novamente** reinicia o preparo interrompido. O small íntegro não é baixado novamente. Se testou o candidato anterior com base, prepare o small uma vez antes de ficar offline; o arquivo do base não é sobrescrito. Autorize o microfone e adicione/ative **Flying Parrot** em Ajustes do Sistema → Privacidade e Segurança → Acessibilidade. As duas permissões são necessárias. Se o macOS pedir, encerre e reabra o app.

1. Com outro app em foco, posicione o cursor, segure **⌃⌥ Espaço**, fale e solte. **Esc** durante a sessão descarta somente o provisório. Um campo protegido ou foco/seleção perdidos cancelam a operação; não há colagem simulada via ⌘V.
2. O ícone de onda na barra de menus leva a Histórico, Configurações, ocultar/mostrar Dock ou encerrar. Em Ditado, clique em **Alterar…**, pressione a combinação (um ou mais modificadores, com ou sem outra tecla; por exemplo, ⇧ + ⌃ + ⌥) e solte todas as teclas para salvar automaticamente. Esc cancela e preserva o atalho anterior. Escolha o microfone, ou **Padrão do sistema** para acompanhar o macOS. Desligar **Mostrar prévia** mantém somente a onda durante a captura.
3. **Vocabulário** adiciona a grafia desejada para uma pronúncia (a pessoal prevalece). **Histórico** exibe os textos finais, mais recentes primeiro. Copie ou apague por entrada; limpar tudo requer confirmação. Somente a ação de cópia ou o ditado final sem destino gravam na área de transferência.

### Quando o ditado não aparece no editor

Abra **Configurações → Developer → Sessões de ditado**, procure o horário e expanda a sessão. Se **Transcrição** mostra **OK** e **Inserção** mostra **Falhou**, o reconhecimento terminou, mas o editor não confirmou a entrega. Procure o texto no **Histórico**. Se aparece **Área de transferência**, o destino foi o clipboard. **Eventos gerais** mostra a inicialização do app e o preparo do modelo, separados dos ditados.

A sessão mostra o identificador do app que estava em foco ao pressionar o atalho (por exemplo, `com.apple.TextEdit`) e, quando conhecido, o motivo técnico da falha. Em **O que você observou?**, marque um sintoma sem digitar texto. Você pode registrar **O texto saiu incorreto** mesmo quando a inserção foi confirmada: o app não avalia se as palavras correspondem ao que você quis dizer. Escolha **Não informado** para remover a marcação. Sessões de versões anteriores não ganham um editor ou motivo retroativamente.

Não é preciso abrir a aba antes de ditar. Os diagnósticos ficam em `~/Library/Application Support/FlyingParrot/Diagnostics/`, sem áudio, palavras ditadas ou conteúdo do editor. A limpeza mantém até sete dias e descarta os registros mais antigos se o total ultrapassaria 50 MB; ela não apaga o Histórico.

### Marcação nativa, não substituição AX

No primeiro uso, escolha **Instalar e selecionar fonte** para autorizar a cópia do helper assinado para `~/Library/Input Methods/ParrotInput.app`, seu registro, habilitação e seleção pelo macOS. O app verifica o identificador da fonte selecionada e consulta o helper pareado antes de liberar o atalho pela primeira vez com prévia no cursor. Se o sistema não concluir, confira Entrada de Texto nos ajustes de teclado, selecione Flying Parrot e volte ao preparo. **Usar flutuante** é uma alternativa explícita, não confirmação de marcação. O mesmo preparo fica disponível em Configurações → Ditado. Para remover, volte à fonte de teclado habitual, remova Flying Parrot da lista e, se desejar, remova somente essa cópia de `ParrotInput.app`. Depois de atualizar/mover o app, repita a instalação explícita; versões diferentes não são sobrescritas automaticamente.

- Com IMK ativo num cliente compatível e cursor sem seleção, o app fixa processo, elemento AX e cliente IMK. O helper chama `setMarkedText` na **cauda**; `insertText` confirma deltas na faixa possuída. Antes de cada escrita compara faixa, conteúdo e caret em UTF-16. O quarto avanço congela os dois primeiros intervalos. A indicação é a nativa do editor. Se a primeira marca for ignorada e o helper comprovar que documento e seleção estão intactos, a prévia passa à onda; o final é inserido uma vez pelo cliente fixado. A prova usa uma cópia transitória em memória de até 65.536 unidades UTF‑16. Sem essa prova, não há repetição. Se não puder confirmar a remoção no Esc, o app avisa para conferir o campo. Um editor que altera a operação ou perde a marca durante a sessão não recebe uma segunda tentativa cega.
- Sem handshake nativo (inclusive com texto selecionado), apresenta as seis últimas palavras acima da onda e, quando o editor expõe `AXSelectedText` gravável, insere **só o final** na seleção original. Não substitui o valor do documento. Sem destino de escrita exposto, o final vai para o clipboard, com `transcript on clipboard`, e para o histórico. Nem todos os campos visualmente editáveis expõem essas APIs; esse limite precisa ser ensaiado por editor. Uma entrega rejeitada/ambígua não dispara reinserção nem cópia surpresa. Se já houver transcrição final, ela fica disponível no Histórico.

**Planejamento confirmado — cursor após a inserção AX (v1).** A correção usa a posição inicial e o comprimento em UTF-16. No caminho IMK o cliente controla a seleção; a verificação nativa continua sem simular teclas.

| ID | Regra | Onde e como conferir | Passa quando | Evidência esperada |
| --- | --- | --- | --- | --- |
| CUR-1 | Corrigir um cursor parado só após escrita comprovada. | Ditar `belo ` em `Olá \|mundo` num campo AX que deixa o cursor no início da inserção. | Fica `Olá belo \|mundo`, sem segunda inserção. | Texto, seleção final e contagem de escritas. |
| CUR-2 | Não sobrescrever uma decisão do usuário. | Mudar o campo ou a seleção durante o ditado. | Nenhum reposicionamento na nova seleção ou no novo campo. | Seleção e foco preservados. |
| CUR-3 | Não inferir o cursor visível de uma posição ambígua. | Usar cmux ou um campo que não confirma o trecho e mantém o cursor parado. | Não move o cursor nem repete a escrita; não registra entrega confirmada. | Ausência de nova escrita e de sucesso no histórico. |
- O painel não ativa o app nem aceita cliques. Atalhos com uma tecla adicional usam eventos Carbon de pressão e soltura. Atalhos só de modificadores observam apenas mudanças nos modificadores: a combinação completa inicia o ditado, e soltar qualquer modificador dela encerra a captura. Só durante a sessão existe filtro de Esc; não há captura nem log de teclas normais fora dela. O helper IMK devolve eventos normais ao cliente sem decodificar ou registrar seu conteúdo.

### Confiança local e privacidade

O socket Unix vive no temporário privado do usuário. Em ambos os sentidos são verificados UID, audit token do kernel e CDHash do processo vivo via Security. A instalação explícita grava bookmark e pin do host em `~/Library/Application Support/FlyingParrot/Composition/input-pair.json`. O helper revalida assinatura/identificador do app referenciado e compara o próprio hash com o do helper **dentro daquele bundle íntegro**. O host verifica o peer contra sua cópia embutida; incompatibilidade impede marcação. A assinatura ad hoc vincula artefatos, não atesta o desenvolvedor. O pareamento pressupõe uma conta e uma instalação local confiáveis; não é uma defesa contra quem puder substituir simultaneamente o app e a configuração privada desse usuário. Nem PCM, parciais nem teclas fazem parte do pareamento.

### Verificação e limites

Os testes `MarkedTransactionTests` exercitam marca nativa em `NSTextView` real fora da tela, com vizinhos Unicode, avanço, Esc, seleção preexistente e perda da marca. Não exercitam um input method registrado em outro processo. `CompositionPairTests` e `CompositionSocketTests` verificam integridade do pareamento e aceitação/rejeição de peer local, separadamente de TCC e IMK. Veja [RUNTIME.md](RUNTIME.md) para o contrato de inferência real e o modelo fixado.

**Ensaio manual ainda necessário:** no M1 com o modelo pronto, testar as duas permissões, dois microfones e fallback; em TextEdit com a fonte ativa, ditar por cinco avanços entre aspas, observar a marca, a confirmação e Esc antes/depois do quarto avanço; repetir com a fonte habitual, prévia desligada e foco não editável. Compare texto, seleção, clipboard e histórico antes/depois; troque de janela/campo durante a fala. Teste as frases PT/EN de SPEC.md offline e confira o Dock, menu, recorder e exclusão após reabrir. O app **não** deve ser considerado validado por FP-07/14 apenas pelos testes fora da tela.

Para cronometrar sem gravar conteúdo, com o app encerrado, rode `env FLYING_PARROT_TIMING=1 '/Applications/Flying Parrot.app/Contents/MacOS/FlyingParrotApp'`. stderr traz relógio host em segundos e deltas em ms depois dos ACKs IMK/AX (`marked-ack`, `final-marked-ack`, `final-field-ack`); `floating-view-model` é publicação do estado SwiftUI, **não é medição de pixels visíveis**. Correlacione com a tela no ensaio; não substitua latência humana/M1 por tempo de inferência isolada.
