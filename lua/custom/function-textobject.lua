--- Treesitter around/inside textobjects for methods/functions and types.
--- Used by mini.ai as `am`/`im` (and `aF`/`iF`) and `ac`/`ic`.
local M = {}

local FUNCTION_TYPES = {
  -- C#
  method_declaration = true,
  constructor_declaration = true,
  destructor_declaration = true,
  operator_declaration = true,
  conversion_operator_declaration = true,
  local_function_statement = true,
  anonymous_method_expression = true,
  -- Lua / Python / JS / TS / Go / Rust
  function_declaration = true,
  function_definition = true,
  function_expression = true,
  arrow_function = true,
  method_definition = true,
  generator_function = true,
  generator_function_declaration = true,
  function_item = true,
}

local CLASS_TYPES = {
  class_declaration = true,
  interface_declaration = true,
  record_declaration = true,
  struct_declaration = true,
  enum_declaration = true,
  class_specifier = true,
  class_definition = true,
}

local BODY_TYPES = {
  block = true,
  statement_block = true,
  compound_statement = true,
  chunk = true,
  block_statement = true,
  declaration_list = true,
}

local function node_region(node, vis_mode)
  local start_row, start_col, end_row, end_col = node:range()
  local region = {
    from = { line = start_row + 1, col = start_col + 1 },
    to = { line = end_row + 1, col = end_col },
    vis_mode = vis_mode,
  }

  if region.to.col == 0 then
    region.to.line = region.to.line - 1
    if region.to.line < region.from.line then region.to.line = region.from.line end
    region.to.col = math.max(vim.fn.col { region.to.line, '$' }, 1)
  end

  return region
end

local function inner_region(body)
  if body:type() == 'arrow_expression_clause' then
    local start_row, start_col, end_row, end_col = body:range()
    -- Skip the `=>` token so yim/vim does not include it.
    return {
      from = { line = start_row + 1, col = start_col + 3 },
      to = { line = end_row + 1, col = end_col },
      vis_mode = 'v',
    }
  end

  local child_count = body:child_count()
  if child_count >= 2 then
    local first = body:child(0)
    local last = body:child(child_count - 1)
    if first and last and first:type() == '{' and last:type() == '}' then
      local _, _, brace_end_row, brace_end_col = first:range()
      local brace_start_row, brace_start_col = last:range()
      local region = {
        from = { line = brace_end_row + 1, col = brace_end_col + 1 },
        to = { line = brace_start_row + 1, col = brace_start_col },
        vis_mode = 'v',
      }
      if region.to.col == 0 then
        region.to.line = region.to.line - 1
        region.to.col = math.max(vim.fn.col { region.to.line, '$' }, 1)
      end
      if region.to.line < region.from.line or (region.to.line == region.from.line and region.to.col < region.from.col) then return node_region(body, 'v') end
      return region
    end
  end

  return node_region(body, 'v')
end

local function covering_node(types)
  local ok, node = pcall(vim.treesitter.get_node)
  if not ok or not node then return nil end

  while node do
    if types[node:type()] then return node end
    node = node:parent()
  end
end

local function body_node(outer)
  local bodies = outer:field 'body'
  if bodies and bodies[1] then return bodies[1] end

  for child in outer:iter_children() do
    if BODY_TYPES[child:type()] or child:type() == 'arrow_expression_clause' then return child end
  end

  local expressions = outer:field 'expression' or outer:field 'value'
  if expressions and expressions[1] then return expressions[1] end

  return outer
end

local function make_spec(types)
  return function(ai_type)
    local outer = covering_node(types)
    if not outer then return nil end

    if ai_type == 'i' then return inner_region(body_node(outer)) end

    return node_region(outer, 'V')
  end
end

M.spec = make_spec(FUNCTION_TYPES)
M.class_spec = make_spec(CLASS_TYPES)

return M
