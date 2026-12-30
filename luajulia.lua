-- luajulia.lua : LuaLaTeX から Julia を実行して結果を文書に差し込む
--
-- Copyright (C) 2026 Dan Shimizu
--
-- This work may be distributed and/or modified under the
-- conditions of the LaTeX Project Public License, either version 1.3c
-- of this license or (at your option) any later version.
-- The latest version of this license is in
--   https://www.latex-project.org/lppl.txt
-- and version 1.3c or later is part of all distributions of LaTeX
-- version 2008 or later.
--
-- This work has the LPPL maintenance status `maintained'.
-- The Current Maintainer of this work is Dan Shimizu.
--
-- This work consists of the files luajulia.sty, luajulia.lua,
-- luajulia-server.jl, luajulia-doc.tex, luajulia-doc.pdf,
-- luajulia-example.tex, luajulia-example.pdf and README.md.
--
local M = {}

local lfs, md5, texio, tex = lfs, md5, texio, tex

local VERSION = "0.3.1"

local settings = {
  julia   = "julia --startup-file=no",
  dir     = "luajulia-cache",
  timeout = "600",     -- 1 チャンクあたりの上限（秒）
  cache   = "true",    -- false にすると毎回 Julia で実行し直す
  depends = "",        -- チャンクが読むファイル（内容が変わったら再実行）
  echo    = "true",
  output  = "true",
  eval    = "true",
  raw     = "false",
  width   = "0.7\\linewidth",
}

local outdir      -- 例: luajulia-cache/luajulia-example
local chain = nil -- これまでのコード等の累積ハッシュ（状態の同一性判定用）
local history = {}
local blocks, nblocks = {}, 0
local used = {}
local server = nil
local aborted = nil  -- タイムアウト等で Julia を続行できなくなったときの理由
local server_jl

local is_windows = os.type == "windows"

------------------------------------------------------------------------
-- ユーティリティ
------------------------------------------------------------------------
local function log(msg)
  texio.write_nl("term and log", "[luajulia] " .. msg)
  texio.write_nl("")
end

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

local function readfile(path)
  local f = io.open(path, "rb"); if not f then return nil end
  local s = f:read("*a"); f:close(); return s
end

local function writefile(path, s)
  local f = assert(io.open(path, "wb")); f:write(s); f:close()
end

local function mkdirs(path)
  local acc = ""
  for part in path:gmatch("[^/]+") do
    acc = (acc == "") and part or (acc .. "/" .. part)
    if not lfs.isdir(acc) then lfs.mkdir(acc) end
  end
end

------------------------------------------------------------------------
-- オプション
------------------------------------------------------------------------
-- 使えるキー。type: bool / number / string / flag（値をとらない短縮形）
-- where: setup = \luajuliasetup だけ, block = \luajuliasetup と luajuliacode, any = \luajulia でも可
local KEYS = {
  julia   = { type = "string", where = "setup"  },
  dir     = { type = "string", where = "setup"  },
  timeout = { type = "number", where = "any"    },
  cache   = { type = "bool",   where = "any"    },
  depends = { type = "string", where = "any"    },
  raw     = { type = "bool",   where = "any"    },
  echo    = { type = "bool",   where = "block"  },
  output  = { type = "bool",   where = "block"  },
  eval    = { type = "bool",   where = "block"  },
  width   = { type = "string", where = "block"  },
  hide    = { type = "flag",   where = "block"  },  -- echo=false, output=false
  noecho  = { type = "flag",   where = "block"  },  -- echo=false
}

local CONTEXT_NAME = { setup = "\\luajuliasetup", block = "luajuliacode", inline = "\\luajulia" }

local function opt_error(ctx, line, msg, help)
  local where = CONTEXT_NAME[ctx] .. (line and (", line " .. line) or "")
  tex.error("luajulia (" .. where .. "): " .. msg, help or {})
end

local function allowed(where, ctx)
  if where == "any" then return true end
  if where == "block" then return ctx ~= "inline" end
  return ctx == "setup"
end

-- "echo=false, width={0.5\linewidth}, hide" → { echo="false", ... }
-- 未知のキー・不正な値はエラーにして無視する
local function parse_opts(s, ctx, line)
  local t = {}
  s = s or ""
  local depth, cur, parts = 0, {}, {}
  for ch in s:gmatch(utf8.charpattern) do
    if ch == "{" then depth = depth + 1 elseif ch == "}" then depth = depth - 1 end
    if depth < 0 then break end
    if ch == "," and depth == 0 then parts[#parts+1] = table.concat(cur); cur = {}
    else cur[#cur+1] = ch end
  end
  if depth ~= 0 then
    opt_error(ctx, line, "unbalanced braces in the options '" .. s .. "'")
    return t
  end
  parts[#parts+1] = table.concat(cur)
  for _, p in ipairs(parts) do
    p = trim(p)
    if p ~= "" then
      local k, v = p:match("^([%a_][%w_]*)%s*=%s*(.-)$")
      if not k then k = p end
      local spec = KEYS[k]
      if not spec then
        local names = {}
        for name, sp in pairs(KEYS) do
          if allowed(sp.where, ctx) then names[#names+1] = name end
        end
        table.sort(names)
        opt_error(ctx, line, "unknown option '" .. k .. "'",
          { "Known options here: " .. table.concat(names, ", ") .. "." })
      elseif not allowed(spec.where, ctx) then
        opt_error(ctx, line, "option '" .. k .. "' cannot be used here",
          { spec.where == "setup" and "Set it with \\luajuliasetup in the preamble."
            or "It only applies to luajuliacode environments (or \\luajuliasetup)." })
      elseif spec.type == "flag" then
        if v then
          opt_error(ctx, line, "option '" .. k .. "' does not take a value")
        elseif k == "hide" then t.echo = "false"; t.output = "false"
        else t.echo = "false" end
      else
        if v then v = trim(v:gsub("^{(.*)}$", "%1")) end
        if spec.type == "bool" then
          if v == nil then v = "true" end
          if v ~= "true" and v ~= "false" then
            opt_error(ctx, line, "option '" .. k .. "' must be true or false, not '" .. v .. "'")
          else t[k] = v end
        elseif v == nil then
          opt_error(ctx, line, "option '" .. k .. "' needs a value (" .. k .. "=...)")
        elseif spec.type == "number" then
          local n = tonumber(v)
          if not n or n <= 0 then
            opt_error(ctx, line, "option '" .. k .. "' must be a positive number of seconds, not '" .. v .. "'")
          else t[k] = v end
        else
          t[k] = v
        end
      end
    end
  end
  return t
end

local function getopts(s, ctx, line)
  local o = {}
  for k, v in pairs(settings) do o[k] = v end
  for k, v in pairs(parse_opts(s, ctx, line)) do o[k] = v end
  return o
end

local function truthy(v) return v == "true" end

local function sleep(sec)
  if os.sleep then os.sleep(sec) else local t = os.clock() + sec; while os.clock() < t do end end
end

local function now() return os.gettimeofday and os.gettimeofday() or os.time() end

------------------------------------------------------------------------
-- 設定・初期化
------------------------------------------------------------------------
function M.setup(s)
  for k, v in pairs(parse_opts(s, "setup", tex.inputlineno)) do
    if (k == "julia" or k == "dir") and outdir and v ~= settings[k] then
      opt_error("setup", tex.inputlineno, "option '" .. k ..
        "' must be set before the first Julia chunk", { "Move this \\luajuliasetup to the preamble." })
    else
      settings[k] = v
    end
  end
end

-- Julia のバージョン（例: "1.13.5"）。Julia 本体は起動せず --version だけを使う。
-- 調べられないとき（-shell-escape なし等）は前回の記録を使うので，
-- その場合もキャッシュ済みの文書はコンパイルできる
local function julia_version()
  local record = outdir .. "/julia.version"
  local v
  if status.shell_escape == 1 then
    local p = io.popen(settings.julia .. " --version", "r")
    if p then
      v = (p:read("*a") or ""):match("julia version (%S+)")
      p:close()
    end
    if not v then log("could not determine the Julia version") end
  end
  local old = trim(readfile(record) or "")
  if not v then return old end
  if v ~= old then
    if old ~= "" then
      log("Julia changed from " .. old .. " to " .. v .. "; running all chunks again")
    end
    writefile(record, v .. "\n")
  end
  return v
end

local function init()
  if outdir then return end
  local job = tex.jobname:gsub('"', "")
  outdir = settings.dir:gsub("\\", "/"):gsub("/$", "") .. "/" .. job
  mkdirs(outdir)
  -- -shell-escape なしでは debug.getinfo が使えないので，下の kpse で探す
  local src = debug.getinfo and debug.getinfo(1, "S").source:gsub("^@", "") or ""
  local dir = src:match("^(.*)[/\\]") or "."
  server_jl = dir .. "/luajulia-server.jl"
  if not lfs.isfile(server_jl) then
    server_jl = kpse.find_file("luajulia-server.jl", "tex") or server_jl
  end
  -- キャッシュの「塩」: Julia の起動コマンド・バージョンやパッケージ本体が変わったら
  -- 以前の結果は使わない
  chain = md5.sumhexa(table.concat({
    VERSION, settings.julia, julia_version(), readfile(server_jl) or "" }, "\0"))
end

-- depends={a.csv, b.txt} に書かれたファイルの内容のハッシュ
local function deps_hash(s)
  local parts = {}
  for f in (s or ""):gmatch("[^,]+") do
    f = trim(f)
    if f ~= "" then
      local data = readfile(f)
      if not data then log("depends: file not found: " .. f) end
      parts[#parts+1] = f .. "=" .. (data and md5.sumhexa(data) or "missing")
    end
  end
  return table.concat(parts, "\0")
end

-- キャッシュされた .tex が参照するファイル（図・出力）がすべて残っているか
local function cache_complete(res)
  for path in res:gmatch("\\luajulia%a+{([^}]+)}") do
    if path:sub(1, #outdir + 1) == outdir .. "/" and not lfs.isfile(path) then
      return false
    end
  end
  return true
end

------------------------------------------------------------------------
-- Julia プロセス
------------------------------------------------------------------------
local function send(h, replay)
  server:write(string.format("###LUAJULIA-CHUNK %s %s %s %s\n",
    h.key, h.kind, h.raw and "1" or "0", replay and "1" or "0"))
  server:write(h.code)
  if not h.code:match("\n$") then server:write("\n") end
  server:write("###LUAJULIA-END\n")
  server:flush()
end

local function start_server()
  if status.shell_escape ~= 1 then
    aborted = "shell escape is disabled"
    tex.error("luajulia: compile with lualatex -shell-escape to run Julia (Julia を実行するには -shell-escape が必要です)")
    return false
  end
  local dead = outdir .. "/server.dead"
  os.remove(dead)
  os.remove(outdir .. "/server.pid")
  local logf = outdir .. "/server.log"
  local cmd
  if is_windows then
    cmd = string.format('%s "%s" "%s" > "%s" 2>&1 & type nul > "%s"',
      settings.julia, server_jl, outdir, logf, dead)
  else
    cmd = string.format('%s "%s" "%s" > "%s" 2>&1; touch "%s"',
      settings.julia, server_jl, outdir, logf, dead)
  end
  log("starting Julia: " .. settings.julia)
  server = io.popen(cmd, "w")
  if not server then
    aborted = "could not start Julia"
    tex.error("luajulia: could not start Julia (Julia を起動できませんでした)")
    return false
  end
  -- これまでのチャンクを再実行して状態（変数・using）を復元する
  for i = 1, #history - 1 do send(history[i], true) end
  return true
end

-- Julia プロセスを強制終了する（タイムアウト時）
local function kill_server()
  local pidfile = outdir .. "/server.pid"
  -- 起動直後で PID がまだ書かれていなければ少しだけ待つ
  local t0 = now()
  while not lfs.isfile(pidfile) and now() - t0 < 5 do sleep(0.05) end
  local pid = trim(readfile(pidfile) or "")
  if pid:match("^%d+$") then
    log("killing Julia (pid " .. pid .. ")")
    if is_windows then
      os.execute("taskkill /F /T /PID " .. pid .. " >nul 2>&1")
    else
      os.execute("kill -9 " .. pid .. " >/dev/null 2>&1")
    end
  else
    log("could not determine the PID of the Julia process")
  end
  -- 終了したプロセスのパイプには書き込まない（SIGPIPE を避ける）
  if server then pcall(function() server:close() end) end
  server = nil
  os.remove(pidfile)
end

-- 結果ファイルができるまで待つ。失敗したら理由を返す
local function wait_for(path, limit)
  local t0 = now()
  local dead = outdir .. "/server.dead"
  while not lfs.isfile(path) do
    if lfs.isfile(dead) then
      server = nil
      aborted = "Julia exited unexpectedly"
      tex.error("luajulia: Julia exited unexpectedly; see " .. outdir .. "/server.log (Julia が終了しました)")
      return aborted
    end
    if now() - t0 > limit then
      kill_server()
      aborted = "timed out after " .. limit .. " s"
      tex.error("luajulia: a Julia chunk took longer than " .. limit ..
        " s and Julia was stopped; the remaining chunks are not run." ..
        " Use the timeout option to allow more time (タイムアウトしたため Julia を停止しました)")
      return aborted
    end
    sleep(0.02)
  end
  return nil
end

-- 実行できなかったチャンクの代わりに文書に入れるエラー表示（キャッシュはしない）
local function error_result(kind, key, msg)
  if kind == "inline" then
    return "\\luajuliainlineerror{" .. msg .. "}"
  end
  local path = outdir .. "/" .. key .. "-err.txt"
  writefile(path, msg .. "\n")
  return "\\luajuliaerror{" .. path .. "}"
end

-- チャンクを実行（キャッシュがあれば使う）して結果の .tex の中身を返す
local function run(kind, code, o)
  init()
  chain = md5.sumhexa(chain .. "\0" .. code .. "\0" .. deps_hash(o.depends))
  local raw = truthy(o.raw)
  local key = md5.sumhexa(chain .. kind .. tostring(raw)):sub(1, 16)
  local h = { key = key, kind = kind, raw = raw, code = code }
  history[#history+1] = h
  used[key] = true
  local texfile = outdir .. "/" .. key .. ".tex"
  if not server and truthy(o.cache) and lfs.isfile(texfile) then
    local res = readfile(texfile)
    if res and cache_complete(res) then return key, res end
    log("cache for chunk " .. key .. " is incomplete; running it again")
  end
  if aborted then
    return key, error_result(kind, key, "not run: " .. aborted)
  end
  if not server and not start_server() then
    return key, error_result(kind, key, "not run: " .. aborted)
  end
  os.remove(texfile)
  log("running " .. kind .. " chunk " .. key)
  send(h, false)
  local limit = tonumber(o.timeout) or tonumber(settings.timeout) or 600
  local why = wait_for(texfile, limit)
  if why then return key, error_result(kind, key, why) end
  local res = readfile(texfile)
  if res and (res:find("\\luajuliaerror", 1, true) or res:find("\\luajuliainlineerror", 1, true)) then
    log("Julia error in chunk " .. key .. " (see the PDF / server.log)")
    os.remove(texfile)            -- エラーはキャッシュしない
  end
  return key, res
end

------------------------------------------------------------------------
-- TeX から呼ばれる関数
------------------------------------------------------------------------
function M.inline(optstr, code)
  local o = getopts(optstr, "inline", tex.inputlineno)
  local _, res = run("inline", code, o)
  if res then
    local s = trim(res:gsub("\r?\n", " "))
    tex.sprint(s)
  else
    tex.sprint("\\luajuliainlineerror{??}")
  end
end

function M.block(n)
  local b = blocks[n]
  if b.problem then
    opt_error("block", b.line, b.problem)
    return
  end
  local o = getopts(b.opts, "block", b.line)
  local key, res
  if truthy(o.eval) then key, res = run("block", b.code, o) end
  if truthy(o.echo) then
    init()
    local codefile = outdir .. "/" .. (key or md5.sumhexa(b.code):sub(1, 16)) .. ".jl"
    used[(key or md5.sumhexa(b.code):sub(1, 16))] = true
    writefile(codefile, (b.code:gsub("%s+$", "")) .. "\n")
    tex.print("\\luajuliaecho{" .. codefile .. "}")
  end
  if truthy(o.output) and res then
    local lines = { "\\begingroup\\def\\luajuliafigwidth{" .. o.width .. "}%" }
    for l in res:gmatch("[^\n]+") do lines[#lines+1] = l end
    lines[#lines+1] = "\\endgroup"
    tex.print(lines)
  end
end

-- \begin{luajuliacode} ... \end{luajuliacode} を入力段階で丸ごと取り込む
local capturing = nil
local capture_enabled = true
function M.set_capture(b) capture_enabled = b end
local function finish_block(extra)
  nblocks = nblocks + 1
  blocks[nblocks] = { opts = capturing.opts, line = capturing.line,
    problem = capturing.problem or extra,
    code = table.concat(capturing.lines, "\n") .. "\n" }
  capturing = nil
  return "\\luajuliablock{" .. nblocks .. "}"
end
-- LuaTeX-ja は，和文文字で終わる行の末尾に改行を無効にするコメント文字
-- （\ltjlineendcomment，既定は U+FFFFF）を付ける。コードには不要なので取り除く
local function strip_ltj_comment(line)
  local reg = luatexbase.registernumber("ltjlineendcomment")
  if not reg then return line end        -- LuaTeX-ja を使っていない
  local mark = utf8.char(tex.getcount(reg))
  if line:sub(-#mark) == mark then return line:sub(1, -#mark - 1) end
  return line
end
local function input_cb(line)
  -- nil を返すと，後に登録された関数（LuaTeX-ja など）に nil が渡ってしまう
  if not capture_enabled then return line end
  if capturing then
    line = strip_ltj_comment(line)
    local rest = line:match("^%s*\\end{luajuliacode}(.*)$")
    if rest then return finish_block() .. rest end
    -- \end{luajuliacode} が無いまま文書の終わりに来た
    if line:match("^%s*\\end{document}") then
      return finish_block("missing \\end{luajuliacode} (it must be on a line of its own)") .. line
    end
    capturing.lines[#capturing.lines+1] = line
    return "%"
  end
  local after = line:match("^%s*\\begin{luajuliacode}(.*)$")
  if after then
    capturing = { opts = "", lines = {}, line = tex.inputlineno }
    after = after:gsub("^%s+", "")
    if after:sub(1, 1) == "[" then
      local br = after:match("^%b[]")
      if br then
        capturing.opts = br:sub(2, -2)
        after = after:sub(#br + 1)
      else
        capturing.problem = "missing ']' after the options"
        after = ""
      end
    end
    -- 行の残りはコメント以外は書けない
    after = after:gsub("^%s+", "")
    if after ~= "" and after:sub(1, 1) ~= "%" then
      capturing.problem = capturing.problem or
        ("text after \\begin{luajuliacode} is not allowed ('" .. after ..
         "'); put the code on the following lines")
    end
    return "%"
  end
  return line
end
luatexbase.add_to_callback("process_input_buffer", input_cb, "luajulia.input")

function M.finish()
  if server then
    server:write("###LUAJULIA-QUIT\n")
    server:close()
    server = nil
  end
  if not outdir then return end
  os.remove(outdir .. "/server.pid")
  -- 今回使わなかった古いキャッシュを削除
  for f in lfs.dir(outdir) do
    local k = f:match("^(%x+)[%.%-]")
    if k and #k == 16 and not used[k] then os.remove(outdir .. "/" .. f) end
  end
end

return M
