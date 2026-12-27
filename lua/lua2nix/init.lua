-- lua2nix: turn Lua configs into Nix expressions.
-- Milestone 1: concrete Lua values -> Nix attrset/list/primitive.
-- Milestone 2: symbolic Nix expressions (args, selection, application, raw,
-- paths, explicit lists/attrs, null).
-- Milestone 3: control flow and expressions (lambdas, conditionals, operators).
-- Milestone 4: modules, multiple modules, and path resolution.

local M = {}

-- Directory used to resolve relative paths and imports while a config (or an
-- imported Lua fragment) is executing. The CLI sets this to the config's
-- directory; library callers can use lua2nix.set_input_dir().
local current_dir = nil

local function dirname(path)
  return path:match("^(.*)[/\\][^/\\]+$") or "."
end

local keywords = {
  ["assert"] = true,
  ["else"] = true,
  ["false"] = true,
  ["if"] = true,
  ["in"] = true,
  ["inherit"] = true,
  ["let"] = true,
  ["null"] = true,
  ["or"] = true,
  ["rec"] = true,
  ["then"] = true,
  ["true"] = true,
  ["with"] = true,
}

local escapes = {
  ["\\"] = "\\\\",
  ['"'] = '\\"',
  ["\n"] = "\\n",
  ["\r"] = "\\r",
  ["\t"] = "\\t",
}

