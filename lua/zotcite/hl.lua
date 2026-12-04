local config = require("zotcite.config").get_config()
local const = require("zotcite.const")

local M = {}

--- Highlight citation key and add virtual text
---@param ns integer Namespace id
---@param i integer Line
---@param s integer Column
---@param e integer End column
---@param a string
---@param f boolean Ignore the first character
local vt_citation = function(ns, i, s, e, c, a, f)
    if not a then return end
    local set_m = vim.api.nvim_buf_set_extmark
    local kt = require("zotcite.config").get_key_type(vim.api.nvim_get_current_buf())
    if kt == "zotero" then
        a = a:gsub("%-", "_")
        set_m(0, ns, i - 1, s - 1, { end_col = e, hl_group = "Ignore", conceal = "" })
        set_m(
            0,
            ns,
            i - 1,
            c,
            { virt_text = { { a, "Identifier" } }, virt_text_pos = "inline" }
        )
    else
        if f then
            set_m(0, ns, i - 1, s - 1, { end_col = s, hl_group = "Ignore", conceal = "" })
            set_m(0, ns, i - 1, s, { end_col = e, hl_group = "Identifier" })
        else
            set_m(0, ns, i - 1, s - 1, { end_col = e, hl_group = "Identifier" })
        end
    end
end

local vt_citations_bib = function(lines, ns)
    local set_m = vim.api.nvim_buf_set_extmark
    for k, v in pairs(lines) do
        if v:find("^@%S*{.*,%s*$") then
            local key = v:match("^@%S*{(.*),%s*$")
            local s, e = lines[k]:find(key, 1, true)
            if s and e then
                if require("zotcite.zotero").get_ref_data(key) then
                    set_m(0, ns, k - 1, s - 1, { end_col = e, hl_group = "Identifier" })
                else
                    set_m(0, ns, k - 1, s - 1, { end_col = e, hl_group = "WarningMsg" })
                end
            end
        end
    end
end

local vt_citations_md = function(ac, ns, lines)
    local kt = require("zotcite.config").get_key_type(vim.api.nvim_get_current_buf())
    local kp = kt == "zotero" and "@" .. const.zotkey or "@" .. const.key_chars .. "+"
    local a = ""
    for k, v in pairs(lines) do
        local i = 1
        local imax = #v
        while i < imax do
            local s, e = v:find(kp, i)
            if not s or not e then break end
            a = ac[v:sub(s + 1, e)]
            vt_citation(ns, k, s, e, s, a, true)
            i = e + 1
        end
    end
end

local vt_citations_typ = function(ac, ns, lines)
    local kt = require("zotcite.config").get_key_type(vim.api.nvim_get_current_buf())
    local kp1 = "#cite%("
    local kp2 = kt == "zotero" and const.zotkey or const.key_chars .. "+"
    local a = ""
    for k, v in pairs(lines) do
        local i = 1
        local imax = #v
        while i < imax do
            local s, e = v:find(kp1, i)
            if not s or not e then break end
            local j = e
            local l = v:find("%)", j)
            if not l then l = 1000 end
            while j < l do
                local s2, e2 = v:find(kp2, j)
                if not s2 or not e2 then break end
                a = ac[v:sub(s2, e2)]
                vt_citation(ns, k, s2, e2, e2, a, false)
                j = e2 + 1
            end
            i = e + 1
        end
    end
end

local vt_citations_tex = function(ac, ns, lines)
    local kt = require("zotcite.config").get_key_type(vim.api.nvim_get_current_buf())
    local kp1 = "\\%w*cit.-{"
    local kp2 = kt == "zotero" and const.zotkey or const.key_chars .. "+"
    local a = ""
    for k, v in pairs(lines) do
        local i = 1
        local imax = #v
        while i < imax do
            local s, e = v:find(kp1, i)
            if not s or not e then break end
            local j = e
            local l = v:find("%}", j)
            if not l then l = 1000 end
            while j < l do
                local s2, e2 = v:find(kp2, j)
                if not s2 or not e2 then break end
                a = ac[v:sub(s2, e2)]
                vt_citation(ns, k, s2, e2, e2, a, false)
                j = e2 + 1
            end
            i = e + 1
        end
    end
end

M.citations = function()
    if not config.hl_cite_key then return end

    local ac = require("zotcite.zotero").get_all_citations()
    local ns = vim.api.nvim_create_namespace("ZCitation")
    vim.api.nvim_buf_clear_namespace(0, ns, 0, -1)
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, true)
    if not vim.tbl_contains({ "tex", "rnoweb", "bib" }, vim.bo.filetype) then
        vt_citations_md(ac, ns, lines)
    end
    if vim.bo.filetype == "typst" then
        vt_citations_typ(ac, ns, lines)
    elseif vim.bo.filetype == "tex" or vim.bo.filetype == "rnoweb" then
        vt_citations_tex(ac, ns, lines)
    elseif vim.bo.filetype == "bib" then
        vt_citations_bib(lines, ns)
    end
end

return M
