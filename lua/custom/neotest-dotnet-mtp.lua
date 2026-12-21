--- .NET 10 uses MTP; neotest-dotnet still emits VSTest --logger otherwise.
--- Also normalizes NUnit [TestCase] TRX names (Account) vs treesitter (DomainProductType.Account).
local M = {}
local logger = require 'neotest.logging'

local function normalize(path)
  if not path or path == '' then return path end
  return vim.fs.normalize(path)
end

--- Windows only: `%TEMP%`, shortcuts or an 8.3 working directory can hand Neovim
--- short paths (`C:\Users\MJBALT~1\...`) while the compiler embeds the long form
--- in the PDB. netcoredbg binds breakpoints by matching the *source path* we send
--- against the path stored in the PDB, so a short/long mismatch makes every
--- breakpoint stay "pending" and never bind (verified against netcoredbg 3.2.0).
--- `uv.fs_realpath` resolves the 8.3 segments to the real long path.
---@param path string|nil
---@return string|nil
local function canonical_path(path)
  if not path or path == '' then return path end
  if vim.fn.has 'win32' ~= 1 then return normalize(path) end
  local real = vim.uv.fs_realpath(path)
  if real and real ~= '' then return normalize(real) end
  -- Target may not exist yet (e.g. a file being created): canonicalize the dir.
  local dir = vim.uv.fs_realpath(vim.fs.dirname(path))
  if dir and dir ~= '' then return normalize(vim.fs.joinpath(dir, vim.fs.basename(path))) end
  return normalize(path)
end

--- MTP/NUnit TRX shortens enum args; neotest discovery keeps full type names.
---
--- Previously this hardcoded `DomainProductType.` / `FeatureType.`, so any other
--- enum broke the match. Now every `(...)` parameter group has PascalCase type
--- qualifiers removed (`DomainProductType.Account` -> `Account`) on BOTH sides of
--- the comparison, so the transformation itself can never introduce a mismatch.
--- Non-parameterized names (dotted FQNs) are left untouched.
---@param name string
---@return string
local function normalize_test_identity(name)
  if not name then return '' end
  local out = name:gsub('%b()', function(group)
    local previous
    local iterations = 0
    repeat
      previous = group
      -- `DomainProductType.Account` -> `Account`, repeated for `A.B.C` nesting.
      group = group:gsub('(%u[%w_]*)%.(%a[%w_]*)', '%2')
      iterations = iterations + 1
    until group == previous or iterations >= 3
    return group
  end)
  return (out:gsub('%s+', ''))
end

