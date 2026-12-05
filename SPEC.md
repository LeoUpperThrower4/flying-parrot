# Flying Parrot — especificação v1 do ditado local para macOS

**Planejamento confirmado.** Esta versão está pronta para implementação. As evidências abaixo são as esperadas para o aceite; não são resultados de testes já executados.

**Quem usa e para quê:** quem desenvolve software ou trabalha com IA e quer escrever por voz no app em que o cursor já está. O resultado é texto editável, com termos técnicos reconhecidos, sem precisar mudar de janela, revisar uma sugestão ou enviar a fala a um servidor.

**Fluxo principal:** baixar o app → baixar o modelo na primeira abertura → posicionar o cursor → segurar a hotkey e falar → acompanhar os trechos provisórios no cursor em campos compatíveis → soltar para finalizar. O histórico permite recuperar o texto depois, inclusive quando não havia onde inseri-lo.

**Referências visuais:** o arquivo [Flying Parrot — macOS v1 no Paper](https://app.paper.design/file/01M9358WWR69WZC0ZA04RFEYGG) reúne os mockups das telas e dos estados descritos nesta spec. Os mockups orientam a implementação visual e não substituem os critérios de aceite abaixo.

## Critérios de aceite

### Instalar, compilar e usar offline

| ID | Regra | Onde e como conferir | Passa quando | Evidência esperada |
| --- | --- | --- | --- | --- |
| FP-01 | O app é open source, nativo de macOS, escrito em Swift e destinado a Apple Silicon (M1 ou posterior). | Inspecionar o repositório público, a licença e o projeto; executar o app em um M1 com macOS suportado. | O fonte do app Swift está disponível sob licença open source e gera um app macOS executável no M1. | Link para a revisão e licença; registro de execução com chip e versão do sistema. |
| FP-02 | Quem usa o app não precisa compilá-lo. | Em um Mac sem Xcode, seguir as instruções do GitHub Release para baixar o `.dmg`, instalar e abrir. | O `.dmg` pronto permite abrir o app sem Developer ID nem notarização, seguindo as instruções de autorização sem desativar as proteções do macOS. | Link do release, instruções e registro da abertura. |
| FP-03 | Quem clona o fonte gera o `.app` com um comando de terminal. | Com Xcode instalado, executar o comando documentado a partir de um clone limpo. | Sem abrir o Xcode nem executar etapas manuais de build, o comando produz um `.app` que abre. | Comando, saída do build e caminho do `.app`. |
| FP-04 | O modelo é baixado na primeira abertura, com progresso visível. | Abrir o app sem modelo instalado e acompanhar o download até o fim. | Uma barra mostra o avanço e, terminado o download, é possível iniciar um ditado. | Registro da barra durante o download e do primeiro ditado. |
| FP-05 | Com o modelo instalado, o ditado funciona localmente e offline. | Desconectar a rede, reabrir o app e ditar em um editor local. | O texto é reconhecido, finalizado e inserido, sem novo download nem dependência de serviço remoto. | Texto inserido no ensaio sem rede; configuração de inferência local da versão. |

### Capturar e entregar o texto

| ID | Regra | Onde e como conferir | Passa quando | Evidência esperada |
| --- | --- | --- | --- | --- |
| FP-06 | A hotkey é configurável e funciona por pressão contínua em outro app. | Alterar o atalho, focar um editor e falar antes, durante e depois de segurar o novo atalho. | Pressionar inicia a escuta; apenas a fala durante a pressão entra no ditado. Soltar encerra a captura. | Sequência de teclas e transcrição resultante. |
| FP-07 | Com a prévia ativada, campos compatíveis mostram texto provisório no cursor e confirmam trechos progressivamente. | Posicionar o cursor entre duas palavras em um editor compatível e ditar por pelo menos cinco atualizações. Comparar a primeira, a quarta, a quinta e a soltura. | Cada atualização mostra o texto provisório com fundo cinza suave ou indicação nativa equivalente. Na quarta, os dois primeiros trechos são confirmados e os dois últimos continuam provisórios. A cada atualização seguinte, só os dois últimos continuam provisórios. Trechos confirmados não são reescritos; ao soltar, o restante é confirmado, sem revisão manual, duplicação nem alteração do texto ao redor. | Gravação do campo e sequência de trechos provisórios e confirmados. |
| FP-08 | A transcrição é incremental, a cada 2–3 segundos de fala, com correção antes de apresentar cada atualização. | No M1, com modelo pronto, ditar continuamente por vários intervalos e fazer uma autocorreção entre dois trechos ainda provisórios. Registrar os tempos das janelas de áudio, da correção e da exibição. | A cada 2 a 3 s de nova fala (inclusive) há processamento. Cada atualização só aparece depois das correções possíveis com o contexto disponível; atualizações seguintes podem corrigir o texto ainda provisório. Ao soltar, o trecho final pode ser menor; as junções não cortam nem duplicam palavras. | Linha do tempo das janelas processadas, das correções e das atualizações visíveis, com comparação do texto antes e depois da autocorreção. |
| FP-09 | Sem campo editável, há cópia, aviso e histórico. | Deixar outro valor na área de transferência e ditar com o foco em uma área não editável. Em seguida, colar em um editor e abrir o histórico. | O aviso pequeno diz `transcript on clipboard`; tanto a colagem quanto a entrada no histórico contêm o texto final. | Captura do aviso, texto colado e entrada correspondente. |
| FP-10 | `Esc` cancela o restante do ditado sem desfazer trechos já confirmados. | Cancelar um ditado antes de confirmar qualquer trecho, outro após confirmar dois e outro em modo de prévia flutuante. Em cada caso, soltar a hotkey após `Esc`. | O indicador e o texto provisório desaparecem. Só o texto já confirmado permanece no campo. Não há nova inserção nem mudanças na área de transferência ou no histórico, inclusive após soltar. | Comparação antes/depois do campo, da área de transferência e do histórico nos três casos. |

### Microfone e controles visuais

| ID | Regra | Onde e como conferir | Passa quando | Evidência esperada |
| --- | --- | --- | --- | --- |
| FP-11 | A entrada inicial é o microfone padrão do macOS; nas configurações é possível fixar outro ou voltar ao padrão. | Com dois microfones recebendo falas distinguíveis, testar a configuração inicial, a seleção explícita e o retorno ao padrão; mudar o padrão do macOS entre sessões. | No modo padrão, ouve-se a entrada atual do sistema; no modo específico, a entrada escolhida, mesmo que não seja a padrão. | Seleções no macOS e no app e falas reconhecidas em cada caso. |
| FP-12 | Se a entrada escolhida estiver indisponível, usar a padrão e avisar. | Selecionar um microfone USB, desconectá-lo e iniciar o ditado com a entrada padrão disponível. | A pessoa vê o aviso de troca e a fala captada pela entrada padrão é transcrita. | Aviso e texto resultante. |
| FP-13 | Uma pequena onda sonora indica o ditado ativo. | Segurar a hotkey, alternar fala e silêncio e encerrar a sessão. | A onda aparece durante a captura, reage à fala e deixa de indicar captura ao encerrar. | Gravação de tela da sessão. |
| FP-14 | A prévia vem ativada. Quando o campo não suporta texto provisório, a prévia aparece acima da onda. | Em instalação nova, ditar em um campo compatível e em um campo editável incompatível com texto provisório. No segundo, observar uma parcial com mais de seis palavras. | No campo compatível, vale FP-07. No incompatível, a prévia mostra acima da onda as cinco ou seis palavras mais recentes, na ordem, e o campo só recebe o texto final ao soltar. Sem campo editável, a prévia é flutuante e a entrega segue FP-09. | Gravação da prévia nos dois campos e do momento da inserção. |
| FP-15 | É possível desativar a prévia nas configurações. | Desativá-la, ditar em um campo compatível e repetir com ela reativada. | Sem prévia, só a onda aparece durante a captura; o campo recebe o texto final ao soltar. Ao reativar, volta o comportamento de FP-14. | Tela das configurações e das duas sessões. |
| FP-16 | O menu do app permite ocultar o ícone do Dock sem encerrar o app. | Com o app aberto, usar o controle no menu da Menu Bar e iniciar novo ditado. | O ícone do Dock fica oculto; o ícone da Menu Bar continua acessível e o ditado funciona. | Menu, Dock e resultado do novo ditado. |

### Fidelidade e vocabulário

| ID | Regra | Onde e como conferir | Passa quando | Evidência esperada |
| --- | --- | --- | --- | --- |
| FP-17 | Reconhecer PT-BR e inglês automaticamente, inclusive na mesma frase, sem tradução. | Ditar uma frase em cada idioma em sessões sucessivas e depois “Vou revisar o PR because the tests are failing”. | Não é preciso selecionar idioma; os trechos chegam ao cursor no idioma e ordem em que foram falados. | Frases de referência e textos inseridos. |
| FP-18 | Aplicar apenas correções pontuais que preservem a intenção. | Ditar “A reunião é na terça… não, na quinta, às três” enquanto “terça” ainda é provisório e, em outra sessão, “Acho que consigo entregar na quinta”. | No primeiro caso resta a reunião na quinta às três, sem a data descartada; no segundo, permanece “acho que”, sem transformar hipótese em compromisso. Em um campo compatível, uma correção tardia não reescreve texto já confirmado. | Cada fala de referência ao lado do texto final e registro dos trechos provisórios no ensaio de autocorreção. |
| FP-19 | O app fornece vocabulário de software e IA. | Sem entradas pessoais, ditar termos do vocabulário distribuído, incluindo um identificador como `useState`, dentro de frases. | A grafia técnica cadastrada aparece no texto sem exigir cadastro pelo usuário. | Entradas distribuídas usadas no ensaio e frases inseridas. |
| FP-20 | A pessoa pode criar um vocabulário pessoal. | Cadastrar a pronúncia e a grafia de um nome próprio do projeto e usá-lo em um ditado. | O texto traz a grafia pessoal cadastrada. | Cadastro e resultado no cursor. |
| FP-21 | Havendo conflito de pronúncia, a grafia pessoal sempre prevalece. | Para a pronúncia associada a `useState` no vocabulário do app, cadastrar `useEstate` no pessoal e ditar em uma frase sobre React. | O resultado contém `useEstate`, mesmo que o contexto sugira `useState`. | Duas entradas em conflito e frase inserida. |

### Histórico

| ID | Regra | Onde e como conferir | Passa quando | Evidência esperada |
| --- | --- | --- | --- | --- |
| FP-22 | Cada ditado concluído fica salvo como texto final; o áudio não é guardado. | Concluir sessões com correção, inclusive uma sem campo editável; reabrir o app, consultar a lista e inspecionar os dados persistidos pelo app. | Cada sessão concluída tem uma entrada com o mesmo texto final entregue. Não há gravações de áudio persistidas nem entradas separadas para parciais. | Histórico após reabertura e inspeção do armazenamento da versão. |
| FP-23 | O histórico é uma lista do mais recente ao mais antigo e permite copiar uma entrada. | Ditar textos distintos, abrir a lista, copiar uma entrada anterior e colar em um editor. | A ordem é cronológica inversa e a colagem reproduz a entrada escolhida. | Lista e texto colado. |
| FP-24 | É possível apagar só uma entrada. | Em uma lista com várias entradas, apagar uma delas e reabrir o histórico. | Apenas a entrada escolhida desaparece. | Lista antes e depois. |
| FP-25 | É possível limpar o histórico inteiro. | Com várias entradas, usar a ação de limpar tudo e reabrir o app. | A lista permanece vazia. | Histórico após reabertura. |

## Decisões delegadas e avaliação

A implementação escolhe o modelo local, a versão mínima do macOS, a hotkey inicial e a posição da onda na tela. Para escolher o modelo, o ensaio principal é ditar **em um M1** uma frase mista de PT-BR e inglês com termos técnicos. Registrar a frase esperada, o texto entregue, o tempo de cada janela de áudio até a respectiva atualização visível e o tempo da soltura até o texto final ficar confirmado, em milissegundos, identificando modelo e ambiente. A meta é reduzir a espera sem perder fidelidade. **Não foi definido limite numérico de latência visível ou final**; os 2–3 segundos de FP-08 são a cadência de processamento do áudio.

**Fora do escopo da v1:** Macs Intel, busca no histórico, armazenamento de áudio e transcrição em nuvem.
