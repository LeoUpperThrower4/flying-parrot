# Preparar uma release

Atualize `CFBundleShortVersionString` e incremente `CFBundleVersion` em `App/Info.plist` e `App/Input-Info.plist`. Com a revisão final commitada e enviada ao GitHub, crie a tag correspondente nesse commit e envie-a ao remoto:

```sh
tag="v$(plutil -extract CFBundleShortVersionString raw App/Info.plist)"
git tag -a "$tag" -m "Flying Parrot $tag"
git push origin "$tag"
```

O [workflow de release](../.github/workflows/release.yml) testa o código, monta e verifica o DMG e anexa `Flying-Parrot-arm64.dmg` e `SHA256SUMS` a um **rascunho**. Também pode ser acionado manualmente selecionando a tag da versão. Confira os dois arquivos no rascunho antes de publicá-lo em **Releases**; criar a tag, por si só, não disponibiliza o download público.
