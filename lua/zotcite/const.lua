local M = {}

--- Lua character class of the characters allowed
--- in a template or Better BibTeX citation key
M.key_chars = "[%w%-_\192-\244\128-\191]"

--- Zotero item key: eight upper-case letters or digits
M.zotkey = ("[0-9A-Z]"):rep(8)

return M
