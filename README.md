# juliatex

Run Julia code inside a LuaLaTeX document and put the results — numbers, printed output, plots, even generated LaTeX — into the PDF.
A LaTeX counterpart of [Jlyfish](https://typst.app/universe/package/jlyfish/) for Typst.

Version 0.1.0 (2026-12-22). Full documentation: `juliatex-doc.pdf`.
Repository and bug reports: https://github.com/shimizudan/juliatex

[日本語の説明はこちら](#日本語)

```latex
\usepackage{juliatex}

The sum of 1 to 100 is \jl{sum(1:100)}.

\begin{jlcode}[width=0.6\linewidth]
using Plots
plot(sin, -π, π)
\end{jlcode}
```

| | |
|---|---|
| ![page 1](https://raw.githubusercontent.com/shimizudan/juliatex/main/images/example-1.png) | ![page 2](https://raw.githubusercontent.com/shimizudan/juliatex/main/images/example-2.png) |

([example.tex](example.tex) → [example.pdf](example.pdf))

## Features

- **One compile run.** `lualatex -shell-escape` starts Julia, runs the code and inserts the results. No watcher and no second pass.
- **Shared state.** All chunks run in order in a single Julia process, so variables and `using` carry over through the whole document.
- **REPL-like output.** The last value of a block is shown, and a trailing `;` hides it. `println` output and figures from `display(...)` appear in the order they were produced.
- **Figures.** Any value that can be shown as PDF (Plots.jl, CairoMakie, …) or PNG is inserted with `\includegraphics`.
- **Generated LaTeX.** With `raw`, a string result is inserted as LaTeX source, for example a table built in Julia. Values with a `text/latex` representation (LaTeXStrings, Latexify) are inserted as LaTeX automatically.
- **Caching.** Results are cached. If the code has not changed, Julia is not started at all.

## Requirements

- LuaLaTeX (tested with TeX Live 2026)
- Julia (tested with 1.13), with `julia` on your `PATH` or set with `\jlsetup{julia=...}`
- Compilation with `-shell-escape`

## Installation

Either copy `juliatex.sty`, `juliatex.lua` and `juliatex-server.jl` into the same folder as your `.tex` file,
or install them once for all documents:

```sh
mkdir -p "$(kpsewhich -var-value TEXMFHOME)/tex/lualatex/juliatex"
cp juliatex.sty juliatex.lua juliatex-server.jl "$(kpsewhich -var-value TEXMFHOME)/tex/lualatex/juliatex/"
```

## Compile

```sh
lualatex -shell-escape example.tex
# or, with the included latexmkrc:
latexmk example.tex
```

## Usage

### Inline

```latex
$\sqrt{2} \approx \jl{round(sqrt(2), digits=6)}$
$\int_0^1 x^2\,dx = \jl[raw]{"\\frac{1}{3}"}$   % raw: insert the string as LaTeX
```

### Blocks

```latex
\begin{jlcode}[echo=false, width=0.5\linewidth]
f(x) = x^3 - 3x
plot(f, -2.5, 2.5)
\end{jlcode}
```

`\begin{jlcode}` and `\end{jlcode}` must each be on a line of their own.
To show a `jlcode` block verbatim (in a tutorial, say) without running it, put `\jlblocksoff` on a line before it and `\jlblockson` on a line after it.

### Options

| option | meaning |
|---|---|
| `echo=false` | do not show the code |
| `output=false` | do not show the results |
| `hide` | same as `echo=false, output=false` (useful for `using ...`) |
| `eval=false` | show the code without running it |
| `raw` | insert a string result as LaTeX source |
| `width=<dim>` | figure width (default `0.7\linewidth`) |

`\jlsetup{...}` changes the defaults for the whole document. Besides the options above, it accepts:

- `julia={/path/to/julia --startup-file=no}`: the Julia command to run
- `dir=<folder>`: the cache folder (default `juliatex-cache`)
- `timeout=<seconds>`: the longest time to wait for one chunk

### Caching

Results are stored in `juliatex-cache/<jobname>/`.

- When a chunk changes, Julia is started, the earlier chunks are re-run silently to restore their state, and then that chunk and every chunk after it are run again.
- Chunks that raise an error are not cached, so they run again on the next compile (for example after you install a missing package).
- Cache files that are no longer used are deleted at the end of each run.
- Julia's own output goes to `server.log` in the cache folder.

### Customizing the look

Redefine any of the following with `\renewcommand`:

| command | what it typesets |
|---|---|
| `\juliatexecho` | the code |
| `\juliatexoutput` | a value |
| `\juliatexstdout` | printed output |
| `\juliatexfig` | a figure |
| `\juliatexerror` | an error |

Each takes one argument, a file path.

## Limitations

- `\jl{...}` reads its argument verbatim, so it cannot be used inside the argument of another command (for example `\section{\jl{...}}`).
- The code is shown without syntax highlighting.
- `-shell-escape` lets the document run any program. Only compile documents you trust.

## How it works

1. `juliatex.lua` captures `jlcode` blocks while LuaTeX reads the input lines.
2. When a chunk is reached, it sends the code to a Julia process started with `io.popen`, running `juliatex-server.jl`.
3. Julia runs the code in `Main` and writes the result to `<key>.tex`, together with any figure and text files.
4. LuaTeX waits for that file and inserts its contents.

Each cache key is a hash of all the code up to and including that chunk.

## License

[LaTeX Project Public License (LPPL) 1.3c](https://www.latex-project.org/lppl/) or later. See [LICENSE](LICENSE).

---

## 日本語

LuaLaTeX の文書の中に Julia のコードを書き，計算結果・出力・グラフ・生成した LaTeX を PDF に差し込むパッケージです。
Typst の [Jlyfish](https://typst.app/universe/package/jlyfish/) の LaTeX 版にあたります。詳しい説明（英語）は `juliatex-doc.pdf` にあります。

### 特徴

- `lualatex -shell-escape` の **1回のコンパイル** で，Julia の実行から結果の差し込みまで終わります。
- 変数や `using` は文書全体で共有されます。1つの Julia プロセスで上から順に実行するためです。
- ブロックの最後の値は REPL と同じように表示されます。`;` で終えると表示されません。
- `println` の出力と `display(...)` で出した図は，実行した順に並びます。
- PDF または PNG として保存できる値（Plots.jl，CairoMakie など）は，図として挿入されます。
- `raw` を付けると，文字列の結果が LaTeX としてそのまま入ります。Julia で作った表などに使えます。
- 結果はキャッシュされます。コードが変わっていなければ Julia を起動しません。

### インストール

`juliatex.sty`，`juliatex.lua`，`juliatex-server.jl` の3ファイルを `.tex` と同じフォルダに置きます。
どの文書からも使えるようにする場合は，上の Installation のとおり `TEXMFHOME/tex/lualatex/juliatex/` にコピーします。

### 使い方

```latex
\usepackage{juliatex}

1 から 100 までの和は \jl{sum(1:100)} です。

\begin{jlcode}[width=0.6\linewidth]
using Plots
plot(sin, -π, π)
\end{jlcode}
```

- `\begin{jlcode}` と `\end{jlcode}` は，それぞれ単独の行に書きます。
- オプションは `echo=false`（コードを出さない），`output=false`（結果を出さない），`hide`（両方とも出さない），`eval=false`（実行しない），`raw`（文字列を LaTeX として入れる），`width=...`（図の幅）です。
- `\jlsetup{...}` で文書全体の既定値を変えられます。
- `\begin{jlcode}` の書き方を verbatim で例示したいとき（チュートリアルなど）は，その前の行に `\jlblocksoff`，後の行に `\jlblockson` を書きます。
- VS Code などから起動して julia が見つからない場合は，`\jlsetup{julia={/Users/xxx/.juliaup/bin/julia --startup-file=no}}` のように場所を指定します。

### キャッシュ

結果は `juliatex-cache/<jobname>/` に保存されます。

- あるチャンクを変更すると，Julia を起動します。その前のチャンクを（状態を復元するために）裏で再実行し，変更したチャンク以降を実行し直します。
- エラーになったチャンクはキャッシュしません。
- 使われなくなったキャッシュは，コンパイルの最後に削除されます。

### 注意

- `\jl{...}` は，`\section{...}` など他のコマンドの引数の中では使えません。
- `-shell-escape` を付けると，文書から任意のプログラムを実行できるようになります。信頼できる文書だけをコンパイルしてください。

### ライセンス

[LaTeX Project Public License (LPPL) 1.3c](https://www.latex-project.org/lppl/) 以降。全文は [LICENSE](LICENSE) にあります。
