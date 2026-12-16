---@class ZotciteUserOpts
---Whether to syntax highlight citation keys
---@field hl_cite_key? boolean
---Reference field to as sorting key by :Zseek
---@field sort_key? string
---Value to set the Vim option 'conceallevel'
---@field conceallevel? -1 | 0 | 1 | 2 | 3
---Freeze Neovim after opening a PDF attachment
---@field wait_attachment? boolean
---Open PDF attachments in Zotero
---@field open_in_zotero? boolean
---Space separated list of file types
---for which Zotcite is enabled
---@field filetypes? string[]
---Absolute path to `python3` executable
---@field python_path? string
---Application to extract notes from PDF documents
---@field pdf_extractor? '"pdfnotes.py"' | '"pdfnotes2.py"'
---Template for citation keys
---@field citation_template? string
---Type of citation key (internal Zotero key or template based)
---@field key_type? '"template"' | '"better-bibtex"' | '"zotero"'
---Path to `zotero.sqlite`
---@field zotero_sqlite_path? string
---Path to attachments directory (if any)
---@field attach_dir? string
---Temporary directory
---@field tmpdir? string
---Directory of zotcite's Python scripts
---@field python_scripts_path? string
---Zotero encoding (by default, "utf-8" on Linux
---and "latin1" on Windows)
---@field zotero_encoding? string
---Fields to be excluded from Zotero references
---@field exclude_fields? string
---String used to separate the year from the
---page in references (by default, ", p. ")
---@field year_page_sep? string
---@field open_cmd? string Command to open attachments
---Space separated list of title words to be
---excluded from citation keys
---@field banned_words? string
---Fallback TeX root path relative to the buffer directory, or resolver function,
---used when no `% !TeX root = ...` is found
---@field tex_fallback_root? string|fun(buffer_path: string): string?
---Fallback Typst root path relative to the buffer directory, or resolver function,
---used when no `#bibliography(...)` is found in the current buffer
---@field typst_fallback_root? string|fun(buffer_path: string): string?
---Look for bibliography files relative to the current file (default) or working directory
---@field bib_relative_to? string '"file_dir"' | '"working_dir"'
---Functions to run on various events. Do `:help zotcite_hook` for more information.
---@field hook? { bib_ref: fun(e: table): table }

---@type ZotciteUserOpts
local config = {
    key_type = "template",
    hl_cite_key = true,
    sort_key = "dateModified",
    conceallevel = -1,
    wait_attachment = false,
    open_in_zotero = false,
    filetypes = {
        "tex",
        "markdown",
        "pandoc",
        "quarto",
        "rmd",
        "rnoweb",
        "typst",
        "vimwiki",
        "org",
    },
    python_path = "python3",
    pdf_extractor = "pdfnotes.py",
    tex_fallback_root = "../main.tex",
    typst_fallback_root = "../main.typ",
    bib_relative_to = "file_dir",
}

local did_global_init = false
local first_buf
local key_type = {}

local zwarn = require("zotcite").zwarn

local M = {}

local b = {}

M.info = {}

M.show = function()
    local info = {}
    for k, v in pairs(config) do
        table.insert(info, { k, "Identifier" })
        table.insert(info, { " = ", "Operator" })
        table.insert(info, { vim.inspect(v) .. "\n" })
    end
    vim.schedule(function() vim.api.nvim_echo(info, false, {}) end)
end

local set_buffer_key_type = function()
    local bn = vim.api.nvim_get_current_buf()
    if vim.tbl_contains({ "tex", "rnoweb", "typst" }, vim.bo.filetype) then
        local ptrn = vim.bo.filetype == "typst" and "^%s*//" or "^%s*%%"
        ptrn = ptrn .. "%s*zotcite%-key%-type%s*=%s*"
        local lines = vim.api.nvim_buf_get_lines(0, 0, -1, true)
        for _, v in pairs(lines) do
            if v:find(ptrn) then
                local kt = v:match(".*zotcite%-key%-type%s*=%s*(%S*)")
                if vim.tbl_contains({ "zotero", "template", "better-bibtex" }, kt) then
                    key_type[bn] = kt
                    return
                end
            end
        end
    elseif vim.bo.filetype == "org" then
        local kt = require("zotcite.get").org_keyword("zotcite-key-type", bn)
        if kt and vim.tbl_contains({ "zotero", "template", "better-bibtex" }, kt[1]) then
            key_type[bn] = kt[1]
            return
        end
    else
        local kt = require("zotcite.get").yaml_field("zotcite-key-type", bn)
        if kt and type(kt) == "string" then
            if vim.tbl_contains({ "zotero", "template", "better-bibtex" }, kt) then
                key_type[bn] = kt
                return
            end
        end
    end
    key_type[bn] = config.key_type
end

M.get_key_type = function(bufnr) return key_type[bufnr] end

local update_config = function()
    local zotcite = require("zotcite")
    if zotcite.user_opts then
        for k, v in pairs(zotcite.user_opts) do
            config[k] = v
        end
    end
end

M.has_buffer = function(bufnr)
    for _, v in pairs(b) do
        if v.bufnr == bufnr then return v end
    end
    return nil
end

M.get_b = function() return b end

local set_path = function()
    if not config.python_scripts_path then
        config.python_scripts_path = debug.getinfo(1, "S").source:match("^@(.*)/lua.*")
            .. "/scripts"
    end
    if vim.fn.has("win32") == 1 then
        local zpath = config.python_scripts_path:gsub("/", "\\")
        if not vim.env.PATH:find(zpath) then
            vim.env.PATH = zpath .. ";" .. vim.env.PATH
        end
    else
        if not vim.env.PATH:find(config.python_scripts_path) then
            vim.env.PATH = config.python_scripts_path .. ":" .. vim.env.PATH
        end
    end
