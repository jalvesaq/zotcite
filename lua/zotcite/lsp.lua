local zwarn = require("zotcite").zwarn
local zotero = require("zotcite.zotero")
local const = require("zotcite.const")

local last_line = 0
local z_ls = {
    name = "zotero_ls",
    client_id = nil,
    initialized = false,
    stopped = true,
}

local compl_region = true

--- Resolve selected menu item
---@param key string
local resolve = function(key)
    local ref = zotero.get_ref_data(key)
    if not ref then return nil end

    local doc = ""
    local ttl = ref.title and ref.title or nil
    local etype = string.gsub(ref.etype, "([A-Z])", " %1")
    etype = string.lower(etype)
    doc = "**" .. ttl .. "**\n\n"
    if ref.etype == "journalArticle" and ref.publicationTitle then
        doc = doc .. "*" .. ref.publicationTitle .. "*\n\n"
    elseif ref.etype == "bookSection" and ref.bookTitle then
        doc = doc .. "In *" .. ref.bookTitle .. "*\n\n"
    end
    if ref.alastnm then doc = doc .. ref.alastnm end
    if ref.year then
        doc = doc .. " (" .. ref.year .. ") "
    else
        doc = doc .. " (????) "
    end
    return etype, doc
end

--- Fill completion menu
---@param lnum integer Line number
---@param char integer Cursor column
local complete = function(callback, lnum, char)
    local line = vim.api.nvim_buf_get_lines(0, lnum, lnum + 1, true)[1]
    local byte_idx = vim.fn.byteidx(line, char)
    if byte_idx < 0 then byte_idx = #line end
    local subline = line:sub(1, byte_idx)
    local word
    if vim.bo.filetype == "rnoweb" or vim.bo.filetype == "tex" then
        word = subline:match(".*{.-(%S+)$")
    else
        word = subline:match(".*@(%S+)$")
        if vim.bo.filetype == "typst" and not word then
            word = subline:match("#cite%(%s*<(%S+)$")
        end
    end

    if not word then
        callback(nil, { isIncomplete = false, items = {} })
        return
    end

    local compl_items = {}
    local bnm = vim.api.nvim_buf_get_name(0)
    if vim.fn.has("win32") == 1 then bnm = string.gsub(tostring(bnm), "\\", "/") end
    local itms = zotero.get_match(word, bnm)
    local text_edit_range = {
        start = {
            line = lnum,
            character = char - string.len(word),
        },
        ["end"] = {
            line = lnum,
            character = char,
        },
    }
    if itms then
        for _, v in pairs(itms) do
            local txt = string.format("%s (%s) %s", v.alastnm, v.year, v.title)
            if vim.fn.strwidth(txt) > 58 then
                txt = vim.fn.strcharpart(txt, 0, 58) .. "⋯"
            end
            local kt =
                require("zotcite.config").get_key_type(vim.api.nvim_get_current_buf())
            table.insert(compl_items, {
                label = txt,
                kind = vim.lsp.protocol.CompletionItemKind.Variable,
                textEdit = {
                    newText = kt == "zotero" and v.zotkey or v.citekey,
                    range = text_edit_range,
                },
            })
        end
    end
    callback(nil, { isIncomplete = false, items = compl_items })
end

--- Hover implementation
---@param lnum integer Line number
---@param char integer Cursor column
---@return table
local hover = function(lnum, char)
    local line = vim.api.nvim_buf_get_lines(0, lnum, lnum + 1, true)[1]

    -- Find zotero key
    local k = char
    local pre
    if vim.bo.filetype == "tex" or vim.bo.filetype == "rnoweb" then
        pre = line:sub(1, k):match(".-(" .. const.key_chars .. "-)$")
    else
        pre = line:sub(1, k):match(".*@(.*)")
    end
    if not pre then return {} end
    local pos = line:sub(k + 1, -1):match("^(%S*).*")
    if not pos then return {} end
    local subline = pre .. pos
    local kt = require("zotcite.config").get_key_type(vim.api.nvim_get_current_buf())
    local ktnz = kt ~= "zotero"
    local key = ktnz and subline:match("^(" .. const.key_chars .. "+)")
        or subline:match("^(" .. const.zotkey .. ")")
    if not key then return {} end
    local ttl, doc = resolve(key)
    if not ttl then return {} end
    local i, j
    if ktnz then
        i, j = line:find(key)
    else
        i, j = line:find(key .. const.key_chars .. "*")
    end
    if i then
        return {
            range = {
                start = {
                    line = lnum,
                    character = i - 1,
                },
                ["end"] = {
                    line = lnum,
                    character = j,
                },
            },
            contents = { kind = "markdown", value = ttl .. "\n\n---\n\n" .. doc },
        }
    end
    return { contents = { kind = "markdown", value = ttl .. "\n\n---\n\n" .. doc } }
end

--- Get list of "zotero_ls" servers attached to current buffer
---@return integer[]
local function get_z_id()
    local cids = vim.lsp.get_clients({ buffer = vim.api.nvim_get_current_buf() })
    local ids = {}
    for _, v in pairs(cids) do
        if v.name == z_ls.name then table.insert(ids, v.id) end
    end
    return ids
end

