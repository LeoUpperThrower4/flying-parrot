<img src="App/Parrot.svg" alt="Logo do Flying Parrot" width="128">

# Flying Parrot

Flying Parrot é um dictator local para macOS. Segure **Control + Option + Espaço** em um campo de texto, fale e solte: o [Whisper](https://github.com/openai/whisper) transcreve a frase no próprio Mac usando o motor [whisper.cpp](https://github.com/ggml-org/whisper.cpp). Por padrão, o **Gemma 4** revisa a transcrição no Mac antes da entrega. Depois do primeiro preparo, os dois modelos funcionam sem internet, conta ou chave de API.

[Instalação](#instalação) · [Primeiro ditado](#primeiro-ditado) · [Desenvolvimento](#desenvolvimento) · [Como contribuir](#como-contribuir)

## Instalação

**Requisitos:** Mac com Apple Silicon e macOS 13.3 ou posterior. Para usar o `Flying Parrot.app` pronto, não é necessário instalar o Xcode.

1. Em [Releases → versão mais recente](https://github.com/LeoUpperThrower4/flying-parrot/releases/latest), em **Assets**, baixe `Flying-Parrot-arm64.dmg` e `SHA256SUMS`.
2. Na pasta dos dois arquivos, execute `shasum -a 256 -c SHA256SUMS`. Prossiga apenas se aparecer `Flying-Parrot-arm64.dmg: OK`. A soma verifica a integridade do arquivo, não a identidade de quem o publicou.
3. Abra o DMG, arraste **Flying Parrot** para **Aplicativos**, ejete a imagem e abra a cópia instalada.

<details>
<summary>O macOS não reconhece o desenvolvedor. O que fazer?</summary>

O app tem assinatura *ad hoc*, sem notarização. Se o único aviso for de desenvolvedor não identificado e você confiar na origem do arquivo, tente abrir o app e use **Ajustes do Sistema → Privacidade e Segurança → Abrir Mesmo Assim**. Em caso de alerta de malware, arquivo danificado ou bloqueio administrativo, pare. Não desative o Gatekeeper. Consulte a [orientação da Apple](https://support.apple.com/pt-br/102445).

</details>

## Primeiro ditado

1. Abra o Flying Parrot e aguarde o preparo do **Whisper small Q5_1** (190 MB) e do **Gemma 4 E2B IT Q4_0** (2,84 GB). Reserve cerca de 6 GB livres para a instalação. A revisão vem ativada. Para ditar sem chamar o Gemma 4, desative **Revisor** em **Configurações → Ditado**. Autorize **Microfone** para captar a voz e **Acessibilidade** para inserir o texto no editor.
2. Em **Configurações → Ditado**, ative **Mostrar enquanto falo** e escolha **No cursor** para ver texto normal na própria caixa em campos compatíveis. Não precisa instalar uma fonte de entrada. A opção **Flutuante** mantém as palavras junto à onda até você soltar.
3. Abra uma nota no Notas, clique no corpo da nota e segure **Control + Option + Espaço**. Diga “Lembrar de levar o carregador” e solte. A transcrição aparece onde estava o cursor. Se não houver campo gravável, o texto final vai para a área de transferência. Para cancelar o trecho em andamento, pressione **Esc**; o texto já confirmado permanece.

No menu da onda, use **Histórico** para copiar ou apagar transcrições e **Configurações** para trocar o atalho, escolher o microfone ou adicionar palavras ao vocabulário. Se o texto não aparecer no editor, consulte [Configurações → Developer](APP.md#quando-o-ditado-não-aparece-no-editor) pelo horário da tentativa.

**Onde ficam meus dados?** O áudio fica na memória, a menos que você exporte uma gravação pendente como WAV. O histórico e o vocabulário são arquivos JSON em `~/Library/Application Support/FlyingParrot/`.

## Desenvolvimento

Em um Mac Apple Silicon com Xcode selecionado, Swift 5.9+ e SDK do macOS 14+, clone o repositório e rode na raiz:

```sh
swift test --jobs 2  # executa os testes sem baixar o modelo
./package-macos.sh   # gera o .app, o DMG e o arquivo SHA256SUMS
```

Na primeira compilação, o aplicativo fica em `dist/arm64/Flying Parrot.app`. Se a pasta já existir, o script cria outra e imprime o caminho. Para testar a instalação, use o DMG dessa mesma pasta.

## Documentação

- [Interface e recuperação de ditados](APP.md)
- [Ciclo de uma sessão de ditado](docs/SESSAO.md)
- [Motor de reconhecimento e modelo](RUNTIME.md)
- [Evidências da revisão local e ensaio M1 pendente](docs/ACEITE-REVISAO-LOCAL.md)
- [Testes e limites conhecidos](ACEITE.md)
- [Como preparar uma release](docs/RELEASE.md)

## Como contribuir

Teste o Flying Parrot no editor que você usa. Relatos sobre frases que alternam entre português e inglês são especialmente úteis: a precisão nesse cenário ainda não foi validada. Ao abrir uma **issue**, inclua as versões do macOS e do app, o editor, uma frase fictícia e o que aconteceu. Não envie gravações nem histórico pessoal.

Correções, testes e melhorias na documentação são bem-vindos. Envie um **pull request** descrevendo a mudança e como você a verificou.

## Licença

O código do Flying Parrot usa a [licença MIT](LICENSE). O motor e o modelo têm [licenças próprias](RUNTIME.md).
