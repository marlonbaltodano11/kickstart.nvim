--- Path helpers shared by the .NET modules (Roslyn workspace resolution and
--- neotest discovery) so both agree on what a path and a workspace are.
local M = {}

M.SLN_PATTERNS = { '%.sln$', '%.slnx$' }
M.PROJ_PATTERNS = { '%.csproj$', '%.fsproj$' }

--- Absolute, forward-slash path. On Windows it also resolves 8.3 short segments
--- (`C:\Users\MJBALT~1\...`), drive-letter casing and junctions: Roslyn, MSBuild
--- and the PDBs report the long form, and root comparisons are plain string
--- compares.
---@param path string
---@return string
function M.canonical(path)
  local normalized = vim.fs.normalize(vim.fn.fnamemodify(path, ':p'))
  if vim.fn.has 'win32' == 1 then
    local real = vim.uv.fs_realpath(normalized)
    if real and real ~= '' then return vim.fs.normalize(real) end
  end
  return normalized
end

---@return string|nil
function M.home_dir()
  local home = vim.env.HOME or vim.env.USERPROFILE
  if not home or home == '' then return nil end
  return M.canonical(home)
end

---@param dir string
---@param patterns string[]
---@return string[] matches Sorted canonical paths of the files in `dir` matching `patterns`
function M.list_dir_matches(dir, patterns)
  local out = {}
  local ok, handle = pcall(vim.uv.fs_scandir, dir)
  if not ok or not handle then return out end
  while true do
    local name, kind = vim.uv.fs_scandir_next(handle)
    if not name then break end
    if kind ~= 'directory' then
      for _, pattern in ipairs(patterns) do
        if name:match(pattern) then
          out[#out + 1] = M.canonical(vim.fs.joinpath(dir, name))
          break
        end
      end
    end
  end
  table.sort(out)
  return out
end

--- The search stops at the home directory so a stray `~/.git` never turns the
--- whole profile into one repository.
---@param dir string
---@return string|nil repo_root Absolute path of the directory that owns `.git`
---@return string|nil git_entry Path of the `.git` file or directory
function M.find_repo_root(dir)
  local stop = M.home_dir()
  local opts = { path = dir, upward = true, limit = 1 }
  if stop then opts.stop = stop end
  local ok, found = pcall(vim.fs.find, '.git', opts)
  if not ok or not found or not found[1] then return nil, nil end
  return M.canonical(vim.fs.dirname(found[1])), M.canonical(found[1])
end

---@param dir string
---@return boolean
local function has_dotnet_files(dir) return #M.list_dir_matches(dir, M.SLN_PATTERNS) > 0 or #M.list_dir_matches(dir, M.PROJ_PATTERNS) > 0 end

--- True when `dir` belongs to a real .NET workspace: it either holds a
--- solution/project file itself, or has one between itself and the git root it
--- belongs to. A parent folder that only *contains* unrelated repositories
--- answers `false`, which keeps discovery/preload from treating it as a single
--- project.
---@param dir string|nil
---@return boolean
function M.is_dotnet_workspace(dir)
  local start = M.canonical(dir or vim.fn.getcwd())
  if vim.fn.isdirectory(start) ~= 1 then start = M.canonical(vim.fs.dirname(start)) end

  if has_dotnet_files(start) then return true end

  local repo_root = M.find_repo_root(start)
  if not repo_root then return false end

  local current = start
  while current do
    if has_dotnet_files(current) then return true end
    if M.canonical(current) == repo_root then break end
    local parent = vim.fs.dirname(current)
    if not parent or M.canonical(parent) == M.canonical(current) then break end
    current = parent
  end

  return false
end

return M
