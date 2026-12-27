-- lua2nix: turn Lua configs into Nix expressions.
-- Milestone 1: concrete Lua values -> Nix attrset/list/primitive.
-- Milestone 2: symbolic Nix expressions (args, selection, application, raw,
-- paths, explicit lists/attrs, null).

local M = {}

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

local unsupported_ops = {
  __add = "+",
  __sub = "-",
  __mul = "*",
  __div = "/",
  __idiv = "//",
  __mod = "%",
  __pow = "^",
  __unm = "unary -",
  __concat = "..",
  __lt = "<",
  __le = "<=",
  __len = "#",
}

for metamethod, op in pairs(unsupported_ops) do
  local symbol = op
  node_mt[metamethod] = function()
    error(
      "lua2nix: Lua operator '"
        .. symbol
        .. "' on a symbolic Nix expression is not supported yet; use nix.raw(...) or wait for milestone 3",
      2
    )
  end
end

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
  return make_node("path", { value = p })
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

local emit_value
local emit_atom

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

  local lines = { "{" }
  for _, k in ipairs(keys) do
    lines[#lines + 1] = indent(level + 1)
      .. attr_segment(k)
      .. " = "
      .. emit_value(t[k], level + 1, seen)
      .. ";"
  end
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
  local lines = { "[" }
  for i = 1, n do
    lines[#lines + 1] = indent(level + 1) .. emit_atom(t[i], level + 1, seen)
  end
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
    return not (kind == "arg" or kind == "select")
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
    return not (kind == "arg" or kind == "select" or kind == "apply")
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

local function needs_parens_as_atom(v)
  if is_node(v) then
    local kind = node_data[v].kind
    return kind == "raw" or kind == "apply"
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

local function emit_node(node, level, seen)
  local d = node_data[node]
  local kind = d.kind
  if kind == "arg" then
    return emit_arg(node)
  elseif kind == "select" then
    return emit_select(node, level, seen)
  elseif kind == "apply" then
    return emit_apply(node, level, seen)
  elseif kind == "raw" then
    return d.code
  elseif kind == "path" then
    return d.value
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

emit_value = function(v, level, seen)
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

-- Public rendering --------------------------------------------------------

-- Render a Lua config table as a NixOS/Home Manager module.
function M.render_module(value)
  if type(value) ~= "table" or is_node(value) then
    error("configuration file must return a table, got " .. (is_node(value) and "symbolic expression" or type(value)))
  end
  local body = emit_value(value, 0, {})
  return "{ config, lib, pkgs, ... }@args:\n" .. body .. "\n"
end

-- Render any value or symbolic expression as a Nix expression.
function M.render(value)
  return emit_value(value, 0, {}) .. "\n"
end

return M
