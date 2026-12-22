# latexmk で lualatex -shell-escape を使う
$pdf_mode = 4;
$lualatex = 'lualatex -shell-escape -synctex=1 -interaction=nonstopmode -file-line-error %O %S';
