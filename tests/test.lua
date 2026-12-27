package.path = "./lua/?.lua;./lua/?/init.lua;" .. package.path

local lua2nix = require("lua2nix")

local function eq(actual, expected, name)
  if actual ~= expected then
    io.stderr:write("FAIL " .. name .. "\n")
    io.stderr:write("expected:\n" .. expected .. "\n")
    io.stderr:write("actual:\n" .. actual .. "\n")
    os.exit(1)
  end
  print("ok - " .. name)
end

eq(lua2nix.render("hello"), '"hello"\n', "string")
eq(lua2nix.render('a"b'), '"a\\"b"\n', "quote escaping")
eq(lua2nix.render("${x}"), '"\\${x}"\n', "interpolation escaping")
eq(lua2nix.render(42), "42\n", "integer")
eq(lua2nix.render(true), "true\n", "boolean")

eq(
  lua2nix.render({ a = 1, ["foo-bar"] = "x" }),
  '{\n  a = 1;\n  foo-bar = "x";\n}\n',
  "attribute set with hyphenated key"
)

eq(
  lua2nix.render({ "a", "b" }),
  '[\n  "a"\n  "b"\n]\n',
  "array becomes list"
)

eq(
  lua2nix.render_module({ networking = { hostName = "host" } }),
  '{ config, lib, pkgs, ... }@args:\n{\n  networking = {\n    hostName = "host";\n  };\n}\n',
  "module wrapper"
)

local ok = pcall(lua2nix.render, { [1] = "a", foo = "b" })
if ok then
  io.stderr:write("FAIL mixed table should error\n")
  os.exit(1)
end
print("ok - mixed table rejected")

local ok2 = pcall(lua2nix.render, { [1] = "a", [3] = "c" })
if ok2 then
  io.stderr:write("FAIL sparse table should error\n")
  os.exit(1)
end
print("ok - sparse table rejected")

print("all tests passed")
