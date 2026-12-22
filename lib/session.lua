-- The last session: the script's settings, saved on the way out and read at the next start.
--
-- Only the script's own params. norns keeps the system's in the same paramset, and
-- params:write saves some of them too (reverb, compressor, softcut input levels): reading
-- those back would undo what was changed since, for every script.
--
--   session.track(add_params)   run add_params and remember which params it adds
--   session.owns(id)            is it one of them?
--   session.write(path)         save them, in a PSET's format
--   session.read(path)          set them silently (follow it with params:bang())

local Session = {}
local own = {}

function Session.track(add_params)
  local before = {}
  for id in pairs(params.lookup) do before[id] = true end
  add_params()
  own = {}
  for id in pairs(params.lookup) do
    if not before[id] then own[id] = true end
  end
end

function Session.owns(id) return own[id] == true end

function Session.write(path)
  local fd = io.open(path, 'w')
  if not fd then print('session: cannot write ' .. path); return end
  for _, p in ipairs(params.params) do
    if p.id and own[p.id] and p.save and p.t ~= params.tTRIGGER and p.t ~= params.tSEPARATOR
      and p.t ~= params.tGROUP then
      local v = p:get()
      if type(v) == 'number' or type(v) == 'string' then
        fd:write(string.format('"%s": %s\n', p.id, v))
      end
    end
  end
  fd:close()
end

-- a file from before this module also has system params in it: they're skipped, as are ids that
-- no longer exist
function Session.read(path)
  local fd = io.open(path, 'r')
  if not fd then return end
  for line in fd:lines() do
    local id, v = line:match('^"(.-)"%s*:%s*(.-)%s*$')
    if id and own[id] then
      if v == '-inf' then v = -math.huge elseif v == 'inf' then v = math.huge else v = tonumber(v) or v end
      pcall(params.set, params, id, v, true)
    end
  end
  fd:close()
end

return Session
