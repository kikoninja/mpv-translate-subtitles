-- MPV Translate Subtitles — option loading
-- Copyright (C) 2026 Kristijan Antovski
--
-- This program is free software: you can redistribute it and/or modify
-- it under the terms of the GNU General Public License as published by
-- the Free Software Foundation, either version 3 of the License, or
-- (at your option) any later version.
--
-- This program is distributed in the hope that it will be useful,
-- but WITHOUT ANY WARRANTY; without even the implied warranty of
-- MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
-- GNU General Public License for more details.
--
-- You should have received a copy of the GNU General Public License
-- along with this program. If not, see <https://www.gnu.org/licenses/>.

local msg = require 'mp.msg'
local options = require 'mp.options'

local SCRIPT_DIR = (mp.get_script_directory and mp.get_script_directory()) or ''

-- The default options live in a single file shipped alongside the script
-- module (mpv-translate-default.conf). A missing file means the script
-- package is broken, not that the user is missing a config: fail loudly.
local DEFAULTS_FILE = SCRIPT_DIR .. '/mpv-translate-default.conf'

-- Defaults come from mpv-translate-default.conf (the repo's single source of
-- truth), not from literals here. Numeric-ish keys are cast to numbers so
-- mp.options casts file values the same way.
local NUMERIC_KEYS = { prefetch_seconds = true, font_size = true, font_size_step = true }

local function load_defaults()
    local o = {}
    local f = io.open(DEFAULTS_FILE, 'r')
    if not f then
        mp.fatal('translate-subtitles: mpv-translate-default.conf not found next to the script ('
            .. DEFAULTS_FILE .. '). The script package is broken — reinstall the script.')
        return o
    end
    for line in f:lines() do
        line = line:match('^%s*(.-)%s*$')
        if line ~= '' and not line:match('^#') then
            local k, v = line:match('^([A-Za-z_][A-Za-z0-9_]*)=(.*)$')
            if k then
                if NUMERIC_KEYS[k] then
                    v = tonumber(v)
                end
                o[k] = v
            end
        end
    end
    f:close()
    return o
end

local function load_options()
    local o = load_defaults()
    options.read_options(o, 'translate-subtitles')

    local backend = string.lower(o.translation_backend or 'google')
    if backend ~= 'google' and backend ~= 'libretranslate' then
        msg.warn('translate-subtitles: unknown translation_backend "' .. tostring(o.translation_backend) .. '"; falling back to "google"')
        backend = 'google'
    end

    local backend_name = (backend == 'libretranslate' and 'LibreTranslate') or 'Google Translate'

    -- A missing or placeholder API key means "anonymous": skip sending api_key
    -- rather than fail with an invalid key.
    if backend == 'libretranslate' then
        local key = o.libretranslate_api_key
        if key == nil then
            o.libretranslate_api_key = ''
        elseif key == 'replace-with-your-api-key' then
            msg.warn('translate-subtitles: placeholder libretranslate_api_key in config ignored; set a real key or leave it empty for anonymous use')
            o.libretranslate_api_key = ''
        end
    end

    return { o = o, backend = backend, backend_name = backend_name }
end

return { load_options = load_options }
