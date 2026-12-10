local state = {}
local notifications = {}
local writes = {}
local creates = {}
local emitted = {}
local input_value = "out.bin"
local input_event = 1
local input_opts
local confirm_answer = true
local which_answer = 1
local which_opts
local files = {}
local dirs = {}

local clipboard = {
	content = nil,
	types_text = nil,
	data = {},
	copied = nil,
	copied_mime = nil,
}

local Url = {}
Url.__index = Url

function Url.new(path)
	local self = setmetatable({ path = path, spec = { is_virtual = false } }, Url)
	self.has_root = path:sub(1, 1) == "/" or path:match("^%a+://") ~= nil
	local parent = path:match("^(.*)/[^/]+$")
	if parent and parent ~= "" then
		self.parent = Url.new(parent)
	end
	return self
end

function Url:__tostring()
	return self.path
end

function Url:join(other)
	local base = self.path:gsub("/+$", "")
	local child = tostring(other):gsub("^/+", "")
	return Url.new(base .. "/" .. child)
end

_G.Url = function(path)
	return Url.new(path)
end

local function chainable()
	local obj = {}
	return setmetatable(obj, {
		__index = function()
			return function()
				return obj
			end
		end,
	})
end

ui = {
	Line = function()
		return chainable()
	end,
	Span = function()
		return chainable()
	end,
	Text = function()
		return chainable()
	end,
	Style = function()
		return chainable()
	end,
	Align = { LEFT = 1 },
	Wrap = { YES = 1 },
}
th = { confirm = {} }

