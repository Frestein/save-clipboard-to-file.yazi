-- save-clipboard-to-file.yazi
-- Copyright (c) 2026 Frestein
-- SPDX-License-Identifier: GPL-3.0-or-later

--- @since 26.9.1

local M = {}
local PackageName = "save-clipboard-to-file"

local DEFAULT_MIME_PRIORITY = {
	"image/avif",
	"image/gif",
	"image/heic",
	"image/heif",
	"image/webp",
	"image/svg+xml",
	"image/png",
	"image/jpeg",
	"image/bmp",
	"image/tiff",
	"application/pdf",
	"text/plain",
	"text/html",
}

local MIME_EXTENSIONS = {
	["application/json"] = ".json",
	["application/pdf"] = ".pdf",
	["application/xml"] = ".xml",
	["image/avif"] = ".avif",
	["image/bmp"] = ".bmp",
	["image/gif"] = ".gif",
	["image/heic"] = ".heic",
	["image/heif"] = ".heif",
	["image/jpeg"] = ".jpg",
	["image/png"] = ".png",
	["image/svg+xml"] = ".svg",
	["image/tiff"] = ".tiff",
	["image/webp"] = ".webp",
	["text/csv"] = ".csv",
	["text/html"] = ".html",
	["text/markdown"] = ".md",
	["text/plain"] = ".txt",
}

local STATE = {
	HIDE_NOTIFY = "hide_notify",
	INPUT_POSITION = "input_position",
	MIME_PRIORITY = "mime_priority",
	OVERWRITE_CONFIRM_POSITION = "overwrite_confirm_position",
	SELECT_MIME = "select_mime",
}

local set_state = ya.sync(function(state, key, value)
	state[key] = value
end)

local get_state = ya.sync(function(state, key)
	return state[key]
end)

local function notify(level, s, ...)
	if get_state(STATE.HIDE_NOTIFY) then
		return
	end
	ya.notify({
		title = PackageName,
		content = string.format(s, ...),
		timeout = 3,
		level = level,
	})
end

local function warn(s, ...)
	notify("warn", s, ...)
end

local function info(s, ...)
	notify("info", s, ...)
end

local get_cwd = ya.sync(function()
	return cx.active.current.cwd
end)

local get_current_tab_id = ya.sync(function()
	return tostring(cx.active.id.value)
end)

local function mime_base(mime)
	return mime:match("^([^;]+)") or mime
end

local function mime_extension(mime)
	local base = mime_base(mime)
	if MIME_EXTENSIONS[base] then
		return MIME_EXTENSIONS[base]
	end

	local subtype = base:match("^image/(.+)$")
	if subtype then
		return "." .. subtype:gsub("%+xml$", "")
	end
end

local function expand_home(path)
	if path == "~" then
		return os.getenv("HOME") or path
	end
	if path:sub(1, 2) == "~/" then
		local home = os.getenv("HOME")
		if home then
			return home .. path:sub(2)
		end
	end
	return path
end

local function resolve_path(cwd, file_name)
	file_name = expand_home(file_name)
	local url = Url(file_name)
	if url.has_root then
		return url
	end
	return Url(tostring(cwd)):join(file_name)
end

local function input_file_name(default_name)
	local pos = get_state(STATE.INPUT_POSITION) or { "center", w = 70 }
	local value, event = ya.input({
		title = "Save clipboard to:",
		value = default_name or "",
		pos = pos,
	})
	if event ~= 1 then
		return
	end
	if not value or value == "" then
		warn("File name can't be empty!")
		return
	end
	if value:match("/$") then
		warn("File name can't end with '/'")
		return
	end
	return value
end

