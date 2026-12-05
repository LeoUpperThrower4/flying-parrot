# Planejamento confirmado — Configurações → Developer

## Quem usa e para quê

O próprio usuário investiga o funcionamento do Flying Parrot no Mac onde ocorreu o problema. A aba Developer explica o que o app fez; o Histórico de ditados continua separado.

## Fluxo

Se um ditado não aparecer no editor, o usuário abre Configurações → Developer, localiza a sessão pelo horário e consulta as etapas em ordem: captura, transcrição e inserção. A mesma tela apresenta eventos gerais, como inicialização do app e preparo do modelo, separados das sessões.

## Regras e como conferir

- **Registro por padrão:** fazer um ditado sem abrir Developer, encerrar o app e reabri-lo. A sessão deve estar disponível sem reproduzir o problema, desde que ainda esteja dentro dos limites de retenção.
- **Diagnóstico técnico:** sessões com sucesso e com falha mostram as etapas percorridas, seus tempos e resultados. Se a transcrição terminar e a inserção falhar, deve ser possível distinguir esses resultados na sessão.
- **Privacidade:** os registros ficam neste Mac. Nem a tela nem os dados de log armazenados devem conter áudio, transcrição ou conteúdo do campo de texto.
- **Retenção:** conservar até 7 dias de logs, sem exceder 50 MB. Verificar os limites separadamente: registros vencidos são removidos mesmo abaixo de 50 MB; se o volume excederia 50 MB antes de 7 dias, descartar os registros mais antigos primeiro.

## Fora do escopo

Copiar, exportar ou enviar diagnósticos; fluxos de compartilhamento ou suporte remoto.

## Decisões delegadas à implementação

Formato de armazenamento local e mecanismo de limpeza, respeitando os limites de privacidade e retenção acima.