ya = {
	sync = function(fn)
		return function(...)
			return fn(state, ...)
		end
	end,
	notify = function(opts)
		notifications[#notifications + 1] = opts
	end,
	input = function(opts)
		input_opts = opts
		return input_value, input_event
	end,
	confirm = function()
		return confirm_answer
	end,
	emit = function(...)
		emitted[#emitted + 1] = { ... }
	end,
	which = function(opts)
		which_opts = opts
		return which_answer
	end,
	clipboard = function(data)
		if data ~= nil then
			clipboard.content = data
			clipboard.copied = data
			return nil
		end
		return clipboard.content
	end,
}

cx = {
	active = {
		id = { value = 1 },
		current = {
			cwd = Url.new("/tmp/clip"),
			selected = nil,
			hovered = nil,
		},
	},
}

fs = {
	cha = function(url)
		local path = tostring(url)
		if dirs[path] then
			return { is_dir = true }
		end
		if files[path] then
			return { is_dir = false }
		end
		return nil
	end,
	create = function(_, url)
		creates[#creates + 1] = tostring(url)
		return true
	end,
	write = function(url, data)
		writes[tostring(url)] = data
		return true
	end,
	access = function()
		return {
			read = function(self)
				return self
			end,
			open = function(_, url)
				local data = files[tostring(url)]
				if not data then
					return nil, "not found"
				end
				local pos = 1
				return {
					read = function(_, len)
						if pos > #data then
							return ""
						end
						local chunk = data:sub(pos, pos + len - 1)
						pos = pos + #chunk
						return chunk
					end,
					shutdown = function()
						return true
					end,
				}
			end,
		}
	end,
}

local Command = {}
Command.__index = Command
Command.PIPED = "piped"

function Command.new(name)
	return setmetatable({ name = name, args = {} }, Command)
end

function Command:arg(value)
	if type(value) == "table" then
		for _, item in ipairs(value) do
			self.args[#self.args + 1] = item
		end
	else
		self.args[#self.args + 1] = value
	end
	return self
end

function Command:stdin()
	return self
end

function Command:stdout()
	return self
end

function Command:stderr()
	return self
end

function Command:output()
	if self.name == "wl-paste" then
		if self.args[1] == "--list-types" then
			return {
				status = { success = clipboard.types_text ~= nil },
				stdout = clipboard.types_text or "",
				stderr = "",
			}
		end
		local mime
		for i, value in ipairs(self.args) do
			if value == "--type" then
				mime = self.args[i + 1]
			end
		end
		local data = mime and clipboard.data[mime]
		if data then
			return { status = { success = true }, stdout = data, stderr = "" }
		end
		return { status = { success = false }, stdout = "", stderr = "missing type" }
	end
	return { status = { success = false }, stdout = "", stderr = "unknown command" }
end

function Command:spawn()
	if self.name ~= "wl-copy" then
		return nil
	end
	local mime
	for i, value in ipairs(self.args) do
		if value == "--type" then
			mime = self.args[i + 1]
		end
	end
	return {
		write_all = function(_, data)
			clipboard.copied = data
			clipboard.copied_mime = mime
			return true
		end,
		flush = function()
			return true
		end,
		wait = function()
			return { success = true }
		end,
		start_kill = function()
			return true
		end,
	}
end

_G.Command = Command
setmetatable(Command, {
	__call = function(_, name)
		return Command.new(name)
	end,
})

local function make_selected(list)
	local obj = { _files = list }
	return setmetatable(obj, {
		__len = function(self)
			return #self._files
		end,
		__pairs = function(self)
			local i = 0
			return function()
				i = i + 1
				local file = self._files[i]
				if file then
					return i, file
				end
			end
		end,
	})
end

local function make_file(path, data, mime)
	return {
		url = Url.new(path),
		name = path:match("([^/]+)$"),
		cha = { is_dir = false },
		mime = function()
			return mime
		end,
	}
end

local function reset()
	notifications = {}
	writes = {}
	creates = {}
	emitted = {}
	input_value = "out.bin"
	input_event = 1
	input_opts = nil
	confirm_answer = true
	which_answer = 1
	which_opts = nil
	files = {}
	dirs = {}
	clipboard = {
		content = nil,
		types_text = nil,
		data = {},
		copied = nil,
		copied_mime = nil,
	}
	cx.active.selected = make_selected({})
	cx.active.current.hovered = nil
end

local function assert_eq(actual, expected, message)
	if actual ~= expected then
		error(string.format("%s: expected %s, got %s", message, tostring(expected), tostring(actual)))
	end
end

local ROOT = debug.getinfo(1, "S").source:match("^@(.*/)") .. ".."
local M = dofile(ROOT .. "/main.lua")
M:setup({})

reset()
clipboard.types_text = "TIMESTAMP\ntext/plain\ntext/plain;charset=utf-8\nTEXT\n"
clipboard.data["text/plain"] = "hello"
clipboard.data["text/plain;charset=utf-8"] = "hello"
input_value = "note.txt"
M:entry({ args = {} })
assert_eq(writes["/tmp/clip/note.txt"], "hello", "text save")
assert_eq(input_opts.value, "clipboard.txt", "text default name")

reset()
clipboard.types_text = "image/gif\nimage/png\ntext/html\ntext/plain\n"
clipboard.data["image/gif"] = "GIFDATA"
clipboard.data["image/png"] = "PNGDATA"
clipboard.data["text/html"] = "<b>x</b>"
clipboard.data["text/plain"] = "x"
input_value = "out.gif"
M:entry({ args = {} })
assert_eq(writes["/tmp/clip/out.gif"], "GIFDATA", "gif save")
assert_eq(input_opts.value, "clipboard.gif", "gif default name")

reset()
clipboard.types_text = "image/gif\nimage/png\ntext/plain\n"
clipboard.data["image/gif"] = "GIFDATA"
clipboard.data["image/png"] = "PNGDATA"
clipboard.data["text/plain"] = "x"
input_value = "out.png"
which_answer = 2
M:entry({ args = { select_mime = true } })
assert_eq(writes["/tmp/clip/out.png"], "PNGDATA", "selected mime save")
assert_eq(which_opts.cands[2].desc, "image/png", "mime candidates")

reset()
files["/tmp/clip/out.txt"] = "old"
clipboard.types_text = "text/plain\n"
clipboard.data["text/plain"] = "new"
input_value = "out.txt"
confirm_answer = false
M:entry({ args = {} })
assert_eq(writes["/tmp/clip/out.txt"], nil, "overwrite cancel")
confirm_answer = true
M:entry({ args = {} })
assert_eq(writes["/tmp/clip/out.txt"], "new", "overwrite confirm")

reset()
local gif = "GIF89aDATA"
files["/tmp/clip/anim.gif"] = gif
cx.active.current.hovered = make_file("/tmp/clip/anim.gif", gif, "image/gif")
M:entry({ args = { "copy-file-content" } })
assert_eq(clipboard.copied, gif, "copy hovered")
assert_eq(clipboard.copied_mime, "image/gif", "copy hovered mime")

reset()
local text = "hello"
files["/tmp/clip/a.txt"] = text
cx.active.current.hovered = make_file("/tmp/clip/a.txt", text, "text/plain")
M:entry({ args = { "copy-file-content" } })
assert_eq(clipboard.copied, text, "copy text")
assert_eq(clipboard.copied_mime, "text/plain;charset=utf-8", "copy text mime")

reset()
local selected_file = make_file("/tmp/clip/selected.txt", "selected", "text/plain")
files["/tmp/clip/selected.txt"] = "selected"
files["/tmp/clip/hovered.txt"] = "hovered"
cx.active.selected = make_selected({ selected_file })
cx.active.current.hovered = make_file("/tmp/clip/hovered.txt", "hovered", "text/plain")
M:entry({ args = { "copy-file-content" } })
assert_eq(clipboard.copied, "selected", "copy selected")

reset()
cx.active.selected = make_selected({
	make_file("/tmp/clip/a.txt", "a", "text/plain"),
	make_file("/tmp/clip/b.txt", "b", "text/plain"),
})
M:entry({ args = { "copy-file-content" } })
assert_eq(clipboard.copied, nil, "multiple selected rejected")

reset()
clipboard.types_text = "text/plain\n"
clipboard.data["text/plain"] = "hello"
input_value = "note.txt"
M:entry({ args = { no_hover = true } })
assert_eq(#emitted, 0, "no hover")

reset()
M:setup({ mime_priority = { "text/plain" } })
clipboard.types_text = "image/png\ntext/plain\n"
clipboard.data["image/png"] = "PNGDATA"
clipboard.data["text/plain"] = "hello"
input_value = "out.txt"
M:entry({ args = {} })
assert_eq(writes["/tmp/clip/out.txt"], "hello", "custom mime priority")
assert_eq(input_opts.value, "clipboard.txt", "custom mime default name")
M:setup({})

reset()
dirs["/tmp/clip/dir"] = true
clipboard.types_text = "text/plain\n"
clipboard.data["text/plain"] = "hello"
input_value = "dir"
M:entry({ args = {} })
assert_eq(writes["/tmp/clip/dir"], nil, "directory target")
assert_eq(#notifications > 0, true, "directory warning")

print("all plugin tests passed")
