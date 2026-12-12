# sashimono-editor

[指物 (Sashimono)](https://github.com/Coltsvanilla/sashimono) のテキストエディター。[Goose](https://github.com/aardappel/goose) だけで書いた(C のコードはない)。
A small tabbed text editor for the Sashimono Linux distribution, written in pure Goose.

- メモ帳のように使える、タブつきのエディター
- 文字コード: UTF-8、UTF-8(BOM つき)、Shift_JIS(CP932)、EUC-JP、UTF-16LE/BE。開くときに自動で見分け、「文字コード」メニューで選び直せる。保存は、開いたときの文字コードと改行(LF / CRLF)のまま
- 検索、置換、すべて置換、行へ移動
- 閉じたとき(窓の ×)に保存していないタブがあれば、`~/.cache/sashimono-editor/` に写しを残す
- 日本語の画面(Noto Sans Mono CJK JP)。窓と描画は Goose の gfx(SDL3 の GPU。Linux では Vulkan)、操作と編集は ui(Nuklear)

## 使い方

```
sashimono-editor [ファイル ...]
```

| キー | 動き |
|---|---|
| Ctrl+N / Ctrl+O | 新規 / 開く |
| Ctrl+S / Ctrl+Shift+S | 保存 / 名前を付けて保存 |
| Ctrl+W / Ctrl+Q | タブを閉じる / 終わる |
| Ctrl+Tab | 次のタブ |
| Ctrl+F / Ctrl+H | 検索 / 置換 |
| F3 / Shift+F3 | 次 / 前を検索 |
| Ctrl+G | 行へ移動 |
| Ctrl+Z / Ctrl+Y | 元に戻す / やり直し |
| Ctrl+C / X / V / A | コピー / 切り取り / 貼り付け / すべて選択 |

試験用の引数: `--frames N`、`--shot 出力.png`、`--type 文字`、`--find 文字`、`--replace 文字`、`--dialog open|saveas|goto|close`。

## 作り方

必要なもの: Goose(`-DGOOSE_BUILTIN_LIBS=gfx` で作ったもの)、Vulkan のドライバ(Mesa など)、Noto Sans Mono CJK JP(`/usr/share/fonts/noto-cjk/NotoSansMonoCJKjp-Regular.otf`)。

```
goose build editor.goose -o sashimono-editor
```

`cp932.tbl`(CP932 → Unicode の変換表。Python の cp932 の変換から作った。先頭バイト 0x81〜0xFC × 後ろのバイト 0x40〜0xFC の u16 リトルエンディアン、46,872 バイト)は、`/usr/share/sashimono-editor/cp932.tbl`、なければ実行した場所に置く。

## 試験

文字コードの変換(`textenc.goose`)は、画面なしで試せる。

```
bash test/run-test.sh
```

## 既知の制限

- 日本語入力(IME): ibus-mozc で確定まで入力できることを VM で確かめた。変換中の文字(下線つきの未確定の文字)は、エディターの中ではなく、IME の候補の窓(窓の左下)に出る(gfx が、確定した文字しか渡さず、カーソルの位置も IME に伝えないため)
- 色分け(シンタックスハイライト)、折り返しの設定の保存、複数の窓はない

## ライセンス

MIT。[LICENSE](LICENSE) を見てください。
