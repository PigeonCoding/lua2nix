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
  if expected_part and not tostring(err):find(expected_part, 1, true) then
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

local chained = lua2nix.config()
chained.services.displayManager.sddm.enable = true
chained.services.displayManager.sddm.theme = "catppuccin"
chained.networking.hostName = "pigeon"
eq(
  lua2nix.render_module(chained),
  '{ config, lib, pkgs, ... }@args:\n'
    .. '{\n'
    .. '  networking = {\n'
    .. '    hostName = "pigeon";\n'
    .. '  };\n'
    .. '  services = {\n'
    .. '    displayManager = {\n'
    .. '      sddm = {\n'
    .. '        enable = true;\n'
    .. '        theme = "catppuccin";\n'
    .. '      };\n'
    .. '    };\n'
    .. '  };\n'
    .. '}\n',
  "chained config assignment"
)

eq(
  lua2nix.render(chained, { compact = true }),
  '{ networking = { hostName = "pigeon"; }; services = { displayManager = { sddm = { enable = true; theme = "catppuccin"; }; }; }; }\n',
  "chained config compact rendering"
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
local num = lua2nix.arg("num")
local prefix = lua2nix.arg("prefix")
local suffix = lua2nix.arg("suffix")
local name = lua2nix.arg("name")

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

-- Milestone 3: control flow and expressions ------------------------------

eq(lua2nix.render(num + 1), "args.num + 1\n", "symbolic addition")
eq(lua2nix.render(1 + num), "1 + args.num\n", "literal plus symbolic addition")
eq(lua2nix.render(num - 1), "args.num - 1\n", "symbolic subtraction")
eq(lua2nix.render(num * 2), "args.num * 2\n", "symbolic multiplication")
eq(lua2nix.render(num / 2), "args.num / 2\n", "symbolic division")
eq(lua2nix.render(-num), "- args.num\n", "symbolic unary minus")
eq(lua2nix.render(prefix .. "-suffix"), 'args.prefix + "-suffix"\n', "symbolic string concatenation")
eq(lua2nix.render((num + 1) * 2), "(args.num + 1) * 2\n", "nested operator parentheses")
expect_error("Lua < on symbolic rejected", function()
  return num < 5
end, "comparison")

expect_error("Lua <= on symbolic rejected", function()
  return num <= 5
end, "comparison")

eq(lua2nix.render(lua2nix.eq(num, 5)), "args.num == 5\n", "nix.eq")
eq(lua2nix.render(lua2nix.ne(num, 5)), "args.num != 5\n", "nix.ne")
eq(lua2nix.render(lua2nix.lt(num, 5)), "args.num < 5\n", "nix.lt")
eq(lua2nix.render(lua2nix.le(num, 5)), "args.num <= 5\n", "nix.le")
eq(lua2nix.render(lua2nix.gt(num, 5)), "args.num > 5\n", "nix.gt")
eq(lua2nix.render(lua2nix.ge(num, 5)), "args.num >= 5\n", "nix.ge")

eq(
  lua2nix.render(lua2nix.and_(lua2nix.gt(num, 0), lua2nix.lt(num, 10))),
  "(args.num > 0) && (args.num < 10)\n",
  "nix.and_"
)
eq(
  lua2nix.render(lua2nix.or_(lua2nix.lt(num, 0), lua2nix.gt(num, 10))),
  "(args.num < 0) || (args.num > 10)\n",
  "nix.or_"
)
eq(lua2nix.render(lua2nix.not_(lua2nix.eq(num, 0))), "! (args.num == 0)\n", "nix.not_")

eq(
  lua2nix.render(lua2nix.if_condition(lua2nix.gt(num, 0), "positive", "negative")),
  'if (args.num > 0) then "positive" else "negative"\n',
  "nix.if_condition"
)
eq(lua2nix.render(lua2nix.if_(true, "a", "b")), 'if true then "a" else "b"\n', "nix.if_ alias")

eq(
  lua2nix.render(lua2nix.fn("x", function(x)
    return x + 1
  end)),
  "x: x + 1\n",
  "nix.fn single param"
)
eq(
  lua2nix.render(lua2nix.fn({ "a", "b" }, function(a, b)
    return a * b
  end)),
  "a: b: a * b\n",
  "nix.fn param array"
)
eq(
  lua2nix.render(lua2nix.fn("a", "b", function(a, b)
    return a + b
  end)),
  "a: b: a + b\n",
  "nix.fn variadic param names"
)
eq(
  lua2nix.render(lua2nix.fn("x", function(x)
    return x + 1
  end)(num)),
  "(x: x + 1) args.num\n",
  "nix.fn immediately applied"
)
eq(
  lua2nix.render(lua2nix.fn("x", function(x)
    return x.foo
  end)),
  "x: x.foo\n",
  "selection on lambda parameter"
)
eq(
  lua2nix.render(lua2nix.fn("f", function(f)
    return f(1)
  end)),
  "f: f 1\n",
  "calling lambda parameter"
)
eq(
  lua2nix.render(lua2nix.list({ lua2nix.fn("x", function(x) return x end) })),
  "[\n  (x: x)\n]\n",
  "lambda parenthesized in list"
)
eq(
  lua2nix.render(lua2nix.list({ lua2nix.if_condition(true, 1, 2) })),
  "[\n  (if true then 1 else 2)\n]\n",
  "if parenthesized in list"
)
eq(
  lua2nix.render(lua2nix.list({ num + 1 })),
  "[\n  (args.num + 1)\n]\n",
  "operator parenthesized in list"
)
eq(
  lua2nix.render(lib.mkIf(lua2nix.gt(num, 0), 1)),
  "lib.mkIf (args.num > 0) 1\n",
  "operator parenthesized in function argument"
)

eq(
  lua2nix.render(lua2nix.concat(prefix, "-suffix")),
  'args.prefix + "-suffix"\n',
  "nix.concat two args"
)
eq(
  lua2nix.render(lua2nix.concat(prefix, "-", suffix)),
  '(args.prefix + "-") + args.suffix\n',
  "nix.concat three args"
)
eq(
  lua2nix.render(lua2nix.list_concat(lua2nix.arg("a"), lua2nix.arg("b"))),
  "args.a ++ args.b\n",
  "nix.list_concat"
)
eq(
  lua2nix.render(lua2nix.list_concat(lua2nix.list({ 1 }), lua2nix.list({ 2 }))),
  "[\n  1\n] ++ [\n  2\n]\n",
  "nix.list_concat lists"
)
eq(
  lua2nix.render(lua2nix.update(lua2nix.arg("a"), lua2nix.arg("b"))),
  "args.a // args.b\n",
  "nix.update"
)

expect_error("unsupported symbolic modulo", function()
  return num % 2
end, "not supported")

expect_error("unsupported symbolic length", function()
  return #num
end, "not supported")

expect_error("invalid nix.fn parameter name", function()
  return lua2nix.fn("if", function(x)
    return x
  end)
end, "invalid Nix parameter name")

expect_error("symbolic zero-arg call rejected", function()
  return pkgs.foo()
end, "zero-argument")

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

-- Milestone 4: modules, imports, paths ------------------------------------

eq(
  lua2nix.render_module(lua2nix.module({ a = 1 })),
  "{ config, lib, pkgs, ... }@args:\n{\n  a = 1;\n}\n",
  "explicit nix.module wrapper"
)

local multi_expected = [[
{ config, lib, pkgs, ... }@args:
{
  imports = [
    ({ config, lib, pkgs, ... }@args:
    {
      a = 1;
    })
    ({ config, lib, pkgs, ... }@args:
    {
      b = 2;
    })
  ];
}
]]

eq(
  lua2nix.render_module({ { a = 1 }, lua2nix.module({ b = 2 }) }),
  multi_expected,
  "multiple modules returned as table list"
)

eq(
  lua2nix.render_module(lua2nix.list({ { a = 1 }, lua2nix.module({ b = 2 }) })),
  multi_expected,
  "multiple modules returned as nix.list"
)

eq(
  lua2nix.render({ p = lua2nix.path("./hardware-configuration.nix") }, {
    input_dir = "/repo/config",
    output_dir = "/repo/config",
  }),
  "{\n  p = ./hardware-configuration.nix;\n}\n",
  "path resolves relative to output in same dir"
)

eq(
  lua2nix.render({ p = lua2nix.path("./hardware-configuration.nix") }, {
    input_dir = "/repo/config",
    output_dir = "/repo/build/nix",
  }),
  "{\n  p = ../../config/hardware-configuration.nix;\n}\n",
  "path resolves relative to nested output dir"
)

eq(
  lua2nix.render({ p = lua2nix.path("../shared/foo.nix") }, {
    input_dir = "/repo/config",
    output_dir = "/repo/config/sub",
  }),
  "{\n  p = ../../shared/foo.nix;\n}\n",
  "path resolves parent relative path"
)

local fixture_dir = (os.getenv("PWD") or ".") .. "/tests/fixtures"
lua2nix.set_input_dir(fixture_dir)
local imported_fragment = lua2nix.import("import-fragment.lua")
lua2nix.set_input_dir(nil)

eq(
  lua2nix.render_module(imported_fragment, {
    input_dir = fixture_dir,
    output_dir = fixture_dir,
  }),
  '{ config, lib, pkgs, ... }@args:\n{\n  environment = {\n    systemPackages = [\n      pkgs.git\n    ];\n  };\n  imports = [\n    ./hardware-configuration.nix\n  ];\n}\n',
  "nix.import Lua fragment"
)

local nested = lua2nix.import("tests/fixtures/nested/outer.lua")
eq(lua2nix.render(nested), '{\n  value = 42;\n}\n', "nix.import nested relative Lua import")

expect_error("invalid top-level module list element", function()
  return lua2nix.render_module({ { a = 1 }, 42 })
end, "module list element")

expect_error("invalid nix.module body", function()
  return lua2nix.module("not a table")
end, "nix.module")

expect_error("nix.import missing file", function()
  return lua2nix.import("tests/fixtures/does-not-exist.lua")
end, "cannot load Lua file")

-- Milestone 6: diagnostics ------------------------------------------------

expect_error("conversion error includes nested list path", function()
  return lua2nix.render({ foo = { bar = { "ok", function() end } } })
end, "foo.bar[2]")

expect_error("conversion error includes mixed table path", function()
  return lua2nix.render({ foo = { bar = { [1] = "x", extra = true } } })
end, "foo.bar")

expect_error("conversion error quotes non-identifier path", function()
  return lua2nix.render({ foo = { ["not valid"] = function() end } })
end, 'foo["not valid"]')

-- Milestone 7: advanced AST builders --------------------------------------

eq(lua2nix.render(lua2nix.var("foo")), "foo\n", "nix.var")
eq(lua2nix.render(lua2nix.var("foo-bar")), "foo-bar\n", "nix.var hyphenated identifier")

expect_error("nix.var rejects keyword", function()
  return lua2nix.var("if")
end, "valid Nix identifier")

expect_error("nix.var rejects invalid name", function()
  return lua2nix.var("not valid")
end, "valid Nix identifier")

eq(
  lua2nix.render(lua2nix.fn({
    params = { "a", "b" },
  }, function(a, b)
    return a + b
  end)),
  "{ a, b }: a + b\n",
  "nix.fn attrset pattern"
)

eq(
  lua2nix.render(lua2nix.fn({
    params = {
      "stdenv",
      { name = "lib", default = pkgs.lib },
      { name = "pname", default = "demo" },
    },
    ellipsis = true,
    bind = "args",
  }, function(stdenv, lib, pname, args)
    return args.extra
  end)),
  '{ stdenv, lib ? pkgs.lib, pname ? "demo", ... }@args: args.extra\n',
  "nix.fn attrset pattern defaults ellipsis bind"
)

eq(
  lua2nix.render(lua2nix.fn({
    params = {
      "a",
      {
        name = "b",
        default = function(params)
          return params.a + 1
        end,
      },
    },
  }, function(a, b)
    return b
  end)),
  "{ a, b ? (a + 1) }: b\n",
  "nix.fn pattern default callback"
)

eq(
  lua2nix.render(lua2nix.fn({
    params = {},
    ellipsis = true,
    bind = "all",
  }, function(all)
    return all.x
  end)),
  "{ ... }@all: all.x\n",
  "nix.fn empty pattern with ellipsis and bind"
)

expect_error("nix.fn pattern rejects unknown option", function()
  return lua2nix.fn({ params = {}, nope = true }, function() return 1 end)
end, "unknown pattern option")

expect_error("nix.fn pattern rejects non-boolean ellipsis", function()
  return lua2nix.fn({ ellipsis = "yes" }, function() return 1 end)
end, "must be a boolean")

expect_error("nix.fn pattern rejects duplicate param", function()
  return lua2nix.fn({ params = { "a", "a" } }, function(a) return a end)
end, "duplicate pattern parameter")

expect_error("nix.fn pattern rejects bind conflict", function()
  return lua2nix.fn({ params = { "args" }, bind = "args" }, function() return 1 end)
end, "conflicts with pattern parameter")

expect_error("nix.fn pattern rejects sparse params", function()
  return lua2nix.fn({ params = { [1] = "a", [3] = "b" } }, function() return 1 end)
end, "contiguous array table")

eq(
  lua2nix.render(lua2nix.let({ a = 1 }, lua2nix.var("a") + 1)),
  "let\n  a = 1;\nin\na + 1\n",
  "nix.let"
)

eq(
  lua2nix.render(lua2nix.let({ b = 2, a = 1 }, lua2nix.var("a") + lua2nix.var("b"))),
  "let\n  a = 1;\n  b = 2;\nin\na + b\n",
  "nix.let sorts bindings"
)

eq(
  lua2nix.render(lua2nix.let({ a = 1, lib = lua2nix.inherit(pkgs) }, lua2nix.var("a"))),
  "let\n  a = 1;\n  inherit (pkgs) lib;\nin\na\n",
  "nix.let with inherit"
)

expect_error("nix.let rejects empty bindings", function()
  return lua2nix.let({}, 1)
end, "at least one binding")

expect_error("nix.let rejects non-table bindings", function()
  return lua2nix.let(1, 1)
end, "table of bindings")

eq(
  lua2nix.render(lua2nix.with(pkgs, lua2nix.var("hello"))),
  "with pkgs; hello\n",
  "nix.with"
)

eq(
  lua2nix.render(lua2nix.list({ lua2nix.with(pkgs, lua2nix.var("hello")) })),
  "[\n  (with pkgs; hello)\n]\n",
  "nix.with parenthesized in list"
)

eq(
  lua2nix.render(lua2nix.interpolate("hello ", name, "! ${literal}")),
  '"hello ${args.name}! \\${literal}"\n',
  "nix.interpolate"
)

eq(
  lua2nix.render(lua2nix.interpolate("escaped \"quote\" ", 42, " ", true)),
  '"escaped \\"quote\\" ${42} ${true}"\n',
  "nix.interpolate escapes and literals"
)

expect_error("nix.interpolate rejects zero args", function()
  return lua2nix.interpolate()
end, "at least one argument")

expect_error("nix.interpolate rejects nil", function()
  return lua2nix.interpolate("x", nil)
end, "does not accept nil")

eq(
  lua2nix.render(lua2nix.rec_attrs({ a = 1, b = lua2nix.var("a") + 1 })),
  "rec {\n  a = 1;\n  b = a + 1;\n}\n",
  "nix.rec_attrs"
)

eq(
  lua2nix.render({ list = lua2nix.list({ lua2nix.rec_attrs({ a = 1 }) }) }),
  "{\n  list = [\n    rec {\n      a = 1;\n    }\n  ];\n}\n",
  "rec attrset nested in list"
)

eq(lua2nix.render(lua2nix.rec({ a = 1 })), "rec {\n  a = 1;\n}\n", "nix.rec alias")

eq(
  lua2nix.render({ foo = lua2nix.inherit(), bar = lua2nix.inherit(pkgs) }),
  "{\n  inherit (pkgs) bar;\n  inherit foo;\n}\n",
  "nix.inherit bare and from source"
)

expect_error("nix.inherit as expression rejected", function()
  return lua2nix.render(lua2nix.inherit())
end, "only be used as an attrset or let binding value")

expect_error("nix.inherit keyword key rejected", function()
  return lua2nix.render({ ["if"] = lua2nix.inherit() })
end, "identifier attribute name")

expect_error("nix.inherit dynamic key rejected", function()
  return lua2nix.render({ [lua2nix.dynamic_key(name)] = lua2nix.inherit() })
end, "dynamic attribute name")

eq(
  lua2nix.render({ [lua2nix.dynamic_key(name)] = 1, normal = 2 }),
  "{\n  normal = 2;\n  ${args.name} = 1;\n}\n",
  "nix.dynamic_key"
)

local dynamic_one = lua2nix.dynamic_key(prefix)
local dynamic_two = lua2nix.dynamic_key(suffix)
eq(
  lua2nix.render({ [dynamic_one] = 1, [dynamic_two] = 2 }),
  "{\n  ${args.prefix} = 1;\n  ${args.suffix} = 2;\n}\n",
  "nix.dynamic_key stable ordering"
)

expect_error("nix.dynamic_key as expression rejected", function()
  return lua2nix.render(lua2nix.dynamic_key(name))
end, "only be used as an attrset key")

expect_error("nix.dynamic_key mixed with array rejected", function()
  return lua2nix.render({ "x", [lua2nix.dynamic_key(name)] = 1 })
end, "mixed")

expect_error("nix.dynamic_key rejects nil", function()
  return lua2nix.dynamic_key()
end, "expects a Nix expression")

eq(
  lua2nix.render(lua2nix.overlay(function(final, prev)
    return { foo = prev.foo }
  end)),
  "final: prev: {\n  foo = prev.foo;\n}\n",
  "nix.overlay"
)

expect_error("nix.overlay rejects non-function", function()
  return lua2nix.overlay({})
end, "callback function")

eq(
  lua2nix.render(lua2nix.mk_derivation(pkgs, { pname = "demo", version = "1.0" })),
  'pkgs.stdenv.mkDerivation {\n  pname = "demo";\n  version = "1.0";\n}\n',
  "nix.mk_derivation"
)

eq(lua2nix.mkDerivation, lua2nix.mk_derivation, "nix.mkDerivation alias")

expect_error("nix.mk_derivation rejects non-symbolic pkgs", function()
  return lua2nix.mk_derivation({}, {})
end, "symbolic pkgs expression")

expect_error("nix.mk_derivation rejects bad attrs", function()
  return lua2nix.mk_derivation(pkgs, "not attrs")
end, "attrs table or expression")

eq(
  lua2nix.render(lua2nix.wrap_program(pkgs, "git")),
  'pkgs.symlinkJoin {\n'
    .. '  buildInputs = [\n'
    .. '    pkgs.makeWrapper\n'
    .. '  ];\n'
    .. '  name = "git-wrapped";\n'
    .. '  paths = [\n'
    .. '    pkgs.git\n'
    .. '  ];\n'
    .. '  postBuild = "wrapProgram \\"$out/bin/git\\"";\n'
    .. '}\n',
  "nix.wrap_program default wrapper"
)

eq(lua2nix.wrapProgram, lua2nix.wrap_program, "nix.wrapProgram alias")

eq(
  lua2nix.render(lua2nix.wrap_program(pkgs, "git", {
    binary = "git";
    name = "git-custom";
    path = { pkgs.openssh, "git" };
    env = {
      GIT_CONFIG_GLOBAL = "/dev/null";
      GIT_PAGER = "cat";
    };
    unset = { "PAGER" };
    flags = { "--no-pager", "--paginate" };
  })),
  [=[pkgs.symlinkJoin {
  buildInputs = [
    pkgs.makeWrapper
  ];
  name = "git-custom";
  paths = [
    pkgs.git
  ];
  postBuild = "wrapProgram \"$out/bin/git\" \\\n  --prefix PATH : \"${pkgs.lib.makeBinPath [ pkgs.openssh pkgs.git ]}\" \\\n  --set GIT_CONFIG_GLOBAL '/dev/null' \\\n  --set GIT_PAGER 'cat' \\\n  --unset PAGER \\\n  --add-flags '--no-pager --paginate'";
}
]=],
  "nix.wrap_program options"
)

eq(
  lua2nix.render(lua2nix.wrap_program(pkgs, pkgs.hello, {
    binary = "hello";
    env = { GREETING = name };
    flags = { "--name", name };
  })),
  [=[pkgs.symlinkJoin {
  buildInputs = [
    pkgs.makeWrapper
  ];
  name = "hello-wrapped";
  paths = [
    pkgs.hello
  ];
  postBuild = "wrapProgram \"$out/bin/hello\" \\\n  --set GREETING \"${args.name}\" \\\n  --add-flags \"--name ${args.name}\"";
}
]=],
  "nix.wrap_program symbolic package and values"
)

expect_error("nix.wrap_program rejects non-symbolic pkgs", function()
  return lua2nix.wrap_program({}, "git")
end, "symbolic pkgs expression")

expect_error("nix.wrap_program rejects invalid program", function()
  return lua2nix.wrap_program(pkgs, 42)
end, "package name string or symbolic package expression")

expect_error("nix.wrap_program requires binary for symbolic package", function()
  return lua2nix.wrap_program(pkgs, pkgs.git)
end, "binary")

expect_error("nix.wrap_program rejects unknown option", function()
  return lua2nix.wrap_program(pkgs, "git", { nope = true })
end, "unknown option")

expect_error("nix.wrap_program rejects conflicting aliases", function()
  return lua2nix.wrap_program(pkgs, "git", { path = {}, runtimeInputs = {} })
end, "only one")

expect_error("nix.wrap_program rejects invalid env name", function()
  return lua2nix.wrap_program(pkgs, "git", { env = { ["bad-name"] = "x" } })
end, "invalid environment variable name")

expect_error("nix.wrap_program rejects invalid env value", function()
  return lua2nix.wrap_program(pkgs, "git", { env = { FOO = {} } })
end, "must be a string")

expect_error("nix.wrap_program rejects invalid path entry", function()
  return lua2nix.wrap_program(pkgs, "git", { path = { 42 } })
end, "path entry")

eq(
  lua2nix.render({ a = 1, b = { "x", "y" } }, { compact = true }),
  '{ a = 1; b = [ "x" "y" ]; }\n',
  "compact rendering"
)

eq(
  lua2nix.render_module({ a = 1 }, { compact = true }),
  "{ config, lib, pkgs, ... }@args: { a = 1; }\n",
  "compact module rendering"
)

eq(
  lua2nix.render(lua2nix.let({ a = 1 }, lua2nix.var("a")), { compact = true }),
  "let a = 1; in a\n",
  "compact let rendering"
)

eq(
  lua2nix.render({ a = 1 }, { indent = 4 }),
  "{\n    a = 1;\n}\n",
  "custom indent width"
)

expect_error("invalid compact option", function()
  return lua2nix.render({}, { compact = "yes" })
end, "must be a boolean")

expect_error("invalid indent option", function()
  return lua2nix.render({}, { indent = -1 })
end, "non-negative integer")

-- Merging config fragments ------------------------------------------------

eq(
  lua2nix.render(lua2nix.merge(
    {
      a = { x = 1, nested = { keep = true } },
      list = { "a" },
      scalar = "main",
    },
    {
      a = { y = 2, nested = { added = true } },
      list = { "b" },
      scalar = "fragment",
    }
  )),
  [=[{
  a = {
    nested = {
      added = true;
      keep = true;
    };
    x = 1;
    y = 2;
  };
  list = [
    "a"
    "b"
  ];
  scalar = "fragment";
}
]=],
  "nix.merge recursive attrsets, list concat, and override"
)

eq(
  lua2nix.render(lua2nix.merge(
    { xs = lua2nix.list({ 1 }) },
    { xs = lua2nix.list({ 2 }) }
  )),
  "{\n  xs = [\n    1\n    2\n  ];\n}\n",
  "nix.merge concatenates explicit nix.list values"
)

eq(
  lua2nix.render_module(lua2nix.module(lua2nix.merge(
    lua2nix.module({ a = 1 }),
    lua2nix.module({ b = 2 })
  ))),
  "{ config, lib, pkgs, ... }@args:\n{\n  a = 1;\n  b = 2;\n}\n",
  "nix.merge unwraps nix.module wrappers"
)

eq(lua2nix.render(lua2nix.merge()), "{ }\n", "nix.merge with no arguments")
eq(lua2nix.import_merge, lua2nix.merge, "nix.import_merge alias")

lua2nix.set_input_dir(fixture_dir)
local merged_fragment = lua2nix.merge(
  { environment = { systemPackages = lua2nix.list({ pkgs.hello }) } },
  "import-fragment.lua"
)
lua2nix.set_input_dir(nil)

eq(
  lua2nix.render_module(merged_fragment, {
    input_dir = fixture_dir,
    output_dir = fixture_dir,
  }),
  [=[{ config, lib, pkgs, ... }@args:
{
  environment = {
    systemPackages = [
      pkgs.hello
      pkgs.git
    ];
  };
  imports = [
    ./hardware-configuration.nix
  ];
}
]=],
  "nix.merge imports and merges a Lua file path"
)

expect_error("nix.merge rejects mixing list and attrset", function()
  return lua2nix.merge({ "a" }, { b = 1 })
end, "cannot merge a Nix list")

expect_error("nix.merge rejects empty path", function()
  return lua2nix.merge({}, "")
end, "must not be empty")

print("all tests passed")
