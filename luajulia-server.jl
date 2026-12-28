# luajulia-server.jl
#
# Copyright (C) 2026 Dan Shimizu
#
# This work may be distributed and/or modified under the
# conditions of the LaTeX Project Public License, either version 1.3c
# of this license or (at your option) any later version.
# The latest version of this license is in
#   https://www.latex-project.org/lppl.txt
# and version 1.3c or later is part of all distributions of LaTeX
# version 2008 or later.
#
# This work has the LPPL maintenance status `maintained'.
# The Current Maintainer of this work is Dan Shimizu.
#
# This work consists of the files luajulia.sty, luajulia.lua,
# luajulia-server.jl, luajulia-doc.tex, luajulia-doc.pdf,
# luajulia-example.tex, luajulia-example.pdf and README.md.
#
# LuaLaTeX (luajulia.lua) から起動され，標準入力で受け取ったコードを順に実行し，
# 結果を <outdir>/<key>.tex に書き出す常駐プロセス。
# すべてのチャンクは同じ Main モジュールで実行されるので変数は共有される。

module LuaJuliaServer

# Plots(GR) がウィンドウを開かないようにする
haskey(ENV, "GKSwstype") || (ENV["GKSwstype"] = "100")

mutable struct Ctx
    outdir::String
    key::String
    inline::Bool
    raw::Bool
    replay::Bool
    items::Vector{Tuple{Symbol,String}}   # (:text|:value|:tex|:fig, 内容)
    nfig::Int
    capfile::String
    pos::Int
end

const CTX = Ref{Union{Nothing,Ctx}}(nothing)

texescape(s::AbstractString) = replace(s,
    '\\' => "\\textbackslash{}", '{' => "\\{", '}' => "\\}", '$' => "\\\$",
    '&' => "\\&", '#' => "\\#", '^' => "\\^{}", '_' => "\\_", '%' => "\\%",
    '~' => "\\~{}")

# --- 標準出力の取り込み -------------------------------------------------------
function flushcap!(c::Ctx)
    flush(stdout)
    bytes = read(c.capfile)
    if length(bytes) > c.pos
        push!(c.items, (:text, String(bytes[c.pos+1:end])))
        c.pos = length(bytes)
    end
end

# --- 値を出力項目に変換 -------------------------------------------------------
function emit!(c::Ctx, x)
    c.replay && return
    if x isa AbstractString && c.raw
        push!(c.items, (:tex, String(x)))
    elseif !(x isa AbstractString) && showable(MIME("application/pdf"), x)
        c.nfig += 1
        path = "$(c.outdir)/$(c.key)-$(c.nfig).pdf"
        open(io -> show(io, MIME("application/pdf"), x), path, "w")
        push!(c.items, (:fig, path))
    elseif !(x isa AbstractString) && showable(MIME("image/png"), x)
        c.nfig += 1
        path = "$(c.outdir)/$(c.key)-$(c.nfig).png"
        open(io -> show(io, MIME("image/png"), x), path, "w")
        push!(c.items, (:fig, path))
    elseif showable(MIME("text/latex"), x)          # LaTeXStrings, Latexify など
        push!(c.items, (:tex, sprint(show, MIME("text/latex"), x)))
    elseif c.inline
        push!(c.items, (:value, sprint(print, x)))
    else
        push!(c.items, (:value, repr(MIME("text/plain"), x; context = :limit => true)))
    end
end

# display(p) をチャンクの中で呼んだときに図・値を取り込むディスプレイ
struct TeXDisplay <: AbstractDisplay end
function Base.display(::TeXDisplay, x)
    c = CTX[]
    c === nothing && throw(MethodError(display, (x,)))
    flushcap!(c)
    Base.invokelatest(emit!, c, x)
    nothing
end
Base.display(d::TeXDisplay, ::MIME, x) = display(d, x)

# using Plots などで別のディスプレイが積まれても常に一番上に置く
function ensure_display()
    ds = Base.Multimedia.displays
    if !(ds[end] isa TeXDisplay)
        filter!(d -> !(d isa TeXDisplay), ds)
        pushdisplay(TeXDisplay())
    end
end

function ends_with_semicolon(code::AbstractString)
    lines = [rstrip(l) for l in split(code, '\n')]
    while !isempty(lines) && (isempty(lines[end]) || startswith(lstrip(lines[end]), "#"))
        pop!(lines)
    end
    !isempty(lines) && endswith(lines[end], ';')
