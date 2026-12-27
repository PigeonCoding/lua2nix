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

local function expect_error(name, fn, expected_part)
  local ok, err = pcall(fn)
  if ok then
    io.stderr:write("FAIL " .. name .. " (expected error)\n")
    os.exit(1)
  end
  if expected_part and not tostring(err):find(expected_part) then
    io.stderr:write("FAIL " .. name .. "\n")
    io.stderr:write("expected error containing: " .. expected_part .. "\n")
    io.stderr:write("actual error: " .. tostring(err) .. "\n")
    os.exit(1)
  end
  print("ok - " .. name)
end

-- Milestone 1: concrete values -------------------------------------------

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

expect_error("mixed table rejected", function()
  return lua2nix.render({ [1] = "a", foo = "b" })
end, "mixed")

expect_error("sparse table rejected", function()
  return lua2nix.render({ [1] = "a", [3] = "c" })
end, "sparse")

-- Milestone 2: symbolic expressions --------------------------------------

local pkgs = lua2nix.arg("pkgs")
local lib = lua2nix.arg("lib")
local config = lua2nix.arg("config")
local inputs = lua2nix.arg("inputs")

eq(lua2nix.render(lua2nix.arg("pkgs")), "pkgs\n", "arg uses direct formal param")
eq(lua2nix.render(lua2nix.arg("config")), "config\n", "arg config")
eq(lua2nix.render(lua2nix.arg("inputs")), "args.inputs\n", "arg extra via @args")
eq(lua2nix.render(lua2nix.arg("my-arg")), "args.my-arg\n", "arg hyphenated name")
eq(lua2nix.render(lua2nix.arg("my arg")), 'args."my arg"\n', "arg quoted name")

eq(lua2nix.render(pkgs.git), "pkgs.git\n", "symbolic selection")
eq(lua2nix.render(pkgs["foo-bar"]), "pkgs.foo-bar\n", "symbolic hyphenated selection")
eq(lua2nix.render(pkgs["if"]), 'pkgs."if"\n', "symbolic keyword selection")
eq(lua2nix.render(pkgs.stdenv.mkDerivation), "pkgs.stdenv.mkDerivation\n", "chained selection")

eq(
  lua2nix.render(lib.mkIf(config.services.openssh.enable, true)),
  "lib.mkIf config.services.openssh.enable true\n",
  "symbolic function application"
)

eq(
  lua2nix.render(lib.mkIf(true, { enable = true })),
  "lib.mkIf true {\n  enable = true;\n}\n",
  "symbolic call with attrset arg"
)

eq(
  lua2nix.render(lua2nix.list({ lib.mkDefault(true) })),
  "[\n  (lib.mkDefault true)\n]\n",
  "application parenthesized in list"
)

eq(
  lua2nix.render(pkgs.stdenv.mkDerivation({ pname = "demo" }).outPath),
  '(pkgs.stdenv.mkDerivation {\n  pname = "demo";\n}).outPath\n',
  "selection on application parenthesized"
)

eq(
  lua2nix.render({ x = lua2nix.raw("builtins.toString 1") }),
  "{\n  x = builtins.toString 1;\n}\n",
  "raw expression in attrset"
)

eq(
  lua2nix.render(lua2nix.list({ lua2nix.raw("1 + 2") })),
  "[\n  (1 + 2)\n]\n",
  "raw expression parenthesized in list"
)

eq(lua2nix.render(lua2nix.path("./hardware-configuration.nix")), "./hardware-configuration.nix\n", "relative path")
eq(lua2nix.render(lua2nix.path("foo/bar.nix")), "./foo/bar.nix\n", "relative path gets ./ prefix")
eq(lua2nix.render(lua2nix.path("/etc/foo")), "/etc/foo\n", "absolute path")

eq(lua2nix.render({ x = lua2nix.null }), "{\n  x = null;\n}\n", "explicit null")
eq(lua2nix.render(lua2nix.list({})), "[ ]\n", "empty explicit list")
eq(lua2nix.render(lua2nix.attrs({})), "{ }\n", "empty explicit attrset")

eq(
  lua2nix.render({ inputs = lua2nix.arg("inputs").foo }),
  "{\n  inputs = args.inputs.foo;\n}\n",
  "extra arg selection inside config"
)

expect_error("nix.attrs rejects array table", function()
  return lua2nix.render(lua2nix.attrs({ "a", "b" }))
end, "nix.attrs")

expect_error("nix.list rejects attrset table", function()
  return lua2nix.render(lua2nix.list({ a = 1 }))
end, "nix.list")

expect_error("unsupported symbolic arithmetic", function()
  return pkgs.foo + 1
end, "symbolic Nix expression")

expect_error("unsupported symbolic concat", function()
  return pkgs.foo .. "x"
end, "symbolic Nix expression")

expect_error("symbolic zero-arg call rejected", function()
  return pkgs.foo()
end, "zero%-argument")

expect_error("symbolic attribute assignment rejected", function()
  pkgs.foo = 1
end, "immutable")

expect_error("non-string symbolic index rejected", function()
  return pkgs[1]
end, "string attribute names")

eq(
  lua2nix.render_module({
    environment = {
      systemPackages = lua2nix.list({ pkgs.git }),
    },
  }),
  '{ config, lib, pkgs, ... }@args:\n{\n  environment = {\n    systemPackages = [\n      pkgs.git\n    ];\n  };\n}\n',
  "module with symbolic list"
)

print("all tests passed")
