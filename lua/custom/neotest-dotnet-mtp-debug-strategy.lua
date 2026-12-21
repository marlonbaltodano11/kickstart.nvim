--- DAP strategy for neotest-dotnet runs.
---
--- Responsibilities:
---   1. Build the test project and resolve its DLL *asynchronously* (the previous
---      implementation shelled out synchronously from `build_spec`, freezing the
---      UI, and skipped the build entirely when a stale DLL already existed).
---   2. Launch through nvim-dap so breakpoints bind. Attaching to a
---      `dotnet test --debug` host is not reliable here.
---
--- Note on paths: netcoredbg matches breakpoint source paths against the paths
--- embedded in the PDB. On Windows, `%TEMP%`, a shortcut or an 8.3 working
--- directory yields `C:\Users\MJBALT~1\...` while the PDB stores the long form,
--- and every breakpoint silently stays "pending". `custom.neotest-dotnet-mtp`
--- canonicalizes both the DLL and the cwd with `uv.fs_realpath` to prevent that.
local dap_strategy = require 'neotest.client.strategies.dap'
local logger = require 'neotest.logging'

--- Neotest crashes if a strategy returns nil (`instance` indexed blindly).
---@param message string
---@return neotest.Process
local function failed_process(message)
  local output = vim.fn.tempname()
  vim.fn.writefile(vim.split(message, '\n', { plain = true }), output)
  return {
    is_complete = function() return true end,
    result = function() return 1 end,
    output = function() return output end,
    output_stream = function()
      return function() return nil end
    end,
    attach = function() end,
    stop = function() end,
  }
end

---@param spec neotest.RunSpec
---@param context neotest.StrategyContext
---@return neotest.Process
return function(spec, context)
  local mtp = require 'custom.neotest-dotnet-mtp'

  -- Runs `dotnet build` + msbuild TargetPath without blocking the UI.
  local ok, debug_config, err = pcall(mtp.prepare_mtp_debug_config_async, spec)
  if not ok then
    debug_config, err = nil, tostring(debug_config)
  end

  if not debug_config then
    local message = err or 'neotest-dotnet-mtp: could not prepare the debug configuration.'
    logger.error(message)
    vim.notify(message, vim.log.levels.ERROR)
    return failed_process(message)
  end

  -- neotest's dap strategy runs
  --   dap.run(vim.tbl_extend('keep', spec.strategy, { env = spec.env, cwd = spec.cwd }))
  -- and `keep` REPLACES, it does not merge: a caller-supplied `spec.env` (from
  -- `neotest.run.run { env = ... }`) would drop the launch env we need
  -- (TESTINGPLATFORM_WAIT_ATTACH_DEBUGGER, DOTNET_ENVIRONMENT). Merge it into
  -- the launch config and clear it so the strategy cannot overwrite it again.
  if type(spec.env) == 'table' and next(spec.env) ~= nil then debug_config.env = vim.tbl_extend('force', debug_config.env or {}, spec.env) end
  spec.env = nil

  spec.strategy = debug_config

  local process = dap_strategy(spec, context)
  if not process then
    local message = 'neotest-dotnet-mtp: nvim-dap did not start (adapter or strategy missing)'
    logger.error(message)
    vim.notify(message, vim.log.levels.ERROR)
    return failed_process(message)
  end

  return process
end