--- This function receives 4 arguments: method, params, callback, notify_callback
local function lsp_request(method, params, callback, _)
    if method == "textDocument/completion" then
        if not compl_region then
            callback(nil, { isIncomplete = false, items = {} })
            return
        end

        vim.schedule(
            function() complete(callback, params.position.line, params.position.character) end
        )
    elseif method == "completionItem/resolve" then
        local key = params.textEdit.newText

        local kt = require("zotcite.config").get_key_type(vim.api.nvim_get_current_buf())
        if kt == "zotero" then key = key:gsub("%-.*", "") end
        local ttl, doc = resolve(key)
        if ttl then
            params.detail = ttl
            params.documentation = { kind = "zinfo", value = doc }
        end
        callback(nil, params)
    elseif method == "textDocument/hover" then
        if not compl_region then
            callback(nil, { result = nil })
            return
        end
        local res = hover(params.position.line, params.position.character)
        if res then callback(nil, res) end
    elseif method == "initialize" then
        callback(nil, {
            capabilities = {
                textDocument = {
                    completion = { completionItem = { snippetSupport = false } },
                },
                hoverProvider = true,
                completionProvider = {
                    -- would work only if we could reset the completion
                    -- triggerCharacters = { "@" },
                    resolveProvider = true,
                },
            },
        })
    elseif method == "shutdown" then
        z_ls.stopped = true
        local zid = get_z_id()
        if #zid > 0 then
            for _, v in pairs(zid) do
                if vim.lsp.buf_is_attached(0, v) then vim.lsp.buf_detach_client(0, v) end
                vim.lsp.get_client_by_id(v):stop()
            end
        end
    else
        zwarn(
            string.format(
                'LSP method "%s" not implemented. Received `params`:\n%s',
                vim.inspect(method),
                vim.inspect(params)
            )
        )
    end
end

--- This function receives two arguments: method, params
local function lsp_notify(method, _)
    if method == "initialized" then
        z_ls.initialized = true
        z_ls.stopped = false
    end
end

-- Inspired by null-ls (see none-ls.nvim/lua/null-ls/rpc.lua)
local function lsp_start(_, _)
    return {
        request = lsp_request,
        notify = lsp_notify,
        is_closing = function() return z_ls.stopped end,
        terminate = function() z_ls.stopped = true end,
    }
end

--- Set the value of `compl_region` which indicates if the cursor is in a
--- region where the completion of Zotero's keys is meaningful for Rnoweb or
--- LaTeX documents
local function set_compl_region_rnw()
    local curpos = vim.api.nvim_win_get_cursor(0)
    if not curpos then
        compl_region = false
        return
    end
    local line = vim.api.nvim_buf_get_lines(0, curpos[1] - 1, curpos[1], true)[1]
    local subline = line:sub(1, curpos[2])
    local pre, pos = subline:match(".*(\\cite%S*{)(.*)")
    if pre and not pos:find("}") then
        compl_region = true
    else
        compl_region = false
    end
end

--- Set the value of `compl_region` which indicates if the cursor is in a
--- region where the completion of Zotero's keys is meaningful for Markdown
--- documents
local function set_compl_region_md()
    local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_get_current_buf(), 0, -1, true)
    local lnum = last_line

    -- Check if we are within normal markdown text
    compl_region = true
    for i = lnum, 1, -1 do
        if string.find(lines[i], "^```{") then
            -- within code block
            compl_region = false
            break
        else
            if string.find(lines[i], "^```$") then
                -- after a code block
                break
            else
                if
                    string.find(lines[i], "^---$") or string.find(lines[i], "^%.%.%.$")
                then
                    -- after or within YAML front matter
                    break
                end
            end
        end
    end
end

--- Set the value of `compl_region` which indicates if the cursor is in a
--- region where the completion of Zotero's keys is meaningful for Org documents
local function set_compl_region_org()
    local lines = vim.api.nvim_buf_get_lines(0, 0, last_line, false)

    -- Check if we are within a block of code
    compl_region = true
    for i = #lines, 1, -1 do
        local line = lines[i]:lower()
        -- after a block
        if line:find("^%s*#%+end_") then break end
        local block = line:match("^%s*#%+begin_(%a+)")
        if block then
            compl_region = not vim.tbl_contains({ "src", "example", "export" }, block)
            break
        end
    end
end

--- Call the appropriate function to set the value `compl_region`
local function on_cursor_move()
    if vim.bo.filetype == "rnoweb" or vim.bo.filetype == "tex" then
        set_compl_region_rnw()
    end
    local curpos = vim.api.nvim_win_get_cursor(0)
    if not curpos then return end
    local curline = curpos[1]
    if curline == last_line then return end
    last_line = curline
    if vim.bo.filetype == "org" then
        set_compl_region_org()
    else
        set_compl_region_md()
    end
end

local M = {}

--- Start or enable the language server
function M.start()
    -- TODO: remove this when nvim 0.12 is released
    if not vim.lsp.config then return end

    vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
        buffer = vim.api.nvim_get_current_buf(),
        callback = on_cursor_move,
    })
    vim.api.nvim_create_autocmd("CompleteDone", {
        buffer = vim.api.nvim_get_current_buf(),
        callback = require("zotcite.hl").citations,
    })

    local config = require("zotcite.config").get_config()
    vim.lsp.config(z_ls.name, { cmd = lsp_start, filetypes = config.filetypes })
    if z_ls.client_id then
        vim.lsp.enable(z_ls.name)
    else
        z_ls.client_id = vim.lsp.start({ name = z_ls.name, cmd = lsp_start })
    end
end

return M