local function get_clipboard_types()
	local output = Command("wl-paste"):arg("--list-types"):output()
	if not output or not output.status.success then
		return nil
	end

	local types, seen = {}, {}
	for line in output.stdout:gmatch("[^\r\n]+") do
		if line:find("/", 1, true) and not seen[line] then
			seen[line] = true
			types[#types + 1] = line
		end
	end
	if #types == 0 then
		return nil
	end
	return types
end

local function select_mime(types, force_prompt)
	if not types or #types == 0 then
		return nil
	end

	local priority = get_state(STATE.MIME_PRIORITY) or DEFAULT_MIME_PRIORITY
	local preferred
	for _, candidate in ipairs(priority) do
		for _, mime in ipairs(types) do
			if mime_base(mime) == candidate then
				preferred = mime
				break
			end
		end
		if preferred then
			break
		end
	end
	preferred = preferred or types[1]

	if not (force_prompt or get_state(STATE.SELECT_MIME)) then
		return preferred
	end

	local keys = "abcdefghijklmnopqrstuvwxyz"
	local cands = {}
	for i, mime in ipairs(types) do
		cands[i] = { on = i <= #keys and keys:sub(i, i) or tostring(i), desc = mime }
	end
	local idx = ya.which({ cands = cands })
	if not idx then
		return nil
	end
	return types[idx]
end

local function read_clipboard(mime)
	if mime then
		local output = Command("wl-paste"):arg({ "--no-newline", "--type", mime }):output()
		if output and output.status.success and output.stdout ~= "" then
			return output.stdout, mime
		end
	end

	local content = ya.clipboard()
	if content and content ~= "" then
		return content, nil
	end
end

local function confirm_overwrite(file_path)
	local pos = get_state(STATE.OVERWRITE_CONFIRM_POSITION) or { "center", w = 70, h = 10 }
	return ya.confirm({
		title = "Overwrite file?",
		body = ui.Text({
			ui.Line(""),
			ui.Line("The destination file already exists."):style(ui.Style():fg("yellow")),
			ui.Line(""),
			ui.Line({ ui.Span(" "), ui.Span(tostring(file_path)):style(th.confirm.list or ui.Style():fg("blue")) })
				:align(ui.Align.LEFT),
		})
			:align(ui.Align.LEFT)
			:wrap(ui.Wrap.YES),
		pos = pos,
	})
end

local function save_clipboard_to_file(job)
	local no_hover = job.args.no_hover or false
	local types = get_clipboard_types()
	local want_prompt = job.args.select_mime or get_state(STATE.SELECT_MIME)
	local mime = select_mime(types, want_prompt)
	if types and want_prompt and not mime then
		return
	end

	local content, used_mime = read_clipboard(mime)
	if not content then
		warn("Clipboard is empty!")
		return
	end

	local extension = used_mime and mime_extension(used_mime) or nil
	local default_name = extension and ("clipboard" .. extension) or nil
	local file_name = input_file_name(default_name)
	if not file_name then
		return
	end

	local file_path = resolve_path(get_cwd(), file_name)
	local cha = fs.cha(file_path)
	if cha and cha.is_dir then
		warn("Target is a directory: %s", tostring(file_path))
		return
	end
	if cha and not confirm_overwrite(file_path) then
		return
	end

	if file_path.parent then
		local ok, err = fs.create("dir_all", file_path.parent)
		if not ok then
			warn("Failed to create directory for %s: %s", tostring(file_path), tostring(err))
			return
		end
	end

	local ok, err = fs.write(file_path, content)
	if not ok then
		warn("Failed to write %s: %s", tostring(file_path), tostring(err))
		return
	end

	if not no_hover then
		ya.emit("reveal", { tostring(file_path), tab = get_current_tab_id(), no_dummy = true, raw = true })
	end
	info("Saved clipboard to %s", tostring(file_path))
end

local get_target_file = ya.sync(function()
	local selected = cx.active.selected
	local count = #selected
	if count > 1 then
		return { error = "Select exactly one file" }
	end

	local file
	if count == 1 then
		for _, f in pairs(selected) do
			file = f
			break
		end
	end
	file = file or cx.active.current.hovered
	if not file then
		return { error = "No file hovered" }
	end

	return {
		url = tostring(file.url),
		name = file.name,
		is_dir = file.cha and file.cha.is_dir or false,
		mime = file:mime(),
	}
end)

local function read_file(url)
	local fd, err = fs.access():read(true):open(Url(url))
	if not fd then
		return nil, err
	end

	local chunks = {}
	while true do
		local chunk = fd:read(64 * 1024)
		if not chunk or chunk == "" then
			break
		end
		chunks[#chunks + 1] = chunk
	end
	return table.concat(chunks)
end

local function copy_to_clipboard(data, mime)
	if mime then
		local child = Command("wl-copy"):arg({ "--type", mime }):stdin(Command.PIPED):spawn()
		if child then
			local ok = child:write_all(data)
			if ok then
				ok = child:flush()
			end
			if ok then
				local status = child:wait()
				if status and status.success then
					return true
				end
			else
				child:start_kill()
			end
		end
	end

	ya.clipboard(data)
	return true
end

local function copy_file_content()
	local target = get_target_file()
	if target.error then
		warn("%s", target.error)
		return
	end
	if target.is_dir then
		warn("Not a regular file: %s", target.name)
		return
	end

	local data, read_err = read_file(target.url)
	if not data then
		warn("Failed to read %s: %s", target.name, tostring(read_err))
		return
	end

	local mime = target.mime
	if mime and mime:match("^text/") and not mime:find("charset=", 1, true) then
		mime = mime .. ";charset=utf-8"
	end

	copy_to_clipboard(data, mime)
	info("Copied %s to clipboard%s", target.name, mime and (" as " .. mime) or "")
end

function M:setup(opts)
	opts = opts or {}
	set_state(STATE.HIDE_NOTIFY, opts.hide_notify == true)
	set_state(
		STATE.INPUT_POSITION,
		type(opts.input_position) == "table" and opts.input_position or { "center", w = 70 }
	)
	set_state(
		STATE.OVERWRITE_CONFIRM_POSITION,
		type(opts.overwrite_confirm_position) == "table" and opts.overwrite_confirm_position
			or { "center", w = 70, h = 10 }
	)
	set_state(STATE.MIME_PRIORITY, type(opts.mime_priority) == "table" and opts.mime_priority or DEFAULT_MIME_PRIORITY)
	set_state(STATE.SELECT_MIME, opts.select_mime == true)
end

function M:entry(job)
	local command = job.args[1]
	if command == nil or command == "save" then
		save_clipboard_to_file(job)
	elseif command == "copy-file-content" or command == "copy" then
		copy_file_content()
	else
		warn("Unknown command: %s", tostring(command))
	end
end

return M
