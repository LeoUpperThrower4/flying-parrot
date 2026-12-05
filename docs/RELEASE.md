# Preparar a release v0.1

Com a revisão final commitada e enviada ao GitHub, crie a tag nesse commit e envie-a ao remoto:

```sh
git tag -a v0.1 -m 'Flying Parrot v0.1'
git push origin v0.1
```

O [workflow de release](../.github/workflows/release.yml) testa o código, monta e verifica o DMG e anexa `Flying-Parrot-arm64.dmg` e `SHA256SUMS` a um **rascunho**. Também pode ser acionado manualmente selecionando a tag `v0.1`. Confira os dois arquivos no rascunho antes de publicá-lo em **Releases**; criar a tag, por si só, não disponibiliza o download público.
