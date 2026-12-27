-- lua2nix: turn Lua data into Nix expressions.
-- Milestone 1: concrete Lua values -> Nix attrset/list/primitive.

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

local function attr_name(s)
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
    return "list"
  end
  return "set"
end

local emit_value

local function indent(level)
  return string.rep("  ", level)
end

local function emit_set(t, level, seen)
  seen[t] = true
  local keys = {}
  for k in pairs(t) do
    keys[#keys + 1] = k
  end
  table.sort(keys)

  if #keys == 0 then
    seen[t] = nil
    return "{ }"
  end

  local lines = { "{" }
  for _, k in ipairs(keys) do
    local v = t[k]
    lines[#lines + 1] = indent(level + 1)
      .. attr_name(k)
      .. " = "
      .. emit_value(v, level + 1, seen)
      .. ";"
  end
  lines[#lines + 1] = indent(level) .. "}"
  seen[t] = nil
  return table.concat(lines, "\n")
end

local function emit_list(t, level, seen)
  seen[t] = true
  local n = #t
  if n == 0 then
    seen[t] = nil
    return "[ ]"
  end

  local lines = { "[" }
  for i = 1, n do
    lines[#lines + 1] = indent(level + 1) .. emit_value(t[i], level + 1, seen)
  end
  lines[#lines + 1] = indent(level) .. "]"
  seen[t] = nil
  return table.concat(lines, "\n")
end

emit_value = function(v, level, seen)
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
    if seen[v] then
      error("cannot convert cyclic Lua table to Nix")
    end
    if classify_table(v) == "list" then
      return emit_list(v, level, seen)
    end
    return emit_set(v, level, seen)
  else
    error("cannot convert Lua value of type " .. kind .. " to Nix")
  end
end

-- Render a Lua config table as a NixOS/Home Manager module.
function M.render_module(value)
  if type(value) ~= "table" then
    error("configuration file must return a table, got " .. type(value))
  end
  local body = emit_value(value, 0, {})
  return "{ config, lib, pkgs, ... }@args:\n" .. body .. "\n"
end

-- Render any concrete Lua value as a Nix expression.
function M.render(value)
  return emit_value(value, 0, {}) .. "\n"
end

return M
