vim.g.netrw_banner = 0
vim.g.netrw_liststyle = 3 -- tree view
vim.g.netrw_browse_split = 4 -- open files in the previous window
vim.g.netrw_altv = 1
vim.g.netrw_winsize = 25
vim.g.netrw_aleft = 1

local function find_executable(candidates)
  for _, candidate in ipairs(candidates) do
    if vim.fn.executable(candidate) == 1 then return candidate end
  end
end

-- Prefer PowerShell 7 (pwsh); fall back to Windows PowerShell when unavailable.
-- Store/MSIX installs expose a zero-byte WindowsApps alias that jobstart cannot
-- spawn, so resolve the real packaged executable first.
local function resolve_pwsh()
  local direct = find_executable { 'C:/Program Files/PowerShell/7/pwsh.exe', 'C:/Program Files/PowerShell/7-preview/pwsh.exe' }
  if direct then return direct end

  local cache_dir = vim.fn.stdpath 'cache'
  local cache_file = vim.fs.joinpath(cache_dir, 'pwsh_path')
  local f = io.open(cache_file, 'r')
  if f then
    local cached = vim.trim(f:read '*l' or '')
    f:close()
    if cached ~= '' and vim.fn.executable(cached) == 1 then return cached end
  end

  -- Store/MSIX installs live under a versioned WindowsApps folder that Neovim
  -- cannot list directly; ask Windows for the package location once and cache it.
  local out = vim.fn.systemlist { 'powershell.exe', '-NoLogo', '-NoProfile', '-Command', '(Get-AppxPackage Microsoft.PowerShell).InstallLocation' }
  for _, line in ipairs(out) do
    local root = vim.trim(line)
    local candidate = vim.fs.joinpath(root, 'pwsh.exe')
    if root ~= '' and vim.fn.executable(candidate) == 1 then
      vim.fn.mkdir(cache_dir, 'p')
      local w = io.open(cache_file, 'w')
      if w then
        w:write(candidate)
        w:close()
      end
      return candidate
    end
  end

  local from_path = vim.fn.exepath 'pwsh'
  if from_path ~= '' then return from_path end
  local windows_powershell = vim.fn.exepath 'powershell.exe'
  if windows_powershell ~= '' then return windows_powershell end
  return 'powershell.exe'
end
vim.g.pwsh_path = resolve_pwsh()

-- Git Bash explicitly (a bare `bash` on PATH may resolve to WSL's bash.exe).
local git_bash = find_executable { 'C:/Program Files/Git/bin/bash.exe', 'C:/Program Files/Git/usr/bin/bash.exe', 'C:/Program Files (x86)/Git/bin/bash.exe' }
if not git_bash then
  local git = vim.fn.exepath 'git'
  if git ~= '' then
    local candidate = vim.fs.joinpath(vim.fs.dirname(vim.fs.dirname(git)), 'bin', 'bash.exe')
    if vim.fn.executable(candidate) == 1 then git_bash = candidate end
  end
end
vim.g.git_bash_path = git_bash or 'bash.exe'

-- Do not set clipboard=unnamedplus: d/c/x would overwrite Windows clipboard.
-- `y`/`Y` still go to `+` via keymaps. This provider is only for WSL `+`/`*`.
if vim.fn.has 'wsl' == 1 then
  if vim.fn.executable 'win32yank.exe' == 1 then
    vim.g.clipboard = {
      name = 'win32yank-wsl',
      copy = {
        ['+'] = 'win32yank.exe -i --crlf',
        ['*'] = 'win32yank.exe -i --crlf',
      },
      paste = {
        ['+'] = 'win32yank.exe -o --lf',
        ['*'] = 'win32yank.exe -o --lf',
      },
      cache_enabled = 0,
    }
  else
    vim.g.clipboard = {
      name = 'WslClipboard',
      copy = {
        ['+'] = 'clip.exe',
        ['*'] = 'clip.exe',
      },
      paste = {
        ['+'] = 'powershell.exe -NoProfile -NonInteractive -command [Console]::Out.Write($(Get-Clipboard -Raw).tostring().replace("`r", ""))',
        ['*'] = 'powershell.exe -NoProfile -NonInteractive -command [Console]::Out.Write($(Get-Clipboard -Raw).tostring().replace("`r", ""))',
      },
      cache_enabled = 0,
    }
  end
end

-- Avoid word wrap
vim.opt.wrap = false

-- Modelines run text from the file as Vim commands. CodeCompanion/checktime
-- plus leftover CRLF produced E488. Editor settings live in this config.
vim.opt.modeline = false
vim.opt.modelines = 0
vim.opt.modelineexpr = false

-- Treesitter folds are not enabled on FileType (they freeze large C# buffers).
-- foldlevel stays high so manual folds do not collapse the file on open.
vim.opt.foldlevel = 99
vim.opt.foldlevelstart = 99
vim.opt.foldenable = true

vim.opt.diffopt:append 'vertical'
vim.opt.diffopt:append 'algorithm:histogram'
vim.opt.diffopt:append 'indent-heuristic'

-- Use spaces instead of real tabs (true = spaces, false = tabs)
vim.opt.expandtab = true

-- 4 spaces: aligns with typical .NET / EditorConfig (C#). Prettier uses .prettierrc per repo.
vim.opt.shiftwidth = 4
vim.opt.tabstop = 4
vim.opt.softtabstop = 4