--- Dotted FQN equality (`Ns.Class.Method` vs `Class.Method`). Not a substring match:
--- `GetAccount` must not steal `GetAccountNumbersForAliasViewAsync_...`.
local function fqn_equivalent(name, other)
  if name == other then return true end
  if name == '' or other == '' then return false end
  local longer, shorter = name, other
  if #other > #name then
    longer, shorter = other, name
  end
  if longer:sub(-#shorter) ~= shorter then return false end
  if #longer == #shorter then return true end
  return longer:sub(-#shorter - 1, -#shorter - 1) == '.'
end

local function method_at_boundary(trx_n, method)
  if not method or method == '' then return false end
  local start = 1
  while true do
    local s, e = trx_n:find(method, start, true)
    if not s then return false end
    local before = s == 1 and '' or trx_n:sub(s - 1, s - 1)
    local after = trx_n:sub(e + 1, e + 1)
    if (before == '' or before == '.') and (after == '' or after == '(') then return true end
    start = s + 1
  end
end

local function names_match(trx_fqn, node_full_name, node_name)
  local trx_n = normalize_test_identity(trx_fqn)
  local node_n = normalize_test_identity(node_full_name)

  if fqn_equivalent(trx_n, node_n) then return true end

  -- Method node without TestCase args: attach every TRX row for that method only.
  if node_name and not node_name:find('%(', 1, true) then
    local method = node_name:match '^([^%(]+)'
    if method_at_boundary(trx_n, method) then return true end
  end

  return false
end

local TESTCASE_ARGS_QUERY = [[
  (attribute_list
    (attribute
      name: (identifier) @attribute_name (#eq? @attribute_name "TestCase")
      (attribute_argument_list) @arguments
    )
  )
]]

local function is_ts_node(value) return type(value) == 'userdata' or (type(value) == 'table' and type(value.range) == 'function') end

local function resolve_capture_node(match, index)
  local value = match[index]
  if value == nil then return nil end
  if is_ts_node(value) then return value end
  if type(value) == 'table' and value[1] then
    local last = value[#value]
    if is_ts_node(last) then return last end
  end
  return nil
end

function M.build_parameterized_positions(file_path, source, captured_nodes)
  local method_name_node = captured_nodes['test.parameterized.name']
  local method_def_node = captured_nodes['test.parameterized.definition']
  local name = vim.treesitter.get_node_text(method_name_node, source)

  local base_node = {
    type = 'test',
    framework = 'nunit',
    is_class = false,
    display_name = nil,
    path = file_path,
    name = name,
    range = { method_def_node:range() },
  }

  local nodes = { base_node }
  local query = vim.treesitter.query.parse('c_sharp', TESTCASE_ARGS_QUERY)
  local capture_idx = {}
  for i, capture in ipairs(query.captures) do
    capture_idx[capture] = i
  end

  for _, match in query:iter_matches(method_def_node, source, nil, nil, { all = false }) do
    local args_node = resolve_capture_node(match, capture_idx['arguments'])
    if args_node then
      -- Strip only the attribute's own outer parentheses. The old code removed
      -- every `(`/`)`, which corrupted string arguments such as "Get(x)".
      local args_text = vim.treesitter.get_node_text(args_node, source):gsub('^%(', ''):gsub('%)$', '')
      nodes[#nodes + 1] = vim.tbl_extend('force', base_node, {
        name = name .. '(' .. args_text .. ')',
        range = { args_node:range() },
      })
    end
  end

  -- Fallback: stacked [TestCase] attributes above the method (Neovim 0.12 TS quirks).
  if #nodes == 1 then
    local lines = vim.split(source, '\n', { plain = true })
    -- Walk upward from the method name through its `method_declaration` span
    -- (and up to 50 lines above `def_line` in case a grammar variant starts the
    -- method node at the return type rather than the first attribute).
    local name_line = method_name_node:start()
    local def_line = method_def_node:start()
    local collected = {}

    for row = name_line, math.max(0, def_line - 50), -1 do
      local line = lines[row + 1]
      if not line then break end
      local row_matches = {}
      -- `%b()` keeps arguments with nested parens intact (`[TestCase("Get(x)")]`).
      for args in line:gmatch '%f[%a]TestCase%s*(%b())' do
        row_matches[#row_matches + 1] = vim.trim(args:sub(2, -2))
      end
      if #row_matches > 0 then
        for i = #row_matches, 1, -1 do
          table.insert(collected, 1, row_matches[i])
        end
      elseif row >= def_line or line:match '^%s*$' or line:match '^%s*//' or line:match '^%s*%[' then
        -- Still inside `method_declaration` (signature/attributes) or
        -- blank/comment/another attribute above it: continue upwards.
      else
        -- End of the attribute block above `method_declaration`.
        break
      end
    end

    for _, args in ipairs(collected) do
      nodes[#nodes + 1] = vim.tbl_extend('force', base_node, {
        name = name .. '(' .. args .. ')',
        range = base_node.range,
      })
    end
  end

  return nodes
end

function M.patch_nunit_testcase_discovery()
  local nunit = require 'neotest-dotnet.nunit'
  if nunit._testcase_discovery_patched then return end
  nunit._testcase_discovery_patched = true

  local original_build = nunit.build_position
  nunit.build_position = function(file_path, source, captured_nodes)
    if captured_nodes['test.parameterized.name'] then return M.build_parameterized_positions(file_path, source, captured_nodes) end
    return original_build(file_path, source, captured_nodes)
  end
end

function M.resolve_csproj(proj_root, position_path)
  proj_root = canonical_path(proj_root)
  position_path = canonical_path(position_path)

  if proj_root and proj_root:match '%.csproj$' and vim.fn.filereadable(proj_root) == 1 then return proj_root end

  local home = vim.env.HOME or vim.env.USERPROFILE
  local stop_root = home and canonical_path(home) or nil

  -- Check `proj_root` first (direct children only), then walk upward from the
  -- position's directory so deeply nested test files find their `.csproj`
  -- without ever recursing downward into unrelated folders.
  local candidates = {}
  if proj_root and proj_root ~= '' then candidates[#candidates + 1] = proj_root end
  local pos_dir = position_path and vim.fs.dirname(position_path) or nil
  if pos_dir and pos_dir ~= '' and pos_dir ~= proj_root then candidates[#candidates + 1] = pos_dir end

  for _, seed in ipairs(candidates) do
    local cur = vim.fn.isdirectory(seed) == 1 and seed or vim.fs.dirname(seed)
    local git_found = cur and vim.fs.find('.git', { path = cur, upward = true, limit = 1, stop = stop_root }) or nil
    local stop_dir = (git_found and git_found[1]) and canonical_path(vim.fs.dirname(git_found[1])) or stop_root
    while cur and cur ~= '' do
      local ok, handle = pcall(vim.uv.fs_scandir, cur)
      if ok and handle then
        while true do
          local name, kind = vim.uv.fs_scandir_next(handle)
          if not name then break end
          if kind ~= 'directory' and name:match '%.csproj$' then
            local full = canonical_path(cur .. '/' .. name)
            if full and vim.fn.filereadable(full) == 1 then return full end
          end
        end
      end
      if stop_dir and cur == stop_dir then break end
      local parent = vim.fs.dirname(cur)
      if not parent or parent == cur then break end
      cur = canonical_path(parent)
    end
  end

  return nil
end

local function as_list(value)
  if not value then return {} end
  if value._attr then return { value } end
  return value
end

local function xml_text(value)
  if type(value) == 'string' or type(value) == 'number' then return tostring(value) end
  if type(value) == 'table' and type(value[1]) == 'string' then return value[1] end
  return nil
end

local function collect_failure_text(result)
  local output = result.Output
  if not output then return nil end

  local msg = output.ErrorInfo and xml_text(output.ErrorInfo.Message)
  local stack = output.ErrorInfo and xml_text(output.ErrorInfo.StackTrace)
  if msg and vim.trim(msg) ~= '' then return vim.trim(msg .. '\n' .. (stack or '')) end

  local parts = {}
  local stdout = xml_text(output.StdOut)
  local stderr = xml_text(output.StdErr)
  if stdout and vim.trim(stdout) ~= '' then parts[#parts + 1] = stdout end
  if stderr and vim.trim(stderr) ~= '' then parts[#parts + 1] = stderr end
  if #parts == 0 then return nil end
  return table.concat(parts, '\n')
end

local function excerpt_process_log(path)
  if not path or vim.fn.filereadable(path) ~= 1 then return 'dotnet test produced no TRX and no captured output.' end

  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or not lines or #lines == 0 then return 'dotnet test produced no TRX and no captured output.' end

  local useful = {}
  for _, line in ipairs(lines) do
    if line:match '[Ee]rror' or line:match 'NU%d%d%d%d' or line:match 'MSB%d%d%d%d' then useful[#useful + 1] = line end
  end

  if #useful == 0 then
    local start = math.max(1, #lines - 39)
    for i = start, #lines do
      useful[#useful + 1] = lines[i]
    end
  elseif #useful > 40 then
    local sliced = {}
    for i = #useful - 39, #useful do
      sliced[#sliced + 1] = useful[i]
    end
    useful = sliced
  end

  return table.concat(useful, '\n')
end

local function trx_test_outcomes(output_file_path)
  local TrxUtils = require 'neotest-dotnet.utils.trx-utils'
  local parsed = TrxUtils.parse_trx(output_file_path)
  local test_results = parsed.TestRun and parsed.TestRun.Results
  if not test_results then return {} end

  local outcome_mapper = {
    Passed = 'passed',
    Failed = 'failed',
    Skipped = 'skipped',
    NotExecuted = 'skipped',
  }

  local definitions_by_id = {}
  local test_definitions = parsed.TestRun and parsed.TestRun.TestDefinitions
  if test_definitions then
    for _, definition in ipairs(as_list(test_definitions.UnitTest)) do
      if definition._attr and definition._attr.id then definitions_by_id[definition._attr.id] = definition end
    end
  end

  local outcomes = {}
  for _, result in ipairs(as_list(test_results.UnitTestResult)) do
    local attrs = result._attr or {}
    local status = outcome_mapper[attrs.outcome] or 'failed'
    local definition = attrs.testId and definitions_by_id[attrs.testId]
    local fqn

    if definition and definition.TestMethod and definition.TestMethod._attr then
      local class_name = definition.TestMethod._attr.className
      local method_name = definition._attr and definition._attr.name
      if class_name and method_name then fqn = class_name .. '.' .. method_name end
    end

    fqn = fqn or attrs.testName or attrs.testId
    if fqn then
      local error_info
      if status == 'failed' then error_info = collect_failure_text(result) end

      outcomes[#outcomes + 1] = {
        name = fqn,
        status = status,
        error_info = error_info,
      }
    end
  end

  return outcomes
end

function M.patch_nunit_matching()
  local nunit = require 'neotest-dotnet.nunit'
  if nunit._mtp_match_patch_applied then return end
  nunit._mtp_match_patch_applied = true

  function nunit.generate_test_results(output_file_path, tree, context_id)
    local NodeTreeUtils = require 'neotest-dotnet.utils.neotest-node-tree-utils'
    local test_nodes = NodeTreeUtils.get_test_nodes_data(tree)
    local outcomes = trx_test_outcomes(output_file_path)

    if #outcomes == 0 then
      return {
        [context_id] = {
          status = 'failed',
          errors = {
            {
              message = 'MTP did not produce any test results.',
            },
          },
        },
      }
    end

    local results = {}
    local used = {}
    for _, node in ipairs(test_nodes) do
      local data = node:data()
      if data.type == 'test' then
        local matched = {}
        for index, outcome in ipairs(outcomes) do
          if names_match(outcome.name, data.full_name, data.name) then
            matched[#matched + 1] = outcome
            used[index] = true
          end
        end

        if #matched > 0 then
          local status = 'passed'
          local errors = {}
          for _, outcome in ipairs(matched) do
            if outcome.status == 'failed' then
              status = 'failed'
            elseif outcome.status == 'skipped' and status == 'passed' then
              status = 'skipped'
            end
            if outcome.error_info then errors[#errors + 1] = {
              message = outcome.name .. ': ' .. outcome.error_info,
            } end
          end

          results[data.id] = {
            status = status,
            short = data.full_name .. ':' .. status,
            errors = errors,
          }
        end
      end
    end

    local leftover_errors = {}
    for index, outcome in ipairs(outcomes) do
      if not used[index] and outcome.error_info then
        leftover_errors[#leftover_errors + 1] = {
          message = (outcome.name or 'unmatched') .. ': ' .. outcome.error_info,
        }
      end
    end

    if #leftover_errors > 0 then
      results[context_id] = {
        status = 'failed',
        short = leftover_errors[1].message,
        errors = leftover_errors,
      }
    end

    return results
  end
end

function M.patch_adapter_results()
  local adapter = require 'neotest-dotnet'
  if adapter._mtp_results_patched then return end
  adapter._mtp_results_patched = true

  local original_results = adapter.results
  adapter.results = function(spec, strategy_result, tree)
    local results = original_results(spec, strategy_result, tree) or {}
    local process_output = strategy_result and strategy_result.output

    for _, result in pairs(results) do
      if process_output and result.status == 'failed' then result.output = process_output end
    end

    if not tree then return results end

    local NodeTreeUtils = require 'neotest-dotnet.utils.neotest-node-tree-utils'
    local test_nodes = NodeTreeUtils.get_test_nodes_data(tree)
    local matched_test = false
    for _, node in ipairs(test_nodes) do
      local data = node:data()
      if data.type == 'test' and results[data.id] then
        matched_test = true
        break
      end
    end

    if matched_test then return results end

    -- Suite-level miss (no TRX row mapped to a discovered test). Keep that on
    -- the file/namespace node. Painting every test red made 1 failure look like N.
    local context_id = spec and spec.context and spec.context.id
    local message_parts = {}
    if context_id and results[context_id] and results[context_id].errors then
      for _, err in ipairs(results[context_id].errors) do
        if err.message and err.message ~= '' then message_parts[#message_parts + 1] = err.message end
      end
    end

    local excerpt = excerpt_process_log(process_output)
    local excerpt_already = false
    for _, part in ipairs(message_parts) do
      if part == excerpt then
        excerpt_already = true
        break
      end
    end
    if not excerpt_already then message_parts[#message_parts + 1] = excerpt end

    local message = table.concat(message_parts, '\n')
    if context_id then
      results[context_id] = {
        status = 'failed',
        short = message,
        errors = { { message = message } },
        output = process_output,
      }
    end

    return results
  end
end

local function readable_path(path)
  if not path or path == '' then return nil end
  local candidates = {
    path,
    vim.fs.normalize(path),
    path:gsub('/', '\\'),
    path:gsub('\\', '/'),
  }
  for _, candidate in ipairs(candidates) do
    if vim.fn.filereadable(candidate) == 1 then return candidate end
  end
  return nil
end

---@param output string `dotnet msbuild -getProperty:TargetPath` stdout
---@return string|nil
local function parse_target_path(output)
  for line in (output or ''):gmatch '[^\r\n]+' do
    local candidate = vim.trim(line):gsub('^TargetPath%s*[:=]%s*', ''):gsub('^["\'](.*)["\']$', '%1')
    local readable = candidate ~= '' and readable_path(candidate) or nil
    if readable then return readable end
  end
  return nil
end

---@param csproj string
---@return string|nil
local function find_built_dll(csproj)
  local project_dir = canonical_path(vim.fs.dirname(vim.fs.normalize(csproj)))
  local project_name = vim.fn.fnamemodify(csproj, ':t:r') .. '.dll'
  -- `vim.fs.find` instead of `glob`: glob returns nothing for 8.3 short paths.
  local fallback_targets = vim.fs.find(function(name) return name == project_name end, {
    path = project_dir,
    type = 'file',
    limit = 10,
  })

  for _, target in ipairs(fallback_targets or {}) do
    local readable = readable_path(target)
    -- `ref/` holds reference assemblies (no IL to debug) and `obj/` holds the
    -- intermediate copy; netcoredbg needs the `bin/` output the PDB describes.
    if readable and not readable:match '[\\/]ref[\\/]' and not readable:match '[\\/]obj[\\/]' then return readable end
  end

  return nil
end

local function get_project_directory(project) return canonical_path(vim.fs.dirname(vim.fs.normalize(project))) end

--- Detect whether a project runs on Microsoft.Testing.Platform (MTP) or VSTest.
---
--- `dotnet test` under .NET 10 refuses to mix runners, and MTP-only flags
--- (`--report-trx`, `--no-progress`) are rejected by VSTest. A repo opts into MTP
--- either through its `.csproj`/`Directory.Build.props` or through
--- `global.json: { test: { runner: "Microsoft.Testing.Platform" } }`.
---@class MtpRunnerInfo
---@field is_mtp boolean
---@field via_global_json boolean

---@type table<string, { signature: string, info: MtpRunnerInfo }>
local runner_info_cache = {}

---@param path string
---@return string
local function mtime_key(path)
  local stat = vim.uv.fs_stat(path)
  if not stat or not stat.mtime then return '-' end
  return stat.mtime.sec .. '.' .. (stat.mtime.nsec or 0)
end

--- Directories from the project up to its git root (or the home directory).
---@param csproj string
---@return string[]
local function config_dirs(csproj)
  local repo_root = vim.fs.dirname(csproj)
  local home = vim.env.HOME or vim.env.USERPROFILE
  local find_opts = { path = repo_root, upward = true, limit = 1 }
  if home and home ~= '' then find_opts.stop = vim.fs.normalize(home) end
  local ok, found = pcall(vim.fs.find, '.git', find_opts)
  if ok and found and found[1] then repo_root = vim.fs.normalize(vim.fs.dirname(found[1])) end

  local dirs = {}
  local current = normalize(vim.fs.dirname(csproj))
  while current do
    dirs[#dirs + 1] = current
    if normalize(current) == repo_root then break end
    local parent = vim.fs.dirname(current)
    if not parent or normalize(parent) == normalize(current) then break end
    current = parent
  end
  return dirs
end

---@param path string
---@return string|nil
local function read_text(path)
  if not path or vim.fn.filereadable(path) ~= 1 then return nil end
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or type(lines) ~= 'table' then return nil end
  return table.concat(lines, '\n')
end

---@param text string|nil
---@return boolean
local function text_signals_mtp(text)
  if not text then return false end
  return text:match 'TestingPlatformDotnetTestSupport' ~= nil
    or text:match 'EnableNUnitRunner' ~= nil
    or text:match 'EnableMSTestRunner' ~= nil
    or text:match 'UseMicrosoftTestingPlatformRunner' ~= nil
    or text:match 'Microsoft%.Testing%.Platform' ~= nil
    or text:match 'Microsoft%.Testing%.Extensions%.TrxReport' ~= nil
end

---@param csproj string
---@return MtpRunnerInfo
function M.get_project_runner_info(csproj)
  csproj = normalize(csproj)
  if not csproj or csproj == '' then return { is_mtp = false, via_global_json = false } end

  -- The runner can be switched from any Directory.Build.props/global.json up to
  -- the git root, so all of them (including absent ones) are part of the key.
  local dirs = config_dirs(csproj)
  local parts = { mtime_key(csproj) }
  for _, dir in ipairs(dirs) do
    parts[#parts + 1] = mtime_key(vim.fs.joinpath(dir, 'Directory.Build.props'))
    parts[#parts + 1] = mtime_key(vim.fs.joinpath(dir, 'global.json'))
  end
  local signature = table.concat(parts, '|')

  local cached = runner_info_cache[csproj]
  if cached and cached.signature == signature then return cached.info end

  local is_mtp = text_signals_mtp(read_text(csproj))
  local via_global_json = false
  for _, dir in ipairs(dirs) do
    if not is_mtp and text_signals_mtp(read_text(vim.fs.joinpath(dir, 'Directory.Build.props'))) then is_mtp = true end
    local global_json = read_text(vim.fs.joinpath(dir, 'global.json'))
    if global_json and global_json:match '"runner"%s*:%s*"Microsoft%.Testing%.Platform"' then
      is_mtp = true
      via_global_json = true
    end
  end

  local info = { is_mtp = is_mtp, via_global_json = via_global_json }
  runner_info_cache[csproj] = { signature = signature, info = info }
  return info
end

---@param project string
---@return MtpRunnerInfo
local function runner_info_for(project)
  if not project or project == '' then return { is_mtp = false, via_global_json = false } end
  return M.get_project_runner_info(project)
end

-- Report/progress flags are always emitted by this module for the detected
-- runner; a user-supplied copy would be duplicated or invalid for the other one.
local RUNNER_VALUE_FLAGS = {
  ['-logger'] = true,
  ['--logger'] = true,
  ['--report-trx-filename'] = true,
}
local RUNNER_BOOLEAN_FLAGS = {
  ['--report-trx'] = true,
  ['--no-progress'] = true,
  ['--no-ansi'] = true,
}

---@param extra any[]|nil
---@param out any[]
local function append_user_args(extra, out)
  local i = 1
  extra = extra or {}
  while i <= #extra do
    local arg = extra[i]
    local flag = type(arg) == 'string' and (arg:match '^([^=]+)=' or arg) or nil
    if flag and RUNNER_VALUE_FLAGS[flag] then
      i = i + ((flag == arg) and 2 or 1)
    elseif flag and RUNNER_BOOLEAN_FLAGS[flag] then
      i = i + 1
    else
      table.insert(out, arg)
      i = i + 1
    end
  end
end

local function get_filter_value(filter_arg)
  if not filter_arg or filter_arg == '' then return nil end

  local value = filter_arg:match '^%-%-filter%s+(.+)$'
  return (value or filter_arg):gsub('"', '')
end

local function build_mtp_debug_args(context)
  local args = {}
  local filter_value = get_filter_value(context.filter_arg)

  if filter_value then
    table.insert(args, '--filter')
    table.insert(args, filter_value)
  end

  append_user_args(context.dotnet_additional_args, args)

  if context.results_path and context.results_path ~= '' then
    table.insert(args, '--results-directory')
    table.insert(args, vim.fn.fnamemodify(context.results_path, ':h'))
    table.insert(args, '--report-trx')
    table.insert(args, '--report-trx-filename')
    table.insert(args, vim.fn.fnamemodify(context.results_path, ':t'))
    table.insert(args, '--no-progress')
    table.insert(args, '--no-ansi')
  end

  if context.runsettings_path then
    table.insert(args, '--settings')
    table.insert(args, context.runsettings_path)
  end

  return args
end

--- Run a command asynchronously and wait for it (must be called inside a nio
--- coroutine; the neotest strategies run in one).
---
--- A hung build (locked file, credential prompt) would otherwise keep the debug
--- session waiting forever; `vim.system` kills it and reports code 124.
---@param cmd string[]
---@param cwd string|nil
---@return integer code
---@return string output
local function system_async(cmd, cwd)
  local async = require 'neotest.async'
  local future = async.control.future()
  local output = {}
  local code = -1
  vim.system(cmd, {
    cwd = cwd,
    text = true,
    timeout = vim.g.neotest_dotnet_build_timeout_ms or 300000,
  }, function(result)
    code = result.code or -1
    if result.stdout and result.stdout ~= '' then output[#output + 1] = result.stdout end
    if result.stderr and result.stderr ~= '' then output[#output + 1] = result.stderr end
    future.set()
  end)
  future.wait()
  return code, table.concat(output, '\n')
end

--- Windows only: resolve 8.3 short paths (`C:\Users\MJBALT~1\...`) in a single
--- buffer to their real long form.
---
--- netcoredbg matches breakpoint source paths against the paths stored in the PDB,
--- which are always long. A buffer opened through a short path therefore never
--- binds a breakpoint (verified: the breakpoint stays "pending" and the test runs
--- to completion). Buffers are only renamed while unmodified, so no edit state is
--- lost; `b:custom_canonical_path` prevents rework on every run.
---@param bufnr integer
---@return boolean renamed
local function canonicalize_buf(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == '' or not name:match '~%d' or vim.b[bufnr].custom_canonical_path then return false end

  local real = vim.uv.fs_realpath(name)
  -- Not a short path after all (or nothing to resolve): remember it and stop.
  if not real or real == '' or vim.fs.normalize(real) == vim.fs.normalize(name) then
    vim.b[bufnr].custom_canonical_path = true
    return false
  end

  if vim.bo[bufnr].modified then
    -- Renaming a modified buffer would drop the association with its file. Do
    -- NOT mark it done: BufEnter/BufWritePost retries once it is saved.
    logger.warn('neotest-dotnet: buffer has unsaved changes and keeps a short path: ' .. name)
    return false
  end

  local ok = pcall(vim.api.nvim_buf_set_name, bufnr, real)
  if ok then vim.b[bufnr].custom_canonical_path = true end
  return ok
end

--- Windows only: resolve 8.3 short paths in place for every loaded buffer.
---@return integer renamed
function M.canonicalize_open_buffers()
  if vim.fn.has 'win32' ~= 1 then return 0 end
  local renamed = 0
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_is_loaded(bufnr) then
      if canonicalize_buf(bufnr) then renamed = renamed + 1 end
    end
  end
  return renamed
end

--- Install the early canonicalization hook: buffers are fixed as soon as they are
--- read, long before a breakpoint is registered or a DAP session starts.
function M.setup_canonical_paths()
  if vim.fn.has 'win32' ~= 1 then return end
  local group = vim.api.nvim_create_augroup('custom-canonical-paths', { clear = true })
  -- BufWritePost retries buffers that were canonicalization candidates but
  -- still had unsaved changes when they were first seen.
  vim.api.nvim_create_autocmd({ 'BufReadPost', 'BufNewFile', 'BufEnter', 'BufWritePost' }, {
    group = group,
    callback = function(args)
      if args.buf and args.buf > 0 and vim.api.nvim_buf_is_valid(args.buf) then canonicalize_buf(args.buf) end
    end,
  })
end

--- Build the DAP launch configuration for an MTP test project.
---
--- Runs the incremental build off the UI thread (the old implementation called
--- `vim.fn.system` from `build_spec`, which froze Neovim and, worse, skipped the
--- build whenever an old DLL existed, so breakpoints landed on stale PDBs).
---
--- `program` stays the test DLL: netcoredbg spawns the correct host itself and
--- reports "Symbols loaded" for it (verified against netcoredbg 3.2.0 + .NET 10).
---@param spec neotest.RunSpec
---@return table|nil config
---@return string|nil err
function M.prepare_mtp_debug_config_async(spec)
  local ctx = spec.context or {}
  local project = ctx.project
  if not project then
    local err = 'neotest-dotnet-mtp: debug spec has no test project'
    logger.error(err)
    return nil, err
  end
  project = canonical_path(project)

  local project_dir = get_project_directory(project)

  -- Breakpoints are registered with the buffer path, so a short-path buffer
  -- would never bind against the long path recorded in the PDB.
  M.canonicalize_open_buffers()

  -- `--no-restore` first for speed; both runners use the same build command.
  local build_args = { 'dotnet', 'build', project, '-v', 'q', '--no-restore' }

  local code, build_output = system_async(build_args, project_dir)
  if code ~= 0 and build_output:match 'NETSDK1004' then
    -- Assets file missing (fresh clone): retry with restore.
    code, build_output = system_async({ 'dotnet', 'build', project, '-v', 'q' }, project_dir)
  end
  if code ~= 0 then
    local err = 'neotest-dotnet-mtp: build failed for ' .. project .. '\n' .. build_output
    logger.error(err)
    return nil, err
  end

  local msbuild_code, msbuild_output = system_async({
    'dotnet',
    'msbuild',
    project,
    '-nologo',
    '-getProperty:TargetPath',
  }, project_dir)

  local target = nil
  if msbuild_code == 0 then
    target = parse_target_path(msbuild_output)
  else
    logger.warn('neotest-dotnet-mtp: msbuild TargetPath failed (' .. tostring(msbuild_code) .. '): ' .. msbuild_output)
  end
  target = target or find_built_dll(project)
  if not target then
    local err = 'neotest-dotnet-mtp: no test DLL for ' .. project .. '. Build the test project first.'
    logger.error(err)
    return nil, err
  end

  return {
    type = (spec.dap and spec.dap.adapter_name) or 'coreclr',
    name = 'launch - netcoredbg',
    request = 'launch',
    program = canonical_path(target),
    args = build_mtp_debug_args(ctx),
    cwd = project_dir,
    console = 'internalConsole',
    stopAtEntry = false,
    justMyCode = false,
    env = {
      TESTINGPLATFORM_WAIT_ATTACH_DEBUGGER = '0',
      DOTNET_ENVIRONMENT = 'Development',
    },
  }
end

function M.patch_dap_build_spec()
  local adapter = require 'neotest-dotnet'
  if adapter._mtp_dap_build_spec_patched then return end
  adapter._mtp_dap_build_spec_patched = true

  local original_build_spec = adapter.build_spec
  local mtp_debug_strategy = require 'custom.neotest-dotnet-mtp-debug-strategy'

  adapter.build_spec = function(args)
    local wants_dap = args.strategy == 'dap'
    local specs = original_build_spec(args)

    if not wants_dap or not specs or #specs ~= 1 or not specs[1].dap then return specs end

    -- Nothing blocking happens here: the build and the config resolution run in
    -- the async strategy (lua/custom/neotest-dotnet-mtp-debug-strategy.lua).
    -- Previously `build_mtp_debug_config` shelled out with `vim.fn.system` here.
    specs[1].context = specs[1].context or {}

    -- Only MTP projects use the DLL-launch strategy. A VSTest project has no
    -- MTP entry point: launching its DLL with `coreclr` skips the VSTest host
    -- altogether, so `--filter` is ignored and no TRX is produced. Those keep
    -- upstream's netcoredbg attach strategy (dotnet test + VSTEST_HOST_DEBUG).
    M.canonicalize_open_buffers()
    local info = runner_info_for(specs[1].context.project)
    if not info.is_mtp then return specs end

    specs[1].strategy = mtp_debug_strategy

    return specs
  end
end

function M.patch_discover_positions()
  local adapter = require 'neotest-dotnet'
  if adapter._mtp_discover_patched then return end
  adapter._mtp_discover_patched = true

  local original = adapter.discover_positions
  adapter.discover_positions = function(path)
    -- nvim-treesitter main parsers are not auto-loaded until language.add.
    -- Discovery that runs before FileType attach returns an empty tree.
    if not vim.treesitter.language.add 'c_sharp' then logger.warn 'neotest-dotnet-mtp: c_sharp parser missing. Run :TSInstall c_sharp' end

    local ok, tree = pcall(original, path)
    if ok then return tree end

    logger.error('neotest-dotnet-mtp: discovery failed for ' .. tostring(path) .. ': ' .. tostring(tree))
    return require('neotest.types').Tree.from_list({
      {
        id = path,
        type = 'file',
        name = vim.fn.fnamemodify(path, ':t'),
        path = path,
        range = { 0, 0, 0, 0 },
      },
    }, function(pos) return pos.id end)
  end
end

function M.apply()
  local build_spec_utils = require 'neotest-dotnet.utils.build-spec-utils'
  local async = require 'neotest.async'

  M.setup_canonical_paths()

  if not build_spec_utils._mtp_create_specs_patched then
    build_spec_utils._mtp_create_specs_patched = true

    ---@param path string|nil
    ---@return string|nil
    local function file_scoped_namespace_of(path)
      if not path or path == '' or vim.fn.filereadable(path) ~= 1 then return nil end
      local ok_lines, lines = pcall(vim.fn.readfile, path)
      if not ok_lines or not lines then return nil end
      local src = table.concat(lines, '\n')
      local ok_parser, parser = pcall(vim.treesitter.get_string_parser, src, 'c_sharp')
      if not ok_parser or not parser then return nil end
      local parsed = parser:parse()
      if not parsed or not parsed[1] then return nil end
      local q = vim.treesitter.query.parse('c_sharp', '(file_scoped_namespace_declaration name: (_) @ns.name)')
      for _, node in q:iter_captures(parsed[1]:root(), src) do
        local ns = vim.trim(vim.treesitter.get_node_text(node, src))
        if ns ~= '' then return ns end
      end
      return nil
    end

    --- Build the fully qualified name from the tree itself.
    ---
    --- Position ids are `<file>::<Class>::<Method>` and therefore lose the
    --- namespace, so `FullyQualifiedName=<class>.<method>` matches nothing on
    --- NUnit. Walking the parents recovers `Namespace.Class.Method`.
    ---@param tree neotest.Tree
    ---@return table|nil fqn_info
    local function fqn_from_tree(tree)
      local ordered = {}
      for parent in tree:iter_parents() do
        table.insert(ordered, 1, parent:data())
      end

      local fqn
      local saw_namespace = false
      local saw_class = false

      ---@param name string
      ---@param sep string
      local function append(name, sep) fqn = fqn and (fqn .. sep .. name) or name end

      for _, data in ipairs(ordered) do
        if data.type == 'namespace' then
          if data.is_class then
            -- .NET nested classes are `Outer+Inner` in a fully qualified name;
            -- `Outer.Inner` matches nothing in `dotnet test --filter`.
            append(data.name, saw_class and '+' or '.')
            saw_class = true
          else
            append(data.name, '.')
            saw_namespace = true
          end
        end
      end

      local leaf = tree:data()
      append(leaf.name, (saw_class and leaf.is_class) and '+' or '.')

      if not saw_namespace and leaf.path then
        local file_ns = file_scoped_namespace_of(leaf.path)
        if file_ns then
          fqn = fqn and (file_ns .. '.' .. fqn) or file_ns
          saw_namespace = true
        end
      end

      if not fqn or fqn == '' then return nil end
      return { fqn = fqn, saw_namespace = saw_namespace }
    end

    --- The upstream implementation always builds `--filter FullyQualifiedName~"fqn"`,
    --- and `~` is a *contains* match: running `GetAccount` also runs
    --- `GetAccountNumbersForAliasViewAsync`. Use an exact `=` match for a single
    --- leaf test when the namespace is known, and keep `~` where a prefix match is
    --- required (class-level runs, parameterized cases, unknown namespace).
    ---@param tree neotest.Tree
    ---@return string
    local function exact_filter_for(tree)
      local position = tree:data()
      local NodeTreeUtils = require 'neotest-dotnet.utils.neotest-node-tree-utils'
      local raw = NodeTreeUtils.get_qualified_test_name_from_id(position.running_id or position.id)
      local has_params = raw:find('%(', 1, true) ~= nil

      local built = fqn_from_tree(tree)
      local fqn = built and built.fqn or raw:gsub('%b()', '')
      local namespace_known = built and built.saw_namespace

      local needs_prefix = position.type ~= 'test' or has_params or not namespace_known
      if needs_prefix then
        -- Class-level run, a parameterized case, or an unknown namespace:
        -- a prefix match is the only correct option.
        return '--filter FullyQualifiedName~"' .. fqn:gsub('%b()', '') .. '"'
      end
      return '--filter FullyQualifiedName="' .. fqn:gsub('%b()', '') .. '"'
    end

    local original_create_specs = build_spec_utils.create_specs
    build_spec_utils.create_specs = function(tree, specs, dotnet_additional_args)
      local position = tree:data()

      -- Canonicalize before delegating: upstream uses `vim.fn.glob` through
      -- `match_root_pattern`, which silently returns nothing for 8.3 short paths.
      if position.path then position.path = canonical_path(position.path) end

      -- File and directory positions keep the upstream behaviour: they must
      -- aggregate several classes / projects.
      if position.type == 'file' or position.type == 'dir' then return original_create_specs(tree, specs, dotnet_additional_args) end

      if position.type == 'test' or position.type == 'namespace' then
        local proj_root = require('neotest.lib').files.match_root_pattern '*.csproj'(position.path)
        local filter = exact_filter_for(tree)
        local spec = build_spec_utils.create_single_spec(position, proj_root or vim.fs.dirname(position.path), filter, dotnet_additional_args)
        specs = specs or {}
        table.insert(specs, spec)
        return specs
      end

      return original_create_specs(tree, specs, dotnet_additional_args)
    end
  end

  if not build_spec_utils._mtp_patch_applied then
    build_spec_utils._mtp_patch_applied = true

    function build_spec_utils.create_single_spec(position, proj_root, filter_arg, dotnet_additional_args)
      local results_path = async.fn.tempname() .. '.trx'
      local session_cwd = canonical_path(vim.uv.cwd() or '.')
      filter_arg = filter_arg or ''
      -- The project must come from the position's own `.csproj`, never from a
      -- previously cached root: in a repo with several test projects
      -- (`UnitTests`, `IntegrationTests`) clamping to the first one that ran
      -- sends every later `dotnet test` to the wrong assembly.
      local project = M.resolve_csproj(proj_root, position.path)
      if not project or not project:match '%.csproj$' or vim.fn.filereadable(project) ~= 1 then project = M.resolve_csproj(session_cwd, position.path) end
      if not project or not project:match '%.csproj$' or vim.fn.filereadable(project) ~= 1 then project = nil end

      local command = {
        'dotnet',
        'test',
        project,
      }

      local info = runner_info_for(project)

      local filter_value = get_filter_value(filter_arg)
      if filter_value and filter_value ~= '' then
        table.insert(command, '--filter')
        table.insert(command, filter_value)
      end

      if info.is_mtp then
        table.insert(command, '--results-directory')
        table.insert(command, vim.fn.fnamemodify(results_path, ':h'))
        table.insert(command, '--report-trx')
        table.insert(command, '--report-trx-filename')
        table.insert(command, vim.fn.fnamemodify(results_path, ':t'))
        -- Live MTP progress repeats [✓N/x1] and makes one failure look like many.
        table.insert(command, '--no-progress')
        table.insert(command, '--no-ansi')
      else
        -- VSTest (.NET 8 and older stacks): --report-trx / --no-progress do not
        -- exist, and MTP-specific flags make `dotnet test` fail outright.
        table.insert(command, '--results-directory')
        table.insert(command, vim.fn.fnamemodify(results_path, ':h'))
        table.insert(command, '--logger')
        table.insert(command, 'trx;logfilename=' .. vim.fn.fnamemodify(results_path, ':t'))
      end

      append_user_args(dotnet_additional_args, command)

      if vim.g.neotest_dotnet_runsettings_path then
        table.insert(command, '--settings')
        table.insert(command, vim.g.neotest_dotnet_runsettings_path)
      end

      local cwd = project and get_project_directory(project) or session_cwd

      if not project then
        -- Never emit `dotnet test` without a project: it would silently run the
        -- wrong thing (or fail with a confusing MSBuild error) and the results
        -- would never map back to the tree.
        local message = 'neotest-dotnet-mtp: could not resolve a .csproj for ' .. tostring(position.path)
        logger.error(message)
        return {
          command = { 'dotnet', 'test', '--help' },
          cwd = cwd,
          context = {
            results_path = results_path,
            file = position.path,
            id = position.id,
            project = nil,
            filter_arg = filter_arg,
            dotnet_additional_args = dotnet_additional_args,
            runsettings_path = vim.g.neotest_dotnet_runsettings_path,
            is_mtp = false,
            error = message,
          },
        }
      end

      return {
        command = command,
        cwd = cwd,
        context = {
          results_path = results_path,
          file = position.path,
          id = position.id,
          project = project,
          filter_arg = filter_arg,
          dotnet_additional_args = dotnet_additional_args,
          runsettings_path = vim.g.neotest_dotnet_runsettings_path,
          is_mtp = info.is_mtp,
        },
      }
    end
  end

  M.patch_nunit_testcase_discovery()
  M.patch_nunit_matching()
  M.patch_adapter_results()
  M.patch_dap_build_spec()
  M.patch_discover_positions()
end

return M
