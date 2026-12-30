# luajulia

Run Julia code inside a LuaLaTeX document and put the results — numbers, printed output, plots, even generated LaTeX — into the PDF.
A LaTeX counterpart of [Jlyfish](https://typst.app/universe/package/jlyfish/) for Typst.

Version 0.3.1 (2026-12-30). Full documentation: `luajulia-doc.pdf`.
The commands were renamed in version 0.3.0; see [Changes](#changes).
Repository and bug reports: https://github.com/shimizudan/luajulia

[日本語の説明はこちら](#日本語)

```latex
\usepackage{luajulia}

The sum of 1 to 100 is \luajulia{sum(1:100)}.

\begin{luajuliacode}[width=0.6\linewidth]
using Plots
plot(sin, -π, π)
\end{luajuliacode}
```

| | |
|---|---|
| ![page 1](https://raw.githubusercontent.com/shimizudan/luajulia/main/images/example-1.png) | ![page 2](https://raw.githubusercontent.com/shimizudan/luajulia/main/images/example-2.png) |

([luajulia-example.tex](luajulia-example.tex) → [luajulia-example.pdf](luajulia-example.pdf))

## Features

- **One compile run.** `lualatex -shell-escape` starts Julia, runs the code and inserts the results. No watcher and no second pass.
- **Shared state.** All chunks run in order in a single Julia process, so variables and `using` carry over through the whole document.
- **REPL-like output.** The last value of a block is shown, and a trailing `;` hides it. `println` output and figures from `display(...)` appear in the order they were produced.
- **Figures.** Any value that can be shown as PDF (Plots.jl, CairoMakie, …) or PNG is inserted with `\includegraphics`.
- **Generated LaTeX.** With `raw`, a string result is inserted as LaTeX source, for example a table built in Julia. Values with a `text/latex` representation (LaTeXStrings, Latexify) are inserted as LaTeX automatically.
- **Caching.** Results are cached. If nothing has changed, no Julia session is started.

## Requirements

- LuaLaTeX (tested with TeX Live 2026)
- Julia (tested with 1.13.6 on macOS; the Windows code is untested), with `julia` on your `PATH` or set with `\luajuliasetup{julia=...}`
- Compilation with `-shell-escape`

## Installation

Either copy `luajulia.sty`, `luajulia.lua` and `luajulia-server.jl` into the same folder as your `.tex` file,
or install them once for all documents:

```sh
mkdir -p "$(kpsewhich -var-value TEXMFHOME)/tex/lualatex/luajulia"
cp luajulia.sty luajulia.lua luajulia-server.jl "$(kpsewhich -var-value TEXMFHOME)/tex/lualatex/luajulia/"
```

## Compile

```sh
lualatex -shell-escape luajulia-example.tex
```

To use `latexmk`, put these lines in a file named `latexmkrc` next to your document:

```perl
$pdf_mode = 4;
$lualatex = 'lualatex -shell-escape %O %S';
```

## Usage

### Inline

```latex
$\sqrt{2} \approx \luajulia{round(sqrt(2), digits=6)}$
$\int_0^1 x^2\,dx = \luajulia[raw]{"\\frac{1}{3}"}$   % raw: insert the string as LaTeX
```

### Blocks

```latex
\begin{luajuliacode}[echo=false, width=0.5\linewidth]
f(x) = x^3 - 3x
plot(f, -2.5, 2.5)
\end{luajuliacode}
```

`\begin{luajuliacode}` and `\end{luajuliacode}` must each be on a line of their own.
To show a `luajuliacode` block verbatim (in a tutorial, say) without running it, put `\luajuliablocksoff` on a line before it and `\luajuliablockson` on a line after it.

### Options

| option | meaning |
|---|---|
| `echo=false` | do not show the code |
| `output=false` | do not show the results |
| `hide` | same as `echo=false, output=false` (useful for `using ...`) |
| `eval=false` | show the code without running it |
| `raw` | insert a string result as LaTeX source |
| `width=<dim>` | figure width (default `0.7\linewidth`) |
| `timeout=<seconds>` | time limit for one chunk (default `600`); Julia is stopped when it is exceeded |
| `cache=false` | run the code even if there is a cached result |
| `depends={a.csv, b.csv}` | files the code reads; if their contents change, the code runs again |

`\luajulia` accepts only `raw`, `timeout`, `cache` and `depends`. Unknown options and invalid values cause an error message.

`\luajuliasetup{...}` changes the defaults for the whole document. Besides the options above, it accepts the following, before the first Julia code:

- `julia={/path/to/julia --startup-file=no}`: the Julia command to run
- `dir=<folder>`: the cache folder (default `luajulia-cache`)

### Caching

Results are stored in `luajulia-cache/<jobname>/`.

- When a chunk changes, Julia is started, the earlier chunks are re-run silently to restore their state, and then that chunk and every chunk after it are run again.
- The same happens when the Julia command, the Julia version, the package itself or a file named in `depends` changes.
- Updates of Julia packages are not detected. Delete the cache folder after updating them.
- If every result is in the cache, the document also compiles without `-shell-escape`.
- Chunks that raise an error are not cached, so they run again on the next compile (for example after you install a missing package).
- Cache files that are no longer used are deleted at the end of each run.
- Julia's own output goes to `server.log` in the cache folder.

### Customizing the look

Redefine any of the following with `\renewcommand`:

| command | what it typesets |
|---|---|
| `\luajuliaecho` | the code |
| `\luajuliaoutput` | a value |
| `\luajuliastdout` | printed output |
| `\luajuliafig` | a figure |
| `\luajuliaerror` | an error |

Each takes one argument, a file path.

## Limitations

- `\luajulia{...}` reads its argument verbatim, so it cannot be used inside the argument of another command (for example `\section{\luajulia{...}}`).
- The code is shown without syntax highlighting.
- Code in a document must not read from standard input.
- With `output=false` or `hide`, errors are reported only in the log, not in the PDF.
- `-shell-escape` lets the document run any program. Only compile documents you trust.

## How it works

1. `luajulia.lua` captures `luajuliacode` blocks while LuaTeX reads the input lines.
2. When a chunk is reached, it sends the code to a Julia process started with `io.popen`, running `luajulia-server.jl`.
3. Julia runs the code in `Main` and writes the result to `<key>.tex`, together with any figure and text files.
4. LuaTeX waits for that file and inserts its contents.

Each cache key is a hash of all the code up to and including that chunk, the files named in `depends`, the Julia command and version, and the package itself.

## Changes

### 0.3.1 (2026-12-30)

- Fixed: with LuaTeX-ja, a code line ending in a Japanese character got an extra character (U+FFFFF) at its end. The line was joined to the next one in the PDF, and the character was also passed to Julia, where it could change strings or cause errors.
- Fixed: loading the package made LuaTeX-ja add a space at every line break after a Japanese character in the document text. Existing Japanese documents may get slightly different line breaks.
- Fixed: loading LuaTeX-ja after `luajulia` stopped the compilation with an error.

### 0.3.0 (2026-12-29)

- Renamed the user commands, because PythonTeX already uses `\jl` and `jlcode` for its Julia support. There are no aliases for the old names, so existing documents must be changed:

| old name | new name |
|---|---|
| `\jl` | `\luajulia` |
| `jlcode` | `luajuliacode` |
| `\jlsetup` | `\luajuliasetup` |
| `\jlblocksoff`, `\jlblockson` | `\luajuliablocksoff`, `\luajuliablockson` |

- Renamed `example.tex` to `luajulia-example.tex`.
- `latexmkrc` is no longer part of the CTAN archive; its contents are shown under [Compile](#compile).

### 0.2.0 (2026-12-25)

- Renamed from `juliatex` to `luajulia`, because CTAN reserves the suffix "tex" for TeX engines and distributions. Load `luajulia` instead of `juliatex`, and rename any redefined `\juliatex...` commands to `\luajulia...`. `\jl`, `jlcode` and `\jlsetup` keep their names.
- Julia is stopped when a chunk exceeds the time limit. The default limit is now 600 seconds instead of 3600.
- The cache takes the Julia command and version and the package itself into account. New options `cache` and `depends`.
- Unknown options and invalid values cause an error message.
- Documents whose results are all cached compile without `-shell-escape`.

### 0.1.0 (2026-12-22)

- First release, as `juliatex`.

## License

[LaTeX Project Public License (LPPL) 1.3c](https://www.latex-project.org/lppl/) or later. See [LICENSE](LICENSE).

---

## 日本語

LuaLaTeX の文書の中に Julia のコードを書き，計算結果・出力・グラフ・生成した LaTeX を PDF に差し込むパッケージです。
Typst の [Jlyfish](https://typst.app/universe/package/jlyfish/) の LaTeX 版にあたります。詳しい説明（英語）は `luajulia-doc.pdf` にあります。

v0.3.0 でコマンド名を変えました（PythonTeX との衝突を避けるため）。以前の文書では `\jl` を `\luajulia`，`jlcode` を `luajuliacode`，`\jlsetup` を `\luajuliasetup` に書き換えてください。旧名は使えません。

### 特徴

- `lualatex -shell-escape` の **1回のコンパイル** で，Julia の実行から結果の差し込みまで終わります。
- 変数や `using` は文書全体で共有されます。1つの Julia プロセスで上から順に実行するためです。
- ブロックの最後の値は REPL と同じように表示されます。`;` で終えると表示されません。
- `println` の出力と `display(...)` で出した図は，実行した順に並びます。
- PDF または PNG として保存できる値（Plots.jl，CairoMakie など）は，図として挿入されます。
- `raw` を付けると，文字列の結果が LaTeX としてそのまま入ります。Julia で作った表などに使えます。
- 結果はキャッシュされます。何も変わっていなければ Julia でコードを実行し直しません。

### インストール

`luajulia.sty`，`luajulia.lua`，`luajulia-server.jl` の3ファイルを `.tex` と同じフォルダに置きます。
どの文書からも使えるようにする場合は，上の Installation のとおり `TEXMFHOME/tex/lualatex/luajulia/` にコピーします。

### 使い方

```latex
\usepackage{luajulia}

1 から 100 までの和は \luajulia{sum(1:100)} です。

\begin{luajuliacode}[width=0.6\linewidth]
using Plots
plot(sin, -π, π)
\end{luajuliacode}
```

- `\begin{luajuliacode}` と `\end{luajuliacode}` は，それぞれ単独の行に書きます。
- オプションは `echo=false`（コードを出さない），`output=false`（結果を出さない），`hide`（両方とも出さない），`eval=false`（実行しない），`raw`（文字列を LaTeX として入れる），`width=...`（図の幅），`timeout=秒数`（1チャンクの制限時間，既定は600秒），`cache=false`（毎回実行する），`depends={a.csv}`（コードが読むファイル。内容が変わると再実行する）です。
- `\luajuliasetup{...}` で文書全体の既定値を変えられます。
- `\begin{luajuliacode}` の書き方を verbatim で例示したいとき（チュートリアルなど）は，その前の行に `\luajuliablocksoff`，後の行に `\luajuliablockson` を書きます。
- VS Code などから起動して julia が見つからない場合は，`\luajuliasetup{julia={/Users/xxx/.juliaup/bin/julia --startup-file=no}}` のように場所を指定します。

### キャッシュ

結果は `luajulia-cache/<jobname>/` に保存されます。

- あるチャンクを変更すると，Julia を起動します。その前のチャンクを（状態を復元するために）裏で再実行し，変更したチャンク以降を実行し直します。
- Julia のコマンドやバージョン，パッケージ本体，`depends` のファイルが変わったときも実行し直します。
- Plots など Julia のパッケージの更新は検出しません。更新したらキャッシュのフォルダを削除してください。
- エラーになったチャンクはキャッシュしません。
- 使われなくなったキャッシュは，コンパイルの最後に削除されます。

### 注意

- `\luajulia{...}` は，`\section{...}` など他のコマンドの引数の中では使えません。
- `-shell-escape` を付けると，文書から任意のプログラムを実行できるようになります。信頼できる文書だけをコンパイルしてください。

### ライセンス

[LaTeX Project Public License (LPPL) 1.3c](https://www.latex-project.org/lppl/) 以降。全文は [LICENSE](LICENSE) にあります。
