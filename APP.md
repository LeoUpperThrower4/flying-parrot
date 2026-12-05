# Usar o Flying Parrot

**macOS 13.3+, Apple Silicon.** Para compilar, use Xcode com o SDK do macOS 14 ou posterior e as ferramentas de linha de comando. O mínimo para executar o app continua sendo macOS 13.3:

```sh
./package-macos.sh                       # → dist/arm64/ (primeira execução)
swift test --jobs 2                     # sem modelo, microfone nem mudanças no sistema
```

O build não faz download. Para outra saída, passe um **diretório novo** como argumento. Veja no [README](README.md) a instalação pelo DMG e a autorização individual do Gatekeeper. O bundle inclui o motor arm64, os avisos de licença e `Contents/Helpers/ParrotInput.app`. A assinatura é **ad hoc**, não Developer ID/notarizada. Mova o app para um local definitivo antes de abrir ou conceder permissões. Não desative Gatekeeper ou TCC.

Na primeira abertura, o app baixa **Whisper small Q5_1 multilíngue** (190 MB) e **Gemma 4 E2B IT Q4_0** (2,84 GB). Verifica cada SHA-256 e testa a carga dos dois modelos antes de habilitar o ditado. Deixe a janela aberta para acompanhar o progresso; **Tentar novamente** reinicia o preparo interrompido. O small íntegro não é baixado novamente. Se testou o candidato anterior com base, prepare o small uma vez antes de ficar offline; o arquivo do base não é sobrescrito. Autorize o microfone e adicione/ative **Flying Parrot** em Ajustes do Sistema → Privacidade e Segurança → Acessibilidade. As duas permissões são necessárias. Se o macOS pedir, encerre e reabra o app.

1. Com outro app em foco, posicione o cursor, segure **⌃⌥ Espaço**, fale e solte. **Esc** durante a sessão descarta somente o provisório. Um campo protegido ou foco/seleção perdidos cancelam a operação; não há colagem simulada via ⌘V.
2. O ícone de onda na barra de menus leva a Histórico, Configurações, ocultar/mostrar Dock ou encerrar. Em Ditado, clique em **Alterar…**, pressione a combinação (um ou mais modificadores, com ou sem outra tecla; por exemplo, ⇧ + ⌃ + ⌥) e solte todas as teclas para salvar automaticamente. Esc cancela e preserva o atalho anterior. Escolha o microfone, ou **Padrão do sistema** para acompanhar o macOS. Desligar **Mostrar enquanto falo** mantém somente a onda durante a captura. Ao soltar o atalho, o mesmo painel mostra um indicador giratório até o ditado terminar.
3. **Vocabulário** adiciona a grafia desejada para uma pronúncia (a pessoal prevalece). **Histórico** exibe os textos finais, mais recentes primeiro. Copie ou apague por entrada; limpar tudo requer confirmação. Somente a ação de cópia ou o ditado final sem destino gravam na área de transferência.

### Quando o ditado não aparece no editor

Abra **Configurações → Developer → Sessões de ditado**, procure o horário e expanda a sessão. Se **Transcrição** mostra **OK** e **Inserção** mostra **Falhou**, o reconhecimento terminou, mas o editor não confirmou a entrega. Procure o texto no **Histórico**. Se aparece **Área de transferência**, o destino foi o clipboard. **Eventos gerais** mostra a inicialização do app e o preparo do modelo, separados dos ditados.

A sessão mostra o identificador do app que estava em foco ao pressionar o atalho (por exemplo, `com.apple.TextEdit`) e, quando conhecido, o motivo técnico da falha. Em **O que você observou?**, marque um sintoma sem digitar texto. Você pode registrar **O texto saiu incorreto** mesmo quando a inserção foi confirmada: o app não avalia se as palavras correspondem ao que você quis dizer. Escolha **Não informado** para remover a marcação. Sessões de versões anteriores não ganham um editor ou motivo retroativamente.

Não é preciso abrir a aba antes de ditar. Os diagnósticos ficam em `~/Library/Application Support/FlyingParrot/Diagnostics/`, sem áudio, palavras ditadas ou conteúdo do editor. A limpeza mantém até sete dias e descarta os registros mais antigos se o total ultrapassaria 50 MB; ela não apaga o Histórico.

