local nix = require("lua2nix")
local inner = nix.import("inner.lua")

return { value = inner.answer }
