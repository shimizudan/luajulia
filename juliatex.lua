-- juliatex.lua : LuaLaTeX から Julia を実行して結果を文書に差し込む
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
-- This work consists of the files juliatex.sty, juliatex.lua and
-- juliatex-server.jl.
--
local M = {}

local lfs, md5, texio, tex = lfs, md5, texio, tex

local settings = {
  julia   = "julia --startup-file=no",
  dir     = "juliatex-cache",
  timeout = "3600",
  echo    = "true",
  output  = "true",
  eval    = "true",
  raw     = "false",
  width   = "0.7\\linewidth",
}

local outdir      -- 例: juliatex-cache/example
local chain = ""  -- これまでのコードの累積ハッシュ（状態の同一性判定用）
local history = {}
local blocks, nblocks = {}, 0
local used = {}
local server = nil
local server_jl

local is_windows = os.type == "windows"

------------------------------------------------------------------------
-- ユーティリティ
------------------------------------------------------------------------
local function log(msg)
  texio.write_nl("term and log", "[juliatex] " .. msg)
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

-- "echo=false, width={0.5\linewidth}, hide" → table
local function parse_opts(s)
  local t = {}
  s = s or ""
  local depth, cur, parts = 0, {}, {}
  for ch in s:gmatch(utf8.charpattern) do
    if ch == "{" then depth = depth + 1 elseif ch == "}" then depth = depth - 1 end
    if ch == "," and depth == 0 then parts[#parts+1] = table.concat(cur); cur = {}
    else cur[#cur+1] = ch end
  end
  parts[#parts+1] = table.concat(cur)
  for _, p in ipairs(parts) do
    p = trim(p)
    if p ~= "" then
      local k, v = p:match("^([%w_]+)%s*=%s*(.-)$")
      if not k then k, v = p, "true" end
      v = v:gsub("^{(.*)}$", "%1")
      if k == "hide" then t.echo = "false"; t.output = "false"
      elseif k == "noecho" then t.echo = "false"
      else t[k] = v end
    end
  end
  return t
end

local function getopts(s)
  local o = {}
  for k, v in pairs(settings) do o[k] = v end
  for k, v in pairs(parse_opts(s)) do o[k] = v end
  return o
end

local function truthy(v) return v == "true" or v == "1" or v == "yes" end

local function sleep(sec)
  if os.sleep then os.sleep(sec) else local t = os.clock() + sec; while os.clock() < t do end end
end

local function now() return os.gettimeofday and os.gettimeofday() or os.time() end

------------------------------------------------------------------------
-- 設定・初期化
------------------------------------------------------------------------
function M.setup(s)
  for k, v in pairs(parse_opts(s)) do settings[k] = v end
end

local function init()
  if outdir then return end
  local job = tex.jobname:gsub('"', "")
  outdir = settings.dir:gsub("\\", "/"):gsub("/$", "") .. "/" .. job
  mkdirs(outdir)
  local src = debug.getinfo(1, "S").source:gsub("^@", "")
  local dir = src:match("^(.*)[/\\]") or "."
  server_jl = dir .. "/juliatex-server.jl"
  if not lfs.isfile(server_jl) then
    server_jl = kpse.find_file("juliatex-server.jl", "tex") or server_jl
  end
end

------------------------------------------------------------------------
-- Julia プロセス
------------------------------------------------------------------------
local function send(h, replay)
  server:write(string.format("###JLTEX-CHUNK %s %s %s %s\n",
    h.key, h.kind, h.raw and "1" or "0", replay and "1" or "0"))
  server:write(h.code)
  if not h.code:match("\n$") then server:write("\n") end
  server:write("###JLTEX-END\n")
  server:flush()
end

local function start_server()
  if status.shell_escape ~= 1 then
    tex.error("juliatex: compile with lualatex -shell-escape to run Julia (Julia を実行するには -shell-escape が必要です)")
    return false
  end
  local dead = outdir .. "/server.dead"
  os.remove(dead)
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
    tex.error("juliatex: could not start Julia (Julia を起動できませんでした)")
    return false
  end
  -- これまでのチャンクを再実行して状態（変数・using）を復元する
  for i = 1, #history - 1 do send(history[i], true) end
  return true
end

local function wait_for(path)
  local t0 = now()
  local limit = tonumber(settings.timeout) or 3600
  local dead = outdir .. "/server.dead"
  while not lfs.isfile(path) do
    if lfs.isfile(dead) then
      tex.error("juliatex: Julia exited unexpectedly; see " .. outdir .. "/server.log (Julia が終了しました)")
      server = nil
      return false
    end
    if now() - t0 > limit then
      tex.error("juliatex: Julia timed out (タイムアウトしました)")
      return false
    end
    sleep(0.02)
  end
  return true
end

-- チャンクを実行（キャッシュがあれば使う）して結果の .tex の中身を返す
local function run(kind, code, o)
  init()
  chain = md5.sumhexa(chain .. "\0" .. code)
  local raw = truthy(o.raw)
  local key = md5.sumhexa(chain .. kind .. tostring(raw)):sub(1, 16)
  local h = { key = key, kind = kind, raw = raw, code = code }
  history[#history+1] = h
  used[key] = true
  local texfile = outdir .. "/" .. key .. ".tex"
  if not server and lfs.isfile(texfile) then
    return key, readfile(texfile)
  end
  if not server and not start_server() then return key, nil end
  os.remove(texfile)
  log("running " .. kind .. " chunk " .. key)
  send(h, false)
  if not wait_for(texfile) then return key, nil end
  local res = readfile(texfile)
  if res and (res:find("\\juliatexerror", 1, true) or res:find("\\juliatexinlineerror", 1, true)) then
    log("Julia error in chunk " .. key .. " (see the PDF / server.log)")
    os.remove(texfile)            -- エラーはキャッシュしない
  end
  return key, res
end

------------------------------------------------------------------------
-- TeX から呼ばれる関数
------------------------------------------------------------------------
function M.inline(optstr, code)
  local o = getopts(optstr)
  local _, res = run("inline", code, o)
  if res then
    local s = trim(res:gsub("\r?\n", " "))
    tex.sprint(s)
  else
    tex.sprint("\\juliatexinlineerror{??}")
  end
end

function M.block(n)
  local b = blocks[n]
  local o = getopts(b.opts)
  local key, res
  if truthy(o.eval) then key, res = run("block", b.code, o) end
  if truthy(o.echo) then
    init()
    local codefile = outdir .. "/" .. (key or md5.sumhexa(b.code):sub(1, 16)) .. ".jl"
    used[(key or md5.sumhexa(b.code):sub(1, 16))] = true
    writefile(codefile, (b.code:gsub("%s+$", "")) .. "\n")
    tex.print("\\juliatexecho{" .. codefile .. "}")
  end
  if truthy(o.output) and res then
    local lines = { "\\begingroup\\def\\juliatexfigwidth{" .. o.width .. "}%" }
    for l in res:gmatch("[^\n]+") do lines[#lines+1] = l end
    lines[#lines+1] = "\\endgroup"
    tex.print(lines)
  end
end

-- \begin{jlcode} ... \end{jlcode} を入力段階で丸ごと取り込む
local capturing = nil
local capture_enabled = true
function M.set_capture(b) capture_enabled = b end
local function input_cb(line)
  if not capture_enabled then return nil end
  if capturing then
    local rest = line:match("^%s*\\end{jlcode}(.*)$")
    if rest then
      nblocks = nblocks + 1
      blocks[nblocks] = { opts = capturing.opts, code = table.concat(capturing.lines, "\n") .. "\n" }
      capturing = nil
      return "\\juliatexblock{" .. nblocks .. "}" .. rest
    end
    capturing.lines[#capturing.lines+1] = line
    return "%"
  end
  local o = line:match("^%s*\\begin{jlcode}%s*(.-)%s*$")
  if o then
    capturing = { opts = o:match("^%[(.*)%]$") or "", lines = {} }
    return "%"
  end
  return nil
end
luatexbase.add_to_callback("process_input_buffer", input_cb, "juliatex.input")

function M.finish()
  if server then
    server:write("###JLTEX-QUIT\n")
    server:close()
    server = nil
  end
  if not outdir then return end
  -- 今回使わなかった古いキャッシュを削除
  for f in lfs.dir(outdir) do
    local k = f:match("^(%x+)[%.%-]")
    if k and #k == 16 and not used[k] then os.remove(outdir .. "/" .. f) end
  end
end

return M