### Texto normal enquanto fala

Em **Configurações → Ditado**, ative **Mostrar enquanto falo** e escolha **No cursor**. Não é preciso mudar a fonte de entrada. O app aguarda a primeira janela de 2,5 s de áudio e o reconhecimento local, não dez segundos de fala. Se soltar antes, transcreve o áudio disponível. A atualização não é uma promessa de latência de tela: a inferência também leva tempo.

| ID | Regra | Onde e como conferir | Passa quando | Evidência esperada |
| --- | --- | --- | --- | --- |
| VIVO-1 | Exibir a primeira hipótese corrigida como texto normal. | Ditar entre dois caracteres em um campo compatível e manter o atalho pressionado. | O trecho aparece na caixa sem marcação, antes da soltura. | Texto visível e sem fundo de prévia. |
| VIVO-2 | Limitar a revisão à cauda do próprio ditado. | Continuar a frase para corrigir as últimas palavras; repetir movendo o cursor. | Os vizinhos e o prefixo confirmado não mudam; o app não escreve no novo cursor. | Conteúdo e seleção antes e depois. |
| VIVO-3 | Concluir falas curtas sem repetir palavras. | Soltar antes da primeira janela; repetir depois de ver texto. | Na primeira há só a entrega final; na segunda entra só a diferença. | Uma frase no campo, igual ao registro final. |

Em **Configurações → Ditado**, desative **Revisor** para usar a transcrição sem chamar o Gemma, tanto na prévia quanto na entrega final. A escolha vale a partir do próximo ditado e fica salva ao fechar o app.

Com o Revisor ativado, a prévia não espera o Gemma. No cursor, a revisão só substitui a frase provisória; uma pausa sozinha não a confirma. Quando o Whisper indica o início de outra frase, o prefixo fica estável. No flutuante, o revisor recebe o ditado inteiro na soltura. Em ambos, o indicador continua girando até a entrega. Se a revisão falhar ou expirar, o texto disponível é entregue sem alerta de revisão. O texto legível do campo é contexto local, lido antes da primeira prévia, não um trecho a inserir nem um dado de diagnóstico.

O modo ao vivo precisa de um cursor sem seleção e de um editor que exponha seleção e texto graváveis e leitura por faixa via Acessibilidade. A cada revisão, o app confere campo, seleção e conteúdo antes de substituir o sufixo. Não simula teclas nem regrava o documento. Esc remove apenas a cauda ainda verificável.

Com texto selecionado, um campo incompatível ou a opção **Flutuante**, as últimas palavras aparecem junto à onda. O resultado final é inserido na seleção original se houver um destino gravável. A fonte de entrada opcional permite a entrega final em alguns editores sem escrita AX. Sem destino, o final vai para o clipboard e Histórico. Uma entrega ambígua não é repetida.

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

**Ensaio manual ainda necessário:** no M1 com o modelo pronto, testar as duas permissões, dois microfones e fallback; em TextEdit e em uma caixa do Chrome, conferir VIVO-1 a VIVO-3 e Esc com a fonte habitual; repetir com flutuante, prévia desligada e foco não editável. Compare texto, seleção, clipboard e histórico antes/depois; troque de janela/campo durante a fala. Teste as frases PT/EN de SPEC.md offline e confira o Dock, menu, recorder e exclusão após reabrir. O app **não** deve ser considerado validado por FP-07/14 apenas pelos testes fora da tela.

Para cronometrar sem gravar conteúdo, com o app encerrado, rode `env FLYING_PARROT_TIMING=1 '/Applications/Flying Parrot.app/Contents/MacOS/FlyingParrotApp'`. stderr traz relógio host em segundos e deltas em ms depois dos ACKs IMK/AX (`live-field-ack` para a hipótese do Whisper, `reviewed-field-ack` para a substituição provisória do Gemma, `final-field-ack` para a entrega; `marked-ack` e `final-marked-ack` no caminho IMK); `floating-view-model` é publicação do estado SwiftUI, **não é medição de pixels visíveis**. Correlacione com a tela no ensaio; não substitua latência humana/M1 por tempo de inferência isolada.
