-- lua2nix: turn Lua configs into Nix expressions.
-- Milestone 1: concrete Lua values -> Nix attrset/list/primitive.
-- Milestone 2: symbolic Nix expressions (args, selection, application, raw,
-- paths, explicit lists/attrs, null).
-- Milestone 3: control flow and expressions (lambdas, conditionals, operators).
-- Milestone 4: modules, multiple modules, and path resolution.
-- Milestone 7: advanced AST builders (pattern lambdas, let/with, rec attrs,
-- inheritance, interpolation, dynamic keys, and package/overlay helpers).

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

local function escape_string_content(s)
  local out = {}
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
  return table.concat(out)
end

local function quote_string(s)
  return '"' .. escape_string_content(s) .. '"'
end

local function is_ident(s)
  return s:match("^[A-Za-z_][A-Za-z0-9_'-]*$") ~= nil
end

local function valid_nix_param_name(name)
  return type(name) == "string" and is_ident(name) and not keywords[name]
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

local dynamic_key_seq = 0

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

local unpack_values = table.unpack

local function valid_arg_name(name)
  return type(name) == "string" and name ~= ""
end

function M.arg(name)
  if not valid_arg_name(name) then
    error("nix.arg expects a non-empty string", 2)
  end
  return make_node("arg", { name = name })
end

-- Reference an identifier bound by the surrounding Nix expression, such as a
-- `nix.let` binding, a `nix.with` scope member, or a `rec` attrset attribute.
function M.var(name)
  if not valid_nix_param_name(name) then
    error("nix.var expects a valid Nix identifier, got " .. tostring(name), 2)
  end
  return make_node("var", { name = name })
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

-- Returns a mutable Lua table that auto-creates nested tables on access, so
-- configs can use chained assignment instead of deeply nested table literals:
--
--   local cfg = nix.config()
--   cfg.services.displayManager.sddm.enable = true
--   cfg.system.stateVersion = "25.05"
--   return cfg
local auto_table_mt = {}

auto_table_mt.__index = function(self, key)
  local child = setmetatable({}, auto_table_mt)
  rawset(self, key, child)
  return child
end

function M.config()
  return setmetatable({}, auto_table_mt)
end

function M.rec_attrs(value)
  if value == nil then
    value = {}
  end
  if type(value) ~= "table" or is_node(value) then
    error("nix.rec_attrs expects a Lua table", 2)
  end
  return make_node("rec_attrs", { value = value })
end

M.rec = M.rec_attrs

-- Inherit a binding from the surrounding Nix scope. Used as a value in an
-- attrset or let binding: `{ pkgs = nix.inherit() }` emits `inherit pkgs;`,
-- while `{ lib = nix.inherit(pkgs) }` emits `inherit (pkgs) lib;`.
function M.inherit(source)
  return make_node("inherit", { source = source })
end

-- Dynamic attribute name: used as a key in an attrset table:
-- `{ [nix.dynamic_key(expr)] = value }` emits `{ ${expr} = value; }`.
function M.dynamic_key(expr)
  if expr == nil then
    error("nix.dynamic_key expects a Nix expression", 2)
  end
  dynamic_key_seq = dynamic_key_seq + 1
  return make_node("dynamic_key", { expr = expr, seq = dynamic_key_seq })
end

-- Build a Nix double-quoted string with interpolated expressions. String
-- arguments are literal text; all other arguments are emitted as expressions
-- inside `${...}`.
function M.interpolate(...)
  local values = pack(...)
  if values.n == 0 then
    error("nix.interpolate expects at least one argument", 2)
  end
  local parts = {}
  for i = 1, values.n do
    local v = values[i]
    if type(v) == "string" then
      parts[i] = { kind = "text", value = v }
    elseif v == nil then
      error("nix.interpolate does not accept nil; use nix.null for an explicit Nix null", 2)
    else
      parts[i] = { kind = "expr", value = v }
    end
  end
  return make_node("interpolate", { parts = parts })
end

-- Nix `let bindings in body`. Binding values may be nix.inherit(...) markers.
function M.let(bindings, body)
  if type(bindings) ~= "table" or is_node(bindings) then
    error("nix.let expects a table of bindings", 2)
  end
  if next(bindings) == nil then
    error("nix.let expects at least one binding", 2)
  end
  return make_node("let", { bindings = bindings, body = body })
