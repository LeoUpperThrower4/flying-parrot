# Configurações → Developer · spec v2

Base: planejamento confirmado em `PLANEJAMENTO-DEVELOPER.md`, revisão `3d21e88` (árvore limpa). Complementa a spec do ditado; não substitui o Histórico.

O usuário investiga neste Mac uma tentativa anterior, pelo horário, sem precisar reproduzi-la. Formato local e limpeza são escolhas de implementação. Copiar, exportar, enviar logs e suporte remoto estão fora do escopo.

| ID | Regra | Onde e como conferir | Passa quando | Evidência esperada |
| --- | --- | --- | --- | --- |
| DEV-1 | Registro ligado por padrão e persistente | Ditar sem visitar Developer; encerrar, reabrir e consultar a aba dentro da retenção | A sessão anterior é localizável por data e hora | Sessão recuperada do armazenamento local |
| DEV-2 | Etapas, tempos e resultados | Comparar um ditado entregue com um cuja transcrição terminou mas a entrega foi rejeitada | Na sessão, captura, transcrição e inserção aparecem em ordem, com tempo e resultado próprios; uma falha não apaga o sucesso anterior | Duas linhas do tempo com desfechos distintos |
| DEV-3 | Eventos gerais separados | Iniciar o app e preparar o modelo; consultar Developer e Histórico | Inicialização e preparo aparecem fora das sessões; o Histórico continua dedicado aos ditados | Grupos distintos na interface |
| DEV-4 | Privacidade local | Investigar um ditado com conteúdo identificável, inclusive numa falha; inspecionar a tela e os registros serializados | Só metadados técnicos locais, sem áudio, transcrição, conteúdo do campo ou mensagens livres que possam contê-los | Esquema persistido e valores exibidos |
| DEV-5 | Até 7 dias, independentemente do volume | Com relógio controlado e menos de 50 MB, consultar após ultrapassar 7 × 24 h | Nenhum registro anterior ao corte permanece em disco ou na consulta | Inspeção do diretório e leitura após limpeza |
| DEV-6 | Até 50 MB, independentemente da idade | No mesmo período de 7 dias, acrescentar registros que excederiam 50.000.000 bytes de arquivos de log | O total persistido não ultrapassa o teto; os mais antigos saem primeiro | Soma dos tamanhos e identidades antes/depois |
| DEV-7 | Identificar o editor da tentativa | Abrir a sessão depois de reiniciar | Mostrar o identificador do app em foco no início, ou indisponível, nunca título, URL ou documento | Metadado opcional; registros v1 continuam legíveis |
| DEV-8 | Explicar falhas conhecidas | Comparar recusa de escrita, confirmação divergente e erro sem classificação | A etapa distingue o sinal técnico observado; quando desconhecido não inventa uma causa nem grava a mensagem do erro | Motivos enumerados na etapa e no JSON |
| DEV-9 | Anotar o sintoma observado | Em uma sessão com etapas OK, selecionar que o texto saiu incorreto; reabrir e remover a marcação | A observação opcional persiste separada das etapas, sem texto livre; não altera os resultados nem renova a retenção | Sessão antes/depois, inclusive após reabertura |

v2 acrescenta DEV-7–9 a pedido do usuário. Horário, tempos, resultados, privacidade e limites da v1 permanecem.