end

function evalcode(code::AbstractString, key::AbstractString)
    ex = Meta.parseall(code; filename = "luajulia-chunk")
    val = nothing
    lnn = nothing
    for e in ex.args
        if e isa LineNumberNode
            lnn = e
            continue
        end
        ensure_display()
        # 式ごとに最新の world で評価する（同じチャンク内の using で読み込んだメソッドも使えるように）
        val = Base.invokelatest(Core.eval, Main, lnn === nothing ? e : Expr(:toplevel, lnn, e))
    end
    val
end

function write_result(c::Ctx, err)
    lines = String[]
    infigs = false
    for (i, (kind, v)) in enumerate(c.items)
        # 連続する図は1つの luajuliafigures 環境にまとめて横に並べる
        if !c.inline && kind == :fig && !infigs
            push!(lines, "\\begin{luajuliafigures}"); infigs = true
        elseif !c.inline && kind != :fig && infigs
            push!(lines, "\\end{luajuliafigures}"); infigs = false
        end
        if c.inline
            kind == :fig   && push!(lines, "\\luajuliainlinefig{$v}")
            kind == :tex   && push!(lines, v)
            kind in (:text, :value) && push!(lines, texescape(strip(v)))
        else
            if kind == :fig
                push!(lines, "\\luajuliafig{$v}")
            elseif kind == :tex
                push!(lines, v)
            else
                s = rstrip(v, '\n')
                isempty(s) && continue
                path = "$(c.outdir)/$(c.key)-o$(i).txt"
                write(path, s * "\n")
                push!(lines, kind == :text ? "\\luajuliastdout{$path}" : "\\luajuliaoutput{$path}")
            end
        end
    end
    infigs && push!(lines, "\\end{luajuliafigures}")
    if err !== nothing
        msg = sprint(showerror, err)
        if c.inline
            push!(lines, "\\luajuliainlineerror{$(texescape(first(split(msg, '\n'))))}")
        else
            path = "$(c.outdir)/$(c.key)-err.txt"
            write(path, msg * "\n")
            push!(lines, "\\luajuliaerror{$path}")
        end
    end
    final = "$(c.outdir)/$(c.key).tex"
    tmp = final * ".tmp"
    write(tmp, join(lines, "\n") * "\n")
    mv(tmp, final; force = true)            # 書き終わってから見えるようにする
end

function runchunk(outdir, key, inline, raw, replay, code)
    capfile = "$(outdir)/$(key).stdout"
    c = Ctx(outdir, key, inline, raw, replay, Tuple{Symbol,String}[], 0, capfile, 0)
    CTX[] = c
    err = nothing
    val = nothing
    open(capfile, "w") do io
        redirect_stdout(io) do
            try
                val = evalcode(code, key)
            catch e
                err = e
            end
            flush(stdout)
        end
    end
    flushcap!(c)
    if err === nothing && val !== nothing && !ends_with_semicolon(code)
        try
            Base.invokelatest(emit!, c, val)
        catch e
            err = e
        end
    end
    CTX[] = nothing
    rm(capfile; force = true)
    err !== nothing && (println(stderr, "[luajulia] error in chunk $key:"); showerror(stderr, err); println(stderr))
    replay || write_result(c, err)
end

function main()
    outdir = ARGS[1]
    # タイムアウト時に LuaLaTeX 側から強制終了できるように PID を知らせる
    write("$(outdir)/server.pid", string(getpid()))
    pushdisplay(TeXDisplay())
    println("[luajulia] server started (Julia $(VERSION))")
    while !eof(stdin)
        line = readline(stdin)
        line == "###LUAJULIA-QUIT" && break
        startswith(line, "###LUAJULIA-CHUNK ") || continue
        _, key, kind, raw, replay = split(line)
        buf = IOBuffer()
        while !eof(stdin)
            l = readline(stdin)
            l == "###LUAJULIA-END" && break
            println(buf, l)
        end
        code = String(take!(buf))
        println("[luajulia] run $key ($kind$(replay == "1" ? ", replay" : ""))")
        Base.invokelatest(runchunk, outdir, key, kind == "inline", raw == "1", replay == "1", code)
        flush(Base.stdout)
    end
end

end # module

LuaJuliaServer.main()