end

M.let_ = M.let

-- Nix `with scope; body`.
function M.with(scope, body)
  if scope == nil then
    error("nix.with expects a scope expression", 2)
  end
  return make_node("with", { scope = scope, body = body })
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

local function is_fn_pattern_spec(v)
  return type(v) == "table"
      and not is_node(v)
      and (v.params ~= nil or v.ellipsis ~= nil or v.bind ~= nil)
end

function M.fn(...)
  local args = pack(...)
  if args.n < 2 then
    error("nix.fn expects parameter name(s) and a callback function", 2)
  end
  local callback = args[args.n]
  if type(callback) ~= "function" then
    error("nix.fn: last argument must be a Lua function", 2)
  end

  -- Attrset pattern lambda: nix.fn({ params = {...}, ellipsis = true, bind = "args" }, cb)
  if args.n == 2 and is_fn_pattern_spec(args[1]) then
    local spec = args[1]
    for k in pairs(spec) do
      if k ~= "params" and k ~= "ellipsis" and k ~= "bind" then
        error("nix.fn: unknown pattern option: " .. tostring(k), 2)
      end
    end
    if spec.ellipsis ~= nil and type(spec.ellipsis) ~= "boolean" then
      error("nix.fn: pattern option 'ellipsis' must be a boolean", 2)
    end
    if spec.bind ~= nil and not valid_nix_param_name(spec.bind) then
      error("nix.fn: invalid Nix bind name: " .. tostring(spec.bind), 2)
    end

    local raw_params = spec.params or {}
    if type(raw_params) ~= "table" or is_node(raw_params) then
      error("nix.fn: pattern 'params' must be an array table", 2)
    end
    local count = 0
    local max_key = 0
    for k in pairs(raw_params) do
      if type(k) ~= "number" or k < 1 or k ~= math.floor(k) then
        error("nix.fn: pattern 'params' must be an array table", 2)
      end
      count = count + 1
      if k > max_key then
        max_key = k
      end
    end
    if count ~= max_key then
      error("nix.fn: pattern 'params' must be a contiguous array table", 2)
    end

    local parsed = {}
    local seen_names = {}
    for i = 1, max_key do
      local entry = raw_params[i]
      local name, default, has_default
      if type(entry) == "string" then
        name = entry
      elseif type(entry) == "table" and not is_node(entry) then
        for k in pairs(entry) do
          if k ~= "name" and k ~= "default" then
            error("nix.fn: unknown field in pattern parameter: " .. tostring(k), 2)
          end
        end
        name = entry.name
        if entry.default ~= nil then
          default = entry.default
          has_default = true
        end
      else
        error("nix.fn: pattern parameter #" .. i .. " must be a name or a table", 2)
      end
      if not valid_nix_param_name(name) then
        error("nix.fn: invalid Nix parameter name: " .. tostring(name), 2)
      end
      if seen_names[name] then
        error("nix.fn: duplicate pattern parameter: " .. name, 2)
      end
      seen_names[name] = true
      parsed[i] = { name = name, default = default, has_default = has_default }
    end

    if spec.bind ~= nil and seen_names[spec.bind] then
      error("nix.fn: bind name conflicts with pattern parameter: " .. spec.bind, 2)
    end

    local param_nodes = {}
    local nodes_by_name = {}
    for i, param in ipairs(parsed) do
      local node = make_node("param", { name = param.name })
      param_nodes[i] = node
      nodes_by_name[param.name] = node
    end
    local bind_node
    if spec.bind ~= nil then
      bind_node = make_node("param", { name = spec.bind })
    end

    local pattern_params = {}
    for i, param in ipairs(parsed) do
      local default = param.default
      if param.has_default and type(default) == "function" then
        default = default(nodes_by_name)
        if default == nil then
          error(
            "nix.fn: default for pattern parameter '"
            .. param.name
            .. "' returned nil; use nix.null",
            2
          )
        end
      end
      pattern_params[i] = {
        name = param.name,
        default = default,
        has_default = param.has_default,
      }
    end

    local callback_args = {}
    for i = 1, #param_nodes do
      callback_args[#callback_args + 1] = param_nodes[i]
    end
    if bind_node then
      callback_args[#callback_args + 1] = bind_node
    end
    local body = callback(unpack_values(callback_args, 1, #callback_args))
    return make_node("lambda", {
      pattern = {
        params = pattern_params,
        ellipsis = spec.ellipsis == true,
        bind = spec.bind,
      },
      body = body,
    })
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
    if not valid_nix_param_name(name) then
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

-- Nixpkgs overlay shape: `final: prev: ...`.
function M.overlay(callback)
  if type(callback) ~= "function" then
    error("nix.overlay expects a callback function", 2)
  end
  return M.fn("final", "prev", callback)
end

-- Convenience wrapper around `pkgs.stdenv.mkDerivation { ... }`.
function M.mk_derivation(pkgs, attrs)
  if not is_node(pkgs) then
    error(
      "nix.mk_derivation expects a symbolic pkgs expression (e.g. nix.arg(\"pkgs\"))",
      2
    )
  end
  if attrs == nil then
    attrs = {}
  end
  if type(attrs) ~= "table" and not is_node(attrs) then
    error("nix.mk_derivation expects an attrs table or expression", 2)
  end
  return pkgs.stdenv.mkDerivation(attrs)
end

M.mkDerivation = M.mk_derivation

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

local function is_dynamic_key(v)
  return is_node(v) and node_data[v].kind == "dynamic_key"
end

local function is_inherit_node(v)
  return is_node(v) and node_data[v].kind == "inherit"
end

local function classify_table(t)
  local integer_count = 0
  local string_count = 0
  local dynamic_count = 0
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
    elseif kind == "table" and is_dynamic_key(k) then
      dynamic_count = dynamic_count + 1
    else
      error("invalid table key type: " .. kind)
    end
  end

  if integer_count > 0 and (string_count > 0 or dynamic_count > 0) then
    error("cannot convert mixed array/attribute table to Nix")
  end
  if integer_count > 0 then
    if integer_count ~= max_key then
      error("cannot convert sparse array-like table to Nix")
    end
    return "list", max_key
  end
  return "set", string_count + dynamic_count
end

-- Merging config fragments -------------------------------------------------

local function list_values_of(v)
  if is_node(v) then
    if node_data[v].kind == "list" then
      return node_data[v].values, true
    end
    return nil, false
  end
  if type(v) ~= "table" then
    return nil, false
  end
  local shape = classify_table(v)
  if shape == "list" then
    return v, false
  end
  return nil, false
end

local function concat_list_values(a, a_node, b, b_node)
  local values = {}
  for i = 1, #a do
    values[i] = a[i]
  end
  local offset = #a
  for i = 1, #b do
    values[offset + i] = b[i]
  end
  if a_node or b_node then
    return make_node("list", { values = values })
  end
  return values
end

local merge_pair
local function merge_set_tables(a, b)
  local result = {}
  for k, v in pairs(a) do
    result[k] = v
  end
  for k, v in pairs(b) do
    if result[k] == nil then
      result[k] = v
    else
      result[k] = merge_pair(result[k], v)
    end
  end
  return result
end

merge_pair = function(a, b)
  if is_node(a) and node_data[a].kind == "module" then
    a = node_data[a].body
  end
  if is_node(b) and node_data[b].kind == "module" then
    b = node_data[b].body
  end

  local a_list, a_node = list_values_of(a)
  local b_list, b_node = list_values_of(b)
  if a_list and b_list then
    return concat_list_values(a_list, a_node, b_list, b_node)
  end

  if type(a) == "table" and not is_node(a) and type(b) == "table" and not is_node(b) then
    local a_shape = classify_table(a)
    local b_shape = classify_table(b)
    if a_shape == "set" and b_shape == "set" then
      return merge_set_tables(a, b)
    end
    if a_shape ~= b_shape then
      error("nix.merge: cannot merge a Nix list with an attribute set", 0)
    end
  end

  -- Non-table values (and symbolic expressions) are overridden by later args.
  return b
end

local function merge_arg(value, index)
  if type(value) == "string" then
    if value == "" then
      error("nix.merge: Lua file path argument #" .. index .. " must not be empty", 2)
    end
    local loaded = M.import(value)
    if loaded == nil then
      error("nix.merge: imported Lua file '" .. value .. "' returned nil", 2)
    end
    value = loaded
  end
  if value == nil then
    error("nix.merge: argument #" .. index .. " is nil", 2)
  end
  if is_node(value) and node_data[value].kind == "module" then
    value = node_data[value].body
  end
  return value
end

-- Deep-merge module/config tables into one table. String arguments are Lua
-- files imported at generation time (relative to the current file), so a
-- single CLI invocation can compile a main file plus every fragment it merges.
-- Attrset keys merge recursively, list values concatenate, and later
-- non-table values override earlier ones.
function M.merge(...)
  local args = pack(...)
  if args.n == 0 then
    return {}
  end
  local result
  for i = 1, args.n do
    local value = merge_arg(args[i], i)
    if type(value) ~= "table" then
      error("nix.merge: argument #" .. i .. " must be a table or Lua file path, got " .. type(value), 2)
    end
    result = result == nil and value or merge_pair(result, value)
  end
  return result
end

M.import_merge = M.merge

-- Reusable program wrappers -------------------------------------------------

local function as_array(value, what)
  if is_node(value) then
    if node_data[value].kind ~= "list" then
      error(what .. " expects an array table or nix.list", 0)
    end
    return node_data[value].values
  end
  if type(value) ~= "table" then
    error(what .. " expects an array table", 0)
  end
  local shape, count = classify_table(value)
  if shape == "list" then
    return value
  end
  if shape == "set" and count == 0 then
    return {}
  end
  error(what .. " expects an array table", 0)
end

local function valid_env_name(name)
  return type(name) == "string" and name:match("^[A-Za-z_][A-Za-z0-9_]*$") ~= nil
end

local function scalar_to_string(value, what)
  local kind = type(value)
  if kind == "string" then
    return value
  elseif kind == "number" then
    return number_literal(value)
  elseif kind == "boolean" then
    return value and "true" or "false"
  end
  error(what .. " must be a string, number, boolean, or symbolic Nix expression", 0)
end

local function shell_single_quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function shell_double_quote_escape(s)
  return (s:gsub('[\\"$`]', '\\%0'))
end

-- Wrap a package executable with Nixpkgs makeWrapper. Returns a symbolic
-- derivation (`pkgs.symlinkJoin { ... }`) that can be shared by multiple
-- system configs, e.g. from a per-program Lua module:
--
--   return nix.wrap_program(pkgs, "git", {
--     path = { pkgs.openssh };
--     env = { GIT_PAGER = "cat" };
--     flags = { "--no-pager" };
--   })
--
-- `program` may be a package attribute name or a symbolic package expression.
-- Options: name, binary/bin, path/runtimeInputs, env/set, unset, flags/addFlags.
function M.wrap_program(pkgs, program, opts)
  if not is_node(pkgs) then
    error(
      "nix.wrap_program expects a symbolic pkgs expression (e.g. nix.arg(\"pkgs\"))",
      2
    )
  end
  if opts == nil then
    opts = {}
  end
  if type(opts) ~= "table" or is_node(opts) then
    error("nix.wrap_program expects an options table", 2)
  end

  local allowed_opts = {
    name = true,
    binary = true,
    bin = true,
    path = true,
    runtimeInputs = true,
    env = true,
    set = true,
    unset = true,
    flags = true,
    addFlags = true,
  }
  for key in pairs(opts) do
    if not allowed_opts[key] then
      error("nix.wrap_program: unknown option: " .. tostring(key), 2)
    end
  end

  local base
  local default_binary
  if type(program) == "string" then
    if program == "" then
      error("nix.wrap_program expects a non-empty package name", 2)
    end
    base = pkgs[program]
    default_binary = program
  elseif is_node(program) then
    base = program
  else
    error(
      "nix.wrap_program expects a package name string or symbolic package expression, got "
      .. type(program),
      2
    )
  end

  if opts.binary ~= nil and opts.bin ~= nil then
    error("nix.wrap_program: specify only one of 'binary' or 'bin'", 2)
  end
  local binary = opts.binary
  if binary == nil then
    binary = opts.bin
  end
  if binary == nil then
    binary = default_binary
  end
  if binary == nil then
    error("nix.wrap_program: 'binary' is required when wrapping a symbolic package", 2)
  end
  if type(binary) ~= "string" or binary == "" then
    error("nix.wrap_program: 'binary' must be a non-empty string", 2)
  end
  if binary:sub(1, 1) == "/" or not binary:match("^[A-Za-z0-9_./+%-]+$") then
    error("nix.wrap_program: invalid binary name: " .. binary, 2)
  end

  local wrapped_name = opts.name
  if wrapped_name == nil then
    wrapped_name = binary .. "-wrapped"
  end
  if type(wrapped_name) ~= "string" and not is_node(wrapped_name) then
    error("nix.wrap_program: 'name' must be a string or symbolic Nix expression", 2)
  end
  if type(wrapped_name) == "string" and wrapped_name == "" then
    error("nix.wrap_program: 'name' must not be empty", 2)
  end

  if opts.path ~= nil and opts.runtimeInputs ~= nil then
    error("nix.wrap_program: specify only one of 'path' or 'runtimeInputs'", 2)
  end
  local raw_paths = opts.path
  if raw_paths == nil then
    raw_paths = opts.runtimeInputs
  end
  local path_values = {}
  if raw_paths ~= nil then
    path_values = as_array(raw_paths, "nix.wrap_program 'path'")
  end
  local path_packages = {}
  for i = 1, #path_values do
    local entry = path_values[i]
    if type(entry) == "string" then
      if entry == "" then
        error("nix.wrap_program: path entry #" .. i .. " must not be empty", 2)
      end
      path_packages[i] = pkgs[entry]
    elseif is_node(entry) then
      path_packages[i] = entry
    else
      error(
        "nix.wrap_program: path entry #"
        .. i
        .. " must be a package name or symbolic Nix expression",
        2
      )
    end
  end

  if opts.env ~= nil and opts.set ~= nil then
    error("nix.wrap_program: specify only one of 'env' or 'set'", 2)
  end
  local raw_env = opts.env
  if raw_env == nil then
    raw_env = opts.set
  end
  local env_keys = {}
  if raw_env ~= nil then
    if type(raw_env) ~= "table" or is_node(raw_env) then
      error("nix.wrap_program: 'env' must be a string-keyed table", 2)
    end
    for key in pairs(raw_env) do
      if not valid_env_name(key) then
        error("nix.wrap_program: invalid environment variable name: " .. tostring(key), 2)
      end
      env_keys[#env_keys + 1] = key
    end
    table.sort(env_keys)
  end

  local unset_names = {}
  if opts.unset ~= nil then
    local raw_unset = opts.unset
    if type(raw_unset) == "string" then
      raw_unset = { raw_unset }
    end
    local unset_values = as_array(raw_unset, "nix.wrap_program 'unset'")
    for i = 1, #unset_values do
      local name = unset_values[i]
      if not valid_env_name(name) then
        error("nix.wrap_program: invalid environment variable name to unset: " .. tostring(name), 2)
      end
      unset_names[i] = name
    end
  end

  if opts.flags ~= nil and opts.addFlags ~= nil then
    error("nix.wrap_program: specify only one of 'flags' or 'addFlags'", 2)
  end
  local raw_flags = opts.flags
  if raw_flags == nil then
    raw_flags = opts.addFlags
  end
  local flag_values = {}
  if raw_flags ~= nil then
    if type(raw_flags) == "string" then
      flag_values = { raw_flags }
    elseif is_node(raw_flags) and node_data[raw_flags].kind ~= "list" then
      flag_values = { raw_flags }
    else
      flag_values = as_array(raw_flags, "nix.wrap_program 'flags'")
    end
  end
  for i = 1, #flag_values do
    local flag = flag_values[i]
    if not is_node(flag) then
      scalar_to_string(flag, "nix.wrap_program flag #" .. i)
    end
  end

  local parts = {}
  local function add(text)
    parts[#parts + 1] = text
  end
  local function add_inline(expr)
    parts[#parts + 1] = make_node("inline", { value = expr })
  end

  add('wrapProgram "$out/bin/' .. binary .. '"')

  if #path_packages > 0 then
    add(' \\\n  --prefix PATH : "')
    add_inline(pkgs.lib.makeBinPath(M.list(path_packages)))
    add('"')
  end

  for _, key in ipairs(env_keys) do
    add(' \\\n  --set ' .. key .. ' ')
    local value = raw_env[key]
    if is_node(value) then
      add('"')
      add_inline(value)
      add('"')
    else
      add(shell_single_quote(scalar_to_string(value, "nix.wrap_program environment value for " .. key)))
    end
  end

  for _, name in ipairs(unset_names) do
    add(' \\\n  --unset ' .. name)
  end

  if #flag_values > 0 then
    add(' \\\n  --add-flags ')
    local has_expr = false
    for i = 1, #flag_values do
      if is_node(flag_values[i]) then
        has_expr = true
        break
      end
    end
    if has_expr then
      add('"')
      for i = 1, #flag_values do
        if i > 1 then
          add(" ")
        end
        local flag = flag_values[i]
        if is_node(flag) then
          add_inline(flag)
        else
          add(shell_double_quote_escape(scalar_to_string(flag, "nix.wrap_program flag #" .. i)))
        end
      end
      add('"')
    else
      local pieces = {}
      for i = 1, #flag_values do
        pieces[i] = scalar_to_string(flag_values[i], "nix.wrap_program flag #" .. i)
      end
      add(shell_single_quote(table.concat(pieces, " ")))
    end
  end

  local script = M.interpolate(unpack_values(parts, 1, #parts))
  local attrs = {
    name = wrapped_name,
    paths = M.list({ base }),
    buildInputs = M.list({ pkgs.makeWrapper }),
    postBuild = script,
  }
  return pkgs.symlinkJoin(attrs)
end

M.wrapProgram = M.wrap_program

local function indent(level, seen)
  if seen and seen.compact then
    return ""
  end
  local unit = seen and seen.indent or "  "
  return string.rep(unit, level)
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
local emit_compact

local function emit_inherit(d, key, level, seen)
  if type(key) ~= "string" or not is_ident(key) or keywords[key] then
    error("nix.inherit requires an identifier attribute name, got " .. tostring(key), 0)
  end
  if d.source ~= nil then
    return "inherit (" .. emit_value(d.source, level, seen) .. ") " .. key .. ";"
  end
  return "inherit " .. key .. ";"
end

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
  table.sort(keys, function(a, b)
    local ta, tb = type(a), type(b)
    if ta == tb then
      if ta == "string" then
        return a < b
      end
      return node_data[a].seq < node_data[b].seq
    end
    return ta == "string"
  end)

  local previous_path = seen.path or ""
  local entries = {}
  for _, k in ipairs(keys) do
    local label
    if type(k) == "string" then
      label = attr_segment(k)
      seen.path = join_attr_path(previous_path, k)
    else
      local dyn = node_data[k]
      seen.path = previous_path
      local expr_text = emit_value(dyn.expr, level + 1, seen)
      label = "${" .. expr_text .. "}"
      seen.path = previous_path .. "[" .. label .. "]"
    end
    local value = t[k]
    if is_inherit_node(value) then
      if type(k) ~= "string" then
        error("nix.inherit cannot be used with a dynamic attribute name", 0)
      end
      entries[#entries + 1] = emit_inherit(node_data[value], k, level + 1, seen)
    else
      entries[#entries + 1] = label .. " = " .. emit_value(value, level + 1, seen) .. ";"
    end
  end
  seen.path = previous_path
  seen[t] = nil

  if seen.compact then
    return "{ " .. table.concat(entries, " ") .. " }"
  end
  local lines = { "{" }
  for _, entry in ipairs(entries) do
    lines[#lines + 1] = indent(level + 1, seen) .. entry
  end
  lines[#lines + 1] = indent(level, seen) .. "}"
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
    error(context .. " expects an array-like Lua table, got attribute keys")
  end
  if n == 0 then
    return "[ ]"
  end

  seen[t] = true
  local previous_path = seen.path or ""
  local entries = {}
  for i = 1, n do
    seen.path = join_index_path(previous_path, i)
    entries[i] = emit_atom(t[i], level + 1, seen)
  end
  seen.path = previous_path
  seen[t] = nil

  if seen.compact then
    return "[ " .. table.concat(entries, " ") .. " ]"
  end
  local lines = { "[" }
  for i = 1, n do
    lines[#lines + 1] = indent(level + 1, seen) .. entries[i]
  end
  lines[#lines + 1] = indent(level, seen) .. "]"
  return table.concat(lines, "\n")
end

local direct_args = {
  config = true,
  lib = true,
  pkgs = true,
}
local direct_arg_order = { "config", "lib", "pkgs" }

local function mark_args_used(seen)
  if seen and seen.arg_usage then
    seen.arg_usage.extra = true
  end
end

local function mark_param_used(seen, name)
  if seen and seen.arg_usage then
    seen.arg_usage.params[name] = true
  end
end

local function mark_text_identifiers(text, seen)
  for token in text:gmatch("[A-Za-z_][A-Za-z0-9_'%-]*") do
    if token == "args" then
      mark_args_used(seen)
    elseif direct_args[token] then
      mark_param_used(seen, token)
    end
  end
end

local function emit_arg(node, seen)
  local name = node_data[node].name
  if name == "args" then
    mark_args_used(seen)
    return "args"
  end
  if direct_args[name] then
    mark_param_used(seen, name)
    return name
  end
  mark_args_used(seen)
  return "args." .. attr_segment(name)
end

local function needs_parens_as_select_base(v)
  if is_node(v) then
    local kind = node_data[v].kind
    return not (kind == "arg" or kind == "var" or kind == "select" or kind == "param")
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
    return not (kind == "arg" or kind == "var" or kind == "select" or kind == "param" or kind == "apply")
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
  let = true,
  with = true,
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
  if d.pattern then
    local parts = {}
    for _, param in ipairs(d.pattern.params) do
      if param.has_default then
        parts[#parts + 1] = param.name .. " ? " .. emit_atom(param.default, level, seen)
      else
        parts[#parts + 1] = param.name
      end
    end
    if d.pattern.ellipsis then
      parts[#parts + 1] = "..."
    end
    local pattern
    if #parts == 0 then
      pattern = "{ }"
    else
      pattern = "{ " .. table.concat(parts, ", ") .. " }"
    end
    if d.pattern.bind then
      pattern = pattern .. "@" .. d.pattern.bind
    end
    return pattern .. ": " .. emit_value(d.body, level, seen)
  end

  local prefix = {}
  for _, name in ipairs(d.params) do
    prefix[#prefix + 1] = name .. ":"
  end
  return table.concat(prefix, " ") .. " " .. emit_value(d.body, level, seen)
end

local function emit_let(node, level, seen)
  local d = node_data[node]
  local keys = {}
  for k in pairs(d.bindings) do
    if type(k) ~= "string" then
      error("nix.let bindings must have string keys", 0)
    end
    keys[#keys + 1] = k
  end
  table.sort(keys)

  local previous_path = seen.path or ""
  local entries = {}
  for _, k in ipairs(keys) do
    seen.path = join_attr_path(previous_path, k)
    local value = d.bindings[k]
    if is_inherit_node(value) then
      entries[#entries + 1] = emit_inherit(node_data[value], k, level + 1, seen)
    else
      entries[#entries + 1] = attr_segment(k) .. " = " .. emit_value(value, level + 1, seen) .. ";"
    end
  end
  seen.path = previous_path
  local body = emit_value(d.body, level, seen)

  if seen.compact then
    return "let " .. table.concat(entries, " ") .. " in " .. body
  end
  local lines = { "let" }
  for _, entry in ipairs(entries) do
    lines[#lines + 1] = indent(level + 1, seen) .. entry
  end
  lines[#lines + 1] = indent(level, seen) .. "in"
  lines[#lines + 1] = indent(level, seen) .. body
  return table.concat(lines, "\n")
end

local function emit_with(node, level, seen)
  local d = node_data[node]
  return "with "
      .. emit_atom(d.scope, level, seen)
      .. "; "
      .. emit_value(d.body, level, seen)
end

local function emit_interpolate(node, level, seen)
  local d = node_data[node]
  local out = { '"' }
  for _, part in ipairs(d.parts) do
    if part.kind == "text" then
      out[#out + 1] = escape_string_content(part.value)
    else
      out[#out + 1] = "${" .. emit_value(part.value, level, seen) .. "}"
    end
  end
  out[#out + 1] = '"'
  return table.concat(out)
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
  local previous_usage = seen.arg_usage
  local usage = { extra = false, params = {} }
  seen.arg_usage = usage
  local body = emit_value(d.body, level, seen)
  seen.arg_usage = previous_usage
  local params = {}
  for _, name in ipairs(direct_arg_order) do
    if usage.params[name] then
      params[#params + 1] = name
    end
  end
  params[#params + 1] = "..."
  local pattern = "{ " .. table.concat(params, ", ") .. " }"
  if usage.extra then
    pattern = pattern .. "@args"
  end
  local header = pattern .. ":"
  if seen.compact then
    return header .. " " .. body
  end
  return header .. "\n" .. indent(level, seen) .. body
end

local function emit_node(node, level, seen)
  local d = node_data[node]
  local kind = d.kind
  if kind == "arg" then
    return emit_arg(node, seen)
  elseif kind == "var" then
    if d.name == "args" then
      mark_args_used(seen)
    end
    return d.name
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
  elseif kind == "let" then
    return emit_let(node, level, seen)
  elseif kind == "with" then
    return emit_with(node, level, seen)
  elseif kind == "rec_attrs" then
    return "rec " .. emit_set_table(d.value, level, seen, true)
  elseif kind == "interpolate" then
    return emit_interpolate(node, level, seen)
  elseif kind == "inherit" then
    error("nix.inherit marker can only be used as an attrset or let binding value", 0)
  elseif kind == "dynamic_key" then
    error("nix.dynamic_key can only be used as an attrset key", 0)
  elseif kind == "raw" then
    mark_text_identifiers(d.code, seen)
    return d.code
  elseif kind == "path" then
    return resolve_path(d, seen)
  elseif kind == "null" then
    return "null"
  elseif kind == "list" then
    return emit_list_table(d.values, level, seen, "nix.list")
  elseif kind == "attrs" then
    return emit_set_table(d.value, level, seen, true)
  elseif kind == "inline" then
    return emit_compact(d.value, level, seen)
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

-- Render an embedded expression on one line (used by string interpolation
-- inside generated shell snippets).
emit_compact = function(v, level, seen)
  local inner = {
    path = seen.path,
    indent = seen.indent,
    compact = true,
    input_dir = seen.input_dir,
    output_dir = seen.output_dir,
    arg_usage = seen.arg_usage,
  }
  return emit_value(v, level, inner)
end

-- Public rendering --------------------------------------------------------

local function new_seen(opts)
  local seen = { path = "", indent = "  ", compact = false }
  if opts then
    seen.input_dir = opts.input_dir
    seen.output_dir = opts.output_dir
    if opts.compact ~= nil then
      if type(opts.compact) ~= "boolean" then
        error("render option 'compact' must be a boolean", 3)
      end
      seen.compact = opts.compact
    end
    if opts.indent ~= nil then
      if type(opts.indent) ~= "number" or opts.indent < 0 or opts.indent ~= math.floor(opts.indent) then
        error("render option 'indent' must be a non-negative integer", 3)
      end
      seen.indent = string.rep(" ", opts.indent)
    end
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

-- Resolve a dotted Nix attribute path below a value (usually `pkgs`).
function M.p(base, path)
  local v = base
  for seg in path:gmatch("[^%.]+") do
    v = v[seg]
  end
  return v
end

-- Build a pkgs list from a list of dotted names.
function M.pkgs_list(pkgs, names)
  local out = {}
  for i, name in ipairs(names) do
    if type(name) == "string" then
      out[i] = M.p(pkgs, name)
    else
      out[i] = name
    end
  end
  return M.list(out)
end

return M