local function quote_string(s)
  local out = { '"' }
  local i = 1
  while i <= #s do
    local ch = s:sub(i, i)
    if ch == "$" and s:sub(i + 1, i + 1) == "{" then
      out[#out + 1] = "\\${"
      i = i + 2
    else
      out[#out + 1] = escapes[ch] or ch
      i = i + 1
    end
  end
  out[#out + 1] = '"'
  return table.concat(out)
end

local function is_ident(s)
  return s:match("^[A-Za-z_][A-Za-z0-9_'-]*$") ~= nil
end

local function attr_segment(s)
  if is_ident(s) and not keywords[s] then
    return s
  end
  return quote_string(s)
end

local function number_literal(n)
  if n ~= n or n == math.huge or n == -math.huge then
    error("cannot represent non-finite number in Nix")
  end
  local s = tostring(n)
  if math.type and math.type(n) == "float" and not s:find("[%.eE]") then
    s = s .. ".0"
  end
  return s
end

-- Symbolic expression AST -------------------------------------------------

local node_data = setmetatable({}, { __mode = "k" })
local node_mt = {}

local function is_node(v)
  return type(v) == "table" and node_data[v] ~= nil
end

local function make_node(kind, fields)
  fields = fields or {}
  fields.kind = kind
  local n = setmetatable({}, node_mt)
  node_data[n] = fields
  return n
end

local function pack(...)
  return { n = select("#", ...), ... }
end

node_mt.__index = function(self, key)
  if type(key) ~= "string" then
    error(
      "lua2nix: symbolic Nix expressions can only be indexed with string attribute names, got "
        .. type(key),
      2
    )
  end
  return make_node("select", { base = self, attr = key })
end

node_mt.__newindex = function()
  error("lua2nix: symbolic Nix expressions are immutable; cannot assign attributes", 2)
end

node_mt.__call = function(self, ...)
  local args = pack(...)
  if args.n == 0 then
    error(
      "lua2nix: symbolic Nix functions require at least one argument (Nix has no zero-argument call); use nix.arg(...) or pass an argument",
      2
    )
  end
  return make_node("apply", { fn = self, args = args })
end

node_mt.__tostring = function()
  return "<lua2nix symbolic expression>"
end

local function binary_op(op, a, b)
  return make_node("op", { op = op, operands = pack(a, b) })
end

local function unary_op(op, a)
  return make_node("op", { op = op, operands = pack(a) })
end

node_mt.__add = function(a, b)
  return binary_op("+", a, b)
end

node_mt.__sub = function(a, b)
  return binary_op("-", a, b)
end

node_mt.__mul = function(a, b)
  return binary_op("*", a, b)
end

node_mt.__div = function(a, b)
  return binary_op("/", a, b)
end

node_mt.__unm = function(a)
  return unary_op("-", a)
end

-- Lua's `..` maps to Nix `+`, which concatenates strings.
node_mt.__concat = function(a, b)
  return binary_op("+", a, b)
end

local function comparison_error()
  error(
    "lua2nix: Lua comparison operators on symbolic Nix expressions are not supported; use nix.eq/ne/lt/le/gt/ge",
    2
  )
end

-- Lua coerces comparison metamethod results to booleans, so these must not
-- return symbolic nodes. Use nix.lt/le/gt/ge/eq/ne instead.
node_mt.__lt = comparison_error
node_mt.__le = comparison_error

local unsupported_ops = {
  __idiv = "//",
  __mod = "%",
  __pow = "^",
  __len = "#",
  __band = "&",
  __bor = "|",
  __bxor = "~",
  __bnot = "~",
  __shl = "<<",
  __shr = ">>",
}

for metamethod, op in pairs(unsupported_ops) do
  local symbol = op
  node_mt[metamethod] = function()
    error(
      "lua2nix: Lua operator '"
        .. symbol
        .. "' on a symbolic Nix expression is not supported yet; use nix.raw(...)",
      2
    )
  end
end

local unpack_values = table.unpack or unpack

local function valid_arg_name(name)
  return type(name) == "string" and name ~= ""
end

function M.arg(name)
  if not valid_arg_name(name) then
    error("nix.arg expects a non-empty string", 2)
  end
  return make_node("arg", { name = name })
end

function M.raw(code)
  if type(code) ~= "string" then
    error("nix.raw expects a Nix expression string", 2)
  end
  return make_node("raw", { code = code })
end

function M.set_input_dir(path)
  if path == nil or path == "" then
    current_dir = nil
  elseif type(path) ~= "string" then
    error("lua2nix.set_input_dir expects a string or nil", 2)
  else
    current_dir = path
  end
end

function M.path(path)
  if type(path) ~= "string" or path == "" then
    error("nix.path expects a non-empty path string", 2)
  end
  if path:sub(1, 1) == "~" then
    error("nix.path does not support '~' paths", 2)
  end
  local p = path
  if not (p:sub(1, 2) == "./" or p:sub(1, 3) == "../" or p:sub(1, 1) == "/") then
    p = "./" .. p
  end
  if not p:match("^[A-Za-z0-9_./+%-]+$") then
    error("nix.path contains characters not supported in a Nix path literal: " .. p, 2)
  end
  return make_node("path", {
    value = p,
    base = p:sub(1, 1) == "/" and nil or current_dir,
  })
end

-- Load a Lua fragment at generation time and return its results. Relative
-- paths resolve against the directory of the file currently being executed.
-- This is for Lua config composition, not for generating Nix `import`.
function M.import(path, ...)
  if type(path) ~= "string" or path == "" then
    error("nix.import expects a non-empty Lua file path", 2)
  end

  local candidate = path
  if candidate:sub(1, 1) ~= "/" and current_dir then
    candidate = current_dir .. "/" .. candidate
  end

  local chunk, load_err = loadfile(candidate, "t")
  if not chunk and not candidate:match("%.lua$") then
    local with_ext = candidate .. ".lua"
    chunk, load_err = loadfile(with_ext, "t")
    if chunk then
      candidate = with_ext
    end
  end
  if not chunk then
    error("nix.import: cannot load Lua file '" .. path .. "': " .. tostring(load_err), 2)
  end

  local previous_dir = current_dir
  current_dir = dirname(candidate)
  local results = pack(xpcall(chunk, debug.traceback, ...))
  current_dir = previous_dir
  if not results[1] then
    error(results[2], 0)
  end
  return unpack_values(results, 2, results.n)
end

M.null = make_node("null", {})

function M.list(values)
  if values == nil then
    values = {}
  end
  if type(values) ~= "table" or is_node(values) then
    error("nix.list expects a Lua array table", 2)
  end
  return make_node("list", { values = values })
end

function M.attrs(value)
  if value == nil then
    value = {}
  end
  if type(value) ~= "table" or is_node(value) then
    error("nix.attrs expects a Lua table", 2)
  end
  return make_node("attrs", { value = value })
end

-- Explicit module wrapper. Useful inside import lists or when a file returns
-- multiple modules.
function M.module(body)
  if type(body) ~= "table" then
    error("nix.module expects a table/expression body", 2)
  end
  return make_node("module", { body = body })
end

function M.if_condition(condition, then_value, else_value)
  return make_node("if", {
    condition = condition,
    then_value = then_value,
    else_value = else_value,
  })
end

M.if_ = M.if_condition

function M.fn(...)
  local args = pack(...)
  if args.n < 2 then
    error("nix.fn expects parameter name(s) and a callback function", 2)
  end
  local callback = args[args.n]
  if type(callback) ~= "function" then
    error("nix.fn: last argument must be a Lua function", 2)
  end

  local names = {}
  if args.n == 2 and type(args[1]) == "table" and not is_node(args[1]) then
    local param_list = args[1]
    local count = 0
    local max_key = 0
    for k in pairs(param_list) do
      if type(k) ~= "number" or k < 1 or k ~= math.floor(k) then
        error("nix.fn: parameter list must be an array table", 2)
      end
      count = count + 1
      if k > max_key then
        max_key = k
      end
    end
    if count == 0 or count ~= max_key then
      error("nix.fn: parameter list must be a non-empty array table", 2)
    end
    for i = 1, max_key do
      names[#names + 1] = param_list[i]
    end
  else
    for i = 1, args.n - 1 do
      names[#names + 1] = args[i]
    end
  end

  for _, name in ipairs(names) do
    if type(name) ~= "string" or not is_ident(name) or keywords[name] then
      error("nix.fn: invalid Nix parameter name: " .. tostring(name), 2)
    end
  end

  local param_nodes = {}
  for i, name in ipairs(names) do
    param_nodes[i] = make_node("param", { name = name })
  end
  local body = callback(unpack_values(param_nodes, 1, #param_nodes))
  return make_node("lambda", { params = names, body = body })
end

function M.eq(a, b)
  return binary_op("==", a, b)
end

function M.ne(a, b)
  return binary_op("!=", a, b)
end

function M.lt(a, b)
  return binary_op("<", a, b)
end

function M.le(a, b)
  return binary_op("<=", a, b)
end

function M.gt(a, b)
  return binary_op(">", a, b)
end

function M.ge(a, b)
  return binary_op(">=", a, b)
end

function M.and_(a, b)
  return binary_op("&&", a, b)
end

function M.or_(a, b)
  return binary_op("||", a, b)
end

function M.not_(a)
  return unary_op("!", a)
end

local function fold_op(op, helper_name, ...)
  local values = pack(...)
  if values.n < 2 then
    error("nix." .. helper_name .. " expects at least two arguments", 2)
  end
  local result = values[1]
  for i = 2, values.n do
    result = binary_op(op, result, values[i])
  end
  return result
end

function M.concat(...)
  return fold_op("+", "concat", ...)
end

function M.list_concat(...)
  return fold_op("++", "list_concat", ...)
end

function M.update(...)
  return fold_op("//", "update", ...)
end

-- Rendering ---------------------------------------------------------------

local function classify_table(t)
  local integer_count = 0
  local string_count = 0
  local max_key = 0
  for k in pairs(t) do
    local kind = type(k)
    if kind == "number" then
      if k < 1 or k ~= math.floor(k) then
        error("invalid table key: expected positive integer or string, got " .. tostring(k))
      end
      integer_count = integer_count + 1
      if k > max_key then
        max_key = k
      end
    elseif kind == "string" then
      string_count = string_count + 1
    else
      error("invalid table key type: " .. kind)
    end
  end

  if integer_count > 0 and string_count > 0 then
    error("cannot convert mixed array/attribute table to Nix")
  end
  if integer_count > 0 then
    if integer_count ~= max_key then
      error("cannot convert sparse array-like table to Nix")
    end
    return "list", max_key
  end
  return "set", string_count
end

local function indent(level)
  return string.rep("  ", level)
end

local function join_attr_path(parent, key)
  local path
  if is_ident(key) and not keywords[key] then
    path = parent == "" and key or ("." .. key)
  else
    path = "[" .. quote_string(key) .. "]"
  end
  return parent .. path
end

local function join_index_path(parent, index)
  return parent .. "[" .. tostring(index) .. "]"
end

local emit_value
local emit_atom
local emit_value_inner

local function emit_set_table(t, level, seen, force_set)
  if seen[t] then
    error("cannot convert cyclic Lua table to Nix")
  end
  local shape = classify_table(t)
  if shape ~= "set" then
    if force_set then
      error("nix.attrs expects a string-keyed Lua table, got an array-like table")
    end
    error("expected a string-keyed Lua table")
  end
  if next(t) == nil then
    return "{ }"
  end

  seen[t] = true
  local keys = {}
  for k in pairs(t) do
    keys[#keys + 1] = k
  end
  table.sort(keys)

  local previous_path = seen.path or ""
  local lines = { "{" }
  for _, k in ipairs(keys) do
    seen.path = join_attr_path(previous_path, k)
    local rendered = emit_value(t[k], level + 1, seen)
    lines[#lines + 1] = indent(level + 1)
      .. attr_segment(k)
      .. " = "
      .. rendered
      .. ";"
  end
  seen.path = previous_path
  lines[#lines + 1] = indent(level) .. "}"
  seen[t] = nil
  return table.concat(lines, "\n")
end

local function emit_list_table(t, level, seen, context)
  if seen[t] then
    error("cannot convert cyclic Lua table to Nix")
  end
  local shape, count = classify_table(t)
  local n
  if shape == "list" then
    n = count
  elseif shape == "set" and count == 0 then
    n = 0
  else
    error(context .. " expects an array-like Lua table, got string keys")
  end
  if n == 0 then
    return "[ ]"
  end

  seen[t] = true
  local previous_path = seen.path or ""
  local lines = { "[" }
  for i = 1, n do
    seen.path = join_index_path(previous_path, i)
    local rendered = emit_atom(t[i], level + 1, seen)
    lines[#lines + 1] = indent(level + 1) .. rendered
  end
  seen.path = previous_path
  lines[#lines + 1] = indent(level) .. "]"
  seen[t] = nil
  return table.concat(lines, "\n")
end

local direct_args = {
  config = true,
  lib = true,
  pkgs = true,
}

local function emit_arg(node)
  local name = node_data[node].name
  if name == "args" then
    return "args"
  end
  if direct_args[name] then
    return name
  end
  return "args." .. attr_segment(name)
end

local function needs_parens_as_select_base(v)
  if is_node(v) then
    local kind = node_data[v].kind
    return not (kind == "arg" or kind == "select" or kind == "param")
  end
  return true
end

local function emit_select(node, level, seen)
  local d = node_data[node]
  local base = emit_value(d.base, level, seen)
  if needs_parens_as_select_base(d.base) then
    base = "(" .. base .. ")"
  end
  return base .. "." .. attr_segment(d.attr)
end

local function needs_parens_as_fn(v)
  if is_node(v) then
    local kind = node_data[v].kind
    return not (kind == "arg" or kind == "select" or kind == "param" or kind == "apply")
  end
  return true
end

local function emit_apply(node, level, seen)
  local d = node_data[node]
  local fn = emit_value(d.fn, level, seen)
  if needs_parens_as_fn(d.fn) then
    fn = "(" .. fn .. ")"
  end
  local parts = { fn }
  local args = d.args
  for i = 1, args.n do
    parts[#parts + 1] = emit_atom(args[i], level, seen)
  end
  return table.concat(parts, " ")
end

local compound_atom_kinds = {
  apply = true,
  raw = true,
  op = true,
  ["if"] = true,
  lambda = true,
  module = true,
}

local function needs_parens_as_atom(v)
  if is_node(v) then
    return compound_atom_kinds[node_data[v].kind] == true
  end
  return false
end

emit_atom = function(v, level, seen)
  local s = emit_value(v, level, seen)
  if needs_parens_as_atom(v) then
    return "(" .. s .. ")"
  end
  return s
end

local function emit_op(node, level, seen)
  local d = node_data[node]
  local operands = d.operands
  if operands.n == 1 then
    return d.op .. " " .. emit_atom(operands[1], level, seen)
  elseif operands.n == 2 then
    return emit_atom(operands[1], level, seen)
      .. " "
      .. d.op
      .. " "
      .. emit_atom(operands[2], level, seen)
  end
  error("invalid Nix operator operand count: " .. tostring(operands.n))
end

local function emit_if(node, level, seen)
  local d = node_data[node]
  return "if "
    .. emit_atom(d.condition, level, seen)
    .. " then "
    .. emit_atom(d.then_value, level, seen)
    .. " else "
    .. emit_atom(d.else_value, level, seen)
end

local function emit_lambda(node, level, seen)
  local d = node_data[node]
  local prefix = {}
  for _, name in ipairs(d.params) do
    prefix[#prefix + 1] = name .. ":"
  end
  return table.concat(prefix, " ") .. " " .. emit_value(d.body, level, seen)
end

local function normalize_abs(p)
  local parts = {}
  for part in p:gmatch("[^/]+") do
    if part == "." then
      -- skip
    elseif part == ".." then
      if #parts > 0 then
        table.remove(parts)
      end
    else
      parts[#parts + 1] = part
    end
  end
  return "/" .. table.concat(parts, "/")
end

local function relative_between(from_dir, to_path)
  local from = {}
  for part in normalize_abs(from_dir):gmatch("[^/]+") do
    from[#from + 1] = part
  end
  local to = {}
  for part in normalize_abs(to_path):gmatch("[^/]+") do
    to[#to + 1] = part
  end
  local i = 1
  while i <= #from and i <= #to and from[i] == to[i] do
    i = i + 1
  end
  local rel = {}
  for _ = i, #from do
    rel[#rel + 1] = ".."
  end
  for j = i, #to do
    rel[#rel + 1] = to[j]
  end
  if #rel == 0 then
    return "."
  end
  return table.concat(rel, "/")
end

-- `nix.path` values are written relative to the Lua file that created them.
-- Move them so they resolve relative to the generated Nix file's directory.
local function resolve_path(d, seen)
  local raw = d.value
  if raw:sub(1, 1) == "/" then
    return raw
  end
  local base = d.base or seen.input_dir
  if not base or base:sub(1, 1) ~= "/" then
    return raw
  end
  if not seen.output_dir or seen.output_dir:sub(1, 1) ~= "/" then
    return raw
  end
  local target = normalize_abs(base .. "/" .. raw)
  local rel = relative_between(seen.output_dir, target)
  if rel:sub(1, 1) ~= "/" and rel:sub(1, 2) ~= "./" and rel:sub(1, 3) ~= "../" then
    rel = "./" .. rel
  end
  return rel
end

local function emit_module(node, level, seen)
  local d = node_data[node]
  local body = emit_value(d.body, level, seen)
  return "{ config, lib, pkgs, ... }@args:\n" .. indent(level) .. body
end

local function emit_node(node, level, seen)
  local d = node_data[node]
  local kind = d.kind
  if kind == "arg" then
    return emit_arg(node)
  elseif kind == "select" then
    return emit_select(node, level, seen)
  elseif kind == "apply" then
    return emit_apply(node, level, seen)
  elseif kind == "param" then
    return d.name
  elseif kind == "op" then
    return emit_op(node, level, seen)
  elseif kind == "if" then
    return emit_if(node, level, seen)
  elseif kind == "lambda" then
    return emit_lambda(node, level, seen)
  elseif kind == "module" then
    return emit_module(node, level, seen)
  elseif kind == "raw" then
    return d.code
  elseif kind == "path" then
    return resolve_path(d, seen)
  elseif kind == "null" then
    return "null"
  elseif kind == "list" then
    return emit_list_table(d.values, level, seen, "nix.list")
  elseif kind == "attrs" then
    return emit_set_table(d.value, level, seen, true)
  else
    error("unknown Nix AST node kind: " .. tostring(kind))
  end
end

emit_value_inner = function(v, level, seen)
  if is_node(v) then
    return emit_node(v, level, seen)
  end
  local kind = type(v)
  if kind == "nil" then
    return "null"
  elseif kind == "boolean" then
    return v and "true" or "false"
  elseif kind == "number" then
    return number_literal(v)
  elseif kind == "string" then
    return quote_string(v)
  elseif kind == "table" then
    local shape = classify_table(v)
    if shape == "list" then
      return emit_list_table(v, level, seen, "table")
    end
    return emit_set_table(v, level, seen, false)
  else
    error("cannot convert Lua value of type " .. kind .. " to Nix")
  end
end

local conversion_path_prefix = "lua2nix: cannot convert Lua value at "

emit_value = function(v, level, seen)
  local ok, result = pcall(emit_value_inner, v, level, seen)
  if ok then
    return result
  end
  local msg = tostring(result)
  if msg:sub(1, #conversion_path_prefix) == conversion_path_prefix then
    error(msg, 0)
  end
  local cleaned = msg:gsub("^.-:%d+: ", "", 1)
  local path = seen and seen.path or ""
  if path ~= "" then
    error(conversion_path_prefix .. path .. ": " .. cleaned, 0)
  end
  error(cleaned, 0)
end

-- Public rendering --------------------------------------------------------

local function new_seen(opts)
  local seen = { path = "" }
  if opts then
    seen.input_dir = opts.input_dir
    seen.output_dir = opts.output_dir
  end
  return seen
end

local function is_module_node(value)
  return is_node(value) and node_data[value].kind == "module"
end

local function render_module_list(items, seen)
  local shape, count = classify_table(items)
  local n
  if shape == "list" then
    n = count
  elseif shape == "set" and count == 0 then
    n = 0
  else
    error("top-level module list must be an array table")
  end

  local module_nodes = {}
  for i = 1, n do
    local item = items[i]
    if is_node(item) then
      if not is_module_node(item) then
        error("top-level module list element #" .. i .. " must be a table or nix.module(...)")
      end
      module_nodes[i] = item
    elseif type(item) == "table" then
      module_nodes[i] = make_node("module", { body = item })
    else
      error(
        "top-level module list element #"
          .. i
          .. " must be a table or nix.module(...), got "
          .. type(item)
      )
    end
  end

  local outer = make_node("module", {
    body = {
      imports = make_node("list", { values = module_nodes }),
    },
  })
  return emit_module(outer, 0, seen) .. "\n"
end

-- Render a Lua config table, a nix.module(...), or an array (including
-- nix.list) of modules. opts.input_dir / opts.output_dir are optional absolute
-- directories used to rewrite nix.path(...) relative to the generated Nix file.
function M.render_module(value, opts)
  local seen = new_seen(opts)

  if is_node(value) then
    local kind = node_data[value].kind
    if kind == "module" then
      return emit_module(value, 0, seen) .. "\n"
    elseif kind == "list" then
      return render_module_list(node_data[value].values, seen)
    end
    error("configuration file must return a table, nix.module(...), or a list of modules, got a symbolic expression")
  end

  if type(value) ~= "table" then
    error("configuration file must return a table, got " .. type(value))
  end

  local shape = classify_table(value)
  if shape == "list" then
    return render_module_list(value, seen)
  end

  local module_node = make_node("module", { body = value })
  return emit_module(module_node, 0, seen) .. "\n"
end

-- Render any value or symbolic expression as a Nix expression.
function M.render(value, opts)
  return emit_value(value, 0, new_seen(opts)) .. "\n"
end

return M