end

local global_init = function()
    if vim.fn.executable("sqlite3") == 0 then
        zwarn("`sqlite3` executable not found. Please, install it.", true)
        return false
    end
    -- Get Zotero data
    local t1 = vim.uv.hrtime()
    require("zotcite.zotero").init()
    local t2 = vim.uv.hrtime()
    M.info["Zotero init time (ms)"] = math.floor(0.5 + (t2 - t1) / 1000000)
    local info = require("zotcite.zotero").info()
    if not info then
        zwarn("Failed to get information from Zotero", true)
        return false
    end

    require("zotcite.hl").citations()
    require("zotcite.lsp").start()

    set_path()
    vim.env.RmdFile = vim.fn.expand("%:p")

    vim.api.nvim_create_user_command(
        "Zseek",
        function(tbl)
            require("zotcite.seek").refs(tbl.args, require("zotcite.seek").print)
        end,
        { nargs = "?", desc = "Zotcite: seek references" }
    )
    vim.api.nvim_create_user_command(
        "Znote",
        function(tbl) require("zotcite.get").note(tbl.args) end,
        { nargs = "?", desc = "Zotcite: insert Zotero notes" }
    )
    vim.api.nvim_create_user_command(
        "Zannotations",
        function(tbl) require("zotcite.get").annotations(tbl.args, false) end,
        { nargs = "?", desc = "Zotcite: insert Zotero annotations" }
    )
    vim.api.nvim_create_user_command(
        "Zselectannotations",
        function(tbl) require("zotcite.get").annotations(tbl.args, true) end,
        { nargs = "?", desc = "Zotcite: insert Zotero annotations" }
    )

    vim.api.nvim_create_user_command(
        "Zpdfnote",
        function(tbl) require("zotcite.get").PDFNote(tbl.args) end,
        { nargs = "?", desc = "Zotcite: insert PDF annotations" }
    )
    vim.api.nvim_create_user_command(
        "Zodt2md",
        function(tbl) require("zotcite").ODTtoMarkdown(tbl.args) end,
        { nargs = 1, desc = "Zotcite: convert ODT to Markdown" }
    )
    vim.api.nvim_create_user_command("Zconfig", require("zotcite.config").show, {})
    require("zotcite.get").collection_name(first_buf)
    return true
end

M.init = function()
    -- Disable for LSP popup windows
    if vim.o.buftype == "nofile" then return end

    -- Do this only once
    if did_global_init then
        set_buffer_key_type()
        require("zotcite.hl").citations()
        require("zotcite.lsp").start()
    else
        update_config()
        set_buffer_key_type()
        did_global_init = true
        if vim.v.vim_did_enter == 0 then
            vim.api.nvim_create_autocmd("VimEnter", {
                callback = function() vim.schedule(global_init) end,
            })
        else
            vim.schedule(global_init)
        end
    end

    local bnr = vim.api.nvim_get_current_buf()
    first_buf = bnr
    if M.has_buffer(bnr) then return end

    -- But repeat this for every buffer
    if not vim.tbl_contains(config.filetypes, vim.bo[bnr].filetype) then return end

    local create_map = function(m, p, s, c, d)
        local opts = { silent = true, noremap = true, expr = false, desc = d }
        if vim.fn.hasmapto(p, m) == 1 then
            vim.api.nvim_buf_set_keymap(bnr, m, p, c, opts)
        else
            vim.api.nvim_buf_set_keymap(bnr, m, s, c, opts)
        end
    end

    create_map(
        "i",
        "<Plug>ZCite",
        "<C-X><C-B>",
        "<Cmd>lua require('zotcite.get').citation()<CR>",
        "Zotcite: insert citation"
    )
    create_map(
        "n",
        "<Plug>ZOpenAttachment",
        "<Leader>zo",
        "<Cmd>lua require('zotcite.get').open_attachment()<CR>",
        "Zotcite: open attachment"
    )
    create_map(
        "n",
        "<Plug>ZViewDocument",
        "<Leader>zv",
        "<Cmd>lua require('zotcite.utils').view_document()<CR>",
        "Zotcite: view document"
    )
    create_map(
        "n",
        "<Plug>ZCitationInfo",
        "<Leader>zi",
        "<Cmd>lua require('zotcite.get').reference_data('ayt')<CR>",
        "Zotcite: show reference info (short)"
    )
    create_map(
        "n",
        "<Plug>ZCitationCompleteInfo",
        "<Leader>za",
        "<Cmd>lua require('zotcite.get').reference_data('raw')<CR>",
        "Zotcite: show reference info (complete)"
    )
    create_map(
        "n",
        "<Plug>ZExtractAbstract",
        "<leader>zb",
        "<Cmd>lua require('zotcite.get').abstract()<CR>",
        "Zotcite: Paste abstract note in current buffer"
    )
    if config.conceallevel >= 0 then vim.o.conceallevel = config.conceallevel end
    vim.api.nvim_create_autocmd(
        "InsertLeave",
        { buffer = bnr, callback = require("zotcite.hl").citations }
    )
    vim.api.nvim_create_autocmd(
        "BufWritePre",
        { buffer = bnr, callback = require("zotcite.bib").update }
    )
    vim.api.nvim_create_autocmd("BufWritePost", {
        buffer = bnr,
        callback = function(ev) require("zotcite.get").collection_name(ev.buf) end,
    })
end

M.get_config = function() return config end

M.inited = function() return did_global_init end

return M
