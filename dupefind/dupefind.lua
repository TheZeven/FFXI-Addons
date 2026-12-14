--[[
Copyright © Lili, 2019
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

    * Redistributions of source code must retain the above copyright
      notice, this list of conditions and the following disclaimer.
    * Redistributions in binary form must reproduce the above copyright
      notice, this list of conditions and the following disclaimer in the
      documentation and/or other materials provided with the distribution.
    * Neither the name of dumperino nor the
      names of its contributors may be used to endorse or promote products
      derived from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL <your name> BE LIABLE FOR ANY
DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
]]

--[[ --------------------------------------------------------------------------
----------------------------------- README ------------------------------------
-------------------------------------------------------------------------------
dupefind: finds items you could merge to free up inventory slots, on the current
character or across all your characters.

usage:
//dupefind flag1 flag2 ... flagN        (shorthands: //dupe, //df)

By default it lists stackable items that are not Rare, on the current character
only, and only when merging them would actually free a slot. This includes
partial stacks split inside the same bag (e.g. 5 + 7 in the Mog Safe).

flags:
- findall: also search your other characters (needs the findAll addon, run at
           least once on each character; their data is as of that last save)
- ex:      across characters, include Ex items that can be sent via POL, for
           characters in the same POL group (see "group" below).
           Ex items on the current character are always included: you can
           move those between your own bags.
- rare:    include Rare items
- nostack: also list items that don't stack (gear etc.) that you own more than
           one of. These never "free" a slot by merging; you decide.
- slips:   also list items stored on a Porter Moogle slip that you also have a
           copy of somewhere else (the loose copy can go)
- all:     list every item found in more than one place, even when merging
           wouldn't free a slot (e.g. two full stacks)
- file:    also write the report to dupefind/data/<character>.txt

other commands:
//dupe move                     gather partial stacks of the same item into your
                                inventory and merge them (current character).
                                Full stacks stay where they are. Safe, Safe 2,
                                Storage and Locker are only used in your Mog
                                House (add "nomad" when at a Nomad Moogle).
//dupe move preview             show what would move, without moving anything
//dupe stop                     stop a move in progress
//dupe group                    show POL groups
//dupe group <n> Name1 Name2... set POL group n (characters on one POL account)
//dupe group clear <n>          remove POL group n
//dupe help

example:
//dupe findall          - stackables you can merge, across every character
//dupe nostack slips    - also gear you have twice, and loose copies of slip items

Changelog

2.0.0 - Fork rewrite (Taink):
        - "ex" now only includes Ex items that can be POL-sent between
          characters in the same POL group (it used to include all Ex items).
        - Finds split stacks inside one bag, and only lists items where merging
          frees a slot (use "all" for the old behaviour). Shows slots freed.
        - Rare items are no longer listed as duplicates across characters
          unless "rare" is given.
        - POL groups match whole character names (no more partial matches).
        - New flags: slips, all, file. Sorted, one line per item.
        - New: //dupe move gathers partial stacks into the inventory and merges them.
        - No crash while zoning/logged out or when a bag isn't loaded.
        - Cleanup: removed unused nofilter/lang, globals made local.
1.0.2 - Added more ignore options.
1.0.1 - Bug fixes.
1.0.0 - Added POL groupings, fixed finding of EX items.
0.5.3 - Added wardrobes 5-8 (how come nobody complained all this time?)
0.5.2 - Minor fix.
0.5.1 - Cleanup and better help text.
0.4 - Some more cleanup.
0.3 - First release. Many thanks to Arcon for the feedback about the code.
0.2 - Cleanup. Multiple character search, toggles for stackable, rare, ex, CanSendPol.
0.1 - Initial version. Single character search and stackable toggle.

Thanks to Zohno, this addon contains code taken from his addon findAll
Thanks to Arcon, he took the time to read my original iterations and letting me know all the dumb crap I was doing
]]

_addon.name = 'dupefind'
_addon.author = 'Lili'
_addon.version = '2.0.0'
_addon.commands = {'dupefind', 'dupe', 'df'}

require('tables')
require('strings')
local config = require('config')
local res = require('resources')
local slips_ok, slips = pcall(require, 'slips')

local defaults = {
    ignore_items = {'linkshell', 'linkpearl'},
    ignore_across = {'remedy', 'echo drops', 'holy water', 'eye drops', 'prism powder', 'silent oil'},
    ignore_players = {''},
    accounts = {},
}

local settings = config.load(defaults)

local BAGS = {'inventory', 'safe', 'safe2', 'storage', 'locker', 'satchel', 'sack', 'case',
    'wardrobe', 'wardrobe2', 'wardrobe3', 'wardrobe4', 'wardrobe5', 'wardrobe6', 'wardrobe7', 'wardrobe8'}
local BAG_SET = {}
for _, b in ipairs(BAGS) do BAG_SET[b] = true end

local BAG_LABEL = {inventory = 'Inventory', safe = 'Safe', safe2 = 'Safe 2', storage = 'Storage', locker = 'Locker',
    satchel = 'Satchel', sack = 'Sack', case = 'Case', wardrobe = 'Wardrobe'}

local function bag_label(bag)
    if BAG_LABEL[bag] then return BAG_LABEL[bag] end
    local n = bag:match('^wardrobe(%d)$')
    if n then return 'Wardrobe ' .. n end
    local s = bag:match('^slip (%d+)$')
    if s then return 'Slip ' .. tonumber(s) end
    return bag
end

local function say(text, color)
    windower.add_to_chat(color or 207, text)
end

-------------------------------------------------------------------------------
-- Settings helpers
-------------------------------------------------------------------------------
-- config may hand back a list or a comma-separated string.
local function as_list(v)
    if type(v) == 'string' then return v:split(',') end
    return v or {}
end

local function lower_set(v)
    local s = {}
    for _, name in pairs(as_list(v)) do
        if type(name) == 'string' then
            name = name:trim():lower()
            if name ~= '' then s[name] = true end
        end
    end
    return s
end

local function item_names(item)
    return {item.en, item.enl, item.ja, item.jal}
end

-- Item ids whose name (short or long, any language) is in the set.
local function ids_named(names)
    local ids = {}
    if next(names) == nil then return ids end
    for id, item in pairs(res.items) do
        for _, n in ipairs(item_names(item)) do
            if n and names[n:lower()] then
                ids[id] = true
                break
            end
        end
    end
    return ids
end

-- POL groups: lists of lowercase character names. Keys are whatever was saved.
local function pol_groups()
    local groups = {}
    for key, names in pairs(settings.accounts or {}) do
        groups[#groups + 1] = {key = key, names = lower_set(names)}
    end
    return groups
end

local function same_pol_account(a, b)
    a, b = a:lower(), b:lower()
    for _, g in ipairs(pol_groups()) do
        if g.names[a] and g.names[b] then return true end
    end
    return false
end

-------------------------------------------------------------------------------
-- Item flags
-------------------------------------------------------------------------------
local function has_flag(item, flag)
    local flags = item.flags
    if not flags then return false end
    if flags[flag] == true then return true end -- set form
    for _, f in pairs(flags) do
        if f == flag then return true end
    end
    return false
end

local function is_rare(item) return has_flag(item, 'Rare') end
local function is_ex(item) return has_flag(item, 'Exclusive') or has_flag(item, 'No PC Trade') end
local function can_send_pol(item) return has_flag(item, 'Can Send POL') end
local function stack_size(item) return item.stack or 1 end

-------------------------------------------------------------------------------
-- Gathering
-------------------------------------------------------------------------------
-- found[id] = {locs = {{char=, bag=, count=, stacks={counts...} or nil, slip=bool}}}
local function add(found, id, loc)
    local e = found[id]
    if not e then
        e = {locs = {}}
        found[id] = e
    end
    e.locs[#e.locs + 1] = loc
end

-- Current character, live: real stack sizes, including split stacks in one bag.
local function gather_live(found, me, opts)
    local items = windower.ffxi.get_items()
    if not items then return false end
    for _, bag in ipairs(BAGS) do
        local b = items[bag]
        if b and b.max and b.max > 0 then
            local per_id = {}
            for i = 1, b.max do
                local it = b[i]
                if it and it.id and it.id ~= 0 and it.count and it.count > 0 then
                    local p = per_id[it.id]
                    if not p then
                        p = {char = me, bag = bag, count = 0, stacks = {}}
                        per_id[it.id] = p
                    end
                    p.count = p.count + it.count
                    p.stacks[#p.stacks + 1] = it.count
                end
            end
            for id, loc in pairs(per_id) do add(found, id, loc) end
        end
    end
    if opts.slips and slips_ok then
        local ok, stored = pcall(slips.get_player_items)
        if ok and stored then
            for slip_id, list in pairs(stored) do
                local n = slips.get_slip_number_by_id(slip_id)
                local bag = ('slip %02d'):format(n or 0)
                for _, id in ipairs(list) do
                    add(found, id, {char = me, bag = bag, count = 1, slip = true})
                end
            end
        end
    end
    return true
end

-- Other characters, from findAll's saved data: one total per bag (no stack detail).
local function gather_findall(found, me, opts, ignore_players)
    local dir = windower.addon_path .. '../findAll/data/'
    local files = windower.get_dir(dir)
    if not files then
        say('dupefind: findAll data not found (install findAll and run it on each character).', 123)
        return
    end
    for _, f in pairs(files) do
        local name = f:match('^(.+)%.lua$')
        if name and name:lower() ~= me:lower() and not ignore_players[name:lower()] then
            local ok, data = pcall(dofile, dir .. f)
            if ok and type(data) == 'table' then
                for bag, list in pairs(data) do
                    local is_slip = type(bag) == 'string' and bag:match('^slip %d+$') ~= nil
                    if type(list) == 'table' and (BAG_SET[bag] or (is_slip and opts.slips)) then
                        for sid, count in pairs(list) do
                            local id = tonumber(sid)
                            if id and type(count) == 'number' and count > 0 then
                                add(found, id, {char = name, bag = bag, count = count, slip = is_slip})
                            end
                        end
                    end
                end
            else
                say(('dupefind: could not read findAll data for %s.'):format(name), 123)
            end
        end
    end
end

-------------------------------------------------------------------------------
-- Filtering and slot math
-------------------------------------------------------------------------------
-- May this location count, given who holds it?
local function location_allowed(item, id, loc, me, opts, ignore_across_ids)
    if loc.char == me then return true end
    if ignore_across_ids[id] then return false end
    if is_ex(item) then
        return opts.ex and can_send_pol(item) and same_pol_account(me, loc.char)
    end
    return true
end

local function stacks_used(loc, size)
    if loc.slip then return 0 end
    if loc.stacks then return #loc.stacks end
    return math.ceil(loc.count / size) -- other characters: best case
end

-- Returns a report entry, or nil if this item shouldn't be listed.
local function evaluate(id, entry, me, opts, ignore_ids, ignore_across_ids)
    local item = res.items[id]
    if not item or ignore_ids[id] then return nil end
    if is_rare(item) and not opts.rare then return nil end
    local size = stack_size(item)

    local locs = {}
    for _, loc in ipairs(entry.locs) do
        if location_allowed(item, id, loc, me, opts, ignore_across_ids) then locs[#locs + 1] = loc end
    end
    if #locs == 0 then return nil end

    local total, used, has_slip = 0, 0, false
    for _, loc in ipairs(locs) do
        if loc.slip then has_slip = true else total = total + loc.count end
        used = used + stacks_used(loc, size)
    end

    local result = {id = id, item = item, locs = locs, size = size, total = total}

    if size > 1 then
        local needed = math.ceil(total / size)
        result.freed = used - needed
        if result.freed > 0 then return result end
        if opts.all and (#locs > 1 or used > 1) then return result end
        return nil
    end

    -- Doesn't stack: copies are the count of items, slips included.
    local copies = 0
    for _, loc in ipairs(locs) do copies = copies + loc.count end
    result.copies = copies
    if copies < 2 then return nil end
    if opts.nostack then return result end
    if opts.slips and has_slip then return result end
    return nil
end

-------------------------------------------------------------------------------
-- Output
-------------------------------------------------------------------------------
local function format_entry(r, me)
    local parts = {}
    for _, loc in ipairs(r.locs) do
        local where = bag_label(loc.bag)
        if loc.char ~= me then where = loc.char .. '/' .. where end
        if loc.slip then
            parts[#parts + 1] = where
        elseif loc.stacks and #loc.stacks > 1 then
            parts[#parts + 1] = where .. ' ' .. table.concat(loc.stacks, '+')
        else
            parts[#parts + 1] = where .. ' ' .. loc.count
        end
    end
    local name = r.item.en or r.item.name or tostring(r.id)
    local head
    if r.freed then
        head = r.freed > 0 and ('%s x%d (stack %d): frees %d'):format(name, r.total, r.size, r.freed)
            or ('%s x%d (stack %d)'):format(name, r.total, r.size)
    else
        head = ('%s: %d copies'):format(name, r.copies)
    end
    return head .. ' | ' .. table.concat(parts, ', ')
end

local function work(args)
    local opts = {}
    for _, a in ipairs(args) do opts[a:lower()] = true end

    local player = windower.ffxi.get_player()
    if not player or not player.name then
        say('dupefind: not logged in yet.', 123)
        return
    end
    local me = player.name

    local ignore_ids = ids_named(lower_set(settings.ignore_items))
    local ignore_across_ids = ids_named(lower_set(settings.ignore_across))
    local ignore_players = lower_set(settings.ignore_players)

    local found = {}
    if not gather_live(found, me, opts) then
        say('dupefind: inventory not loaded yet, try again in a moment.', 123)
        return
    end
    if opts.findall then gather_findall(found, me, opts, ignore_players) end

    local stackable, single = {}, {}
    for id, entry in pairs(found) do
        local r = evaluate(id, entry, me, opts, ignore_ids, ignore_across_ids)
        if r then
            if r.freed then stackable[#stackable + 1] = r else single[#single + 1] = r end
        end
    end

    local function by_name(a, b) return (a.item.en or '') < (b.item.en or '') end
    table.sort(stackable, function(a, b)
        if a.freed ~= b.freed then return a.freed > b.freed end
        return by_name(a, b)
    end)
    table.sort(single, by_name)

    local lines, freed_total = {}, 0
    for _, r in ipairs(stackable) do
        freed_total = freed_total + math.max(r.freed, 0)
        lines[#lines + 1] = format_entry(r, me)
    end
    for _, r in ipairs(single) do lines[#lines + 1] = format_entry(r, me) end

    if #lines == 0 then
        say('dupefind: nothing to merge. Congratulations!')
        return
    end
    for _, l in ipairs(lines) do say(l) end
    local summary = ('dupefind: %d item(s); merging frees %d slot(s).'):format(#lines, freed_total)
    if opts.findall then summary = summary .. ' Other characters are as of their last findAll save.' end
    say(summary, 158)

    if opts.file then
        local dir = windower.addon_path .. 'data/'
        windower.create_dir(dir)
        local path = dir .. me .. '.txt'
        local f = io.open(path, 'w')
        if f then
            f:write(os.date('%Y-%m-%d %H:%M') .. '  //dupe ' .. table.concat(args, ' ') .. '\n\n')
            f:write(table.concat(lines, '\n') .. '\n\n' .. summary .. '\n')
            f:close()
            say('dupefind: report written to ' .. path, 158)
        else
            say('dupefind: could not write ' .. path, 123)
        end
    end
end

-------------------------------------------------------------------------------
-- Moving: pull partial stacks into the inventory and let the game merge them
-------------------------------------------------------------------------------
local BAG_ID = {}
for id, b in pairs(res.bags) do
    if b.api then BAG_ID[b.api] = id end
end
local MOG_HOUSE_BAGS = {safe = true, safe2 = true, storage = true, locker = true}
local MOVE_DELAY, STACK_DELAY = 0.6, 1.2

local mover = {running = false, stop = false}

local function bag_reachable(bag, opts)
    if not MOG_HOUSE_BAGS[bag] then return true end
    if opts.nomad then return true end
    local info = windower.ffxi.get_info()
    return info and info.mog_house == true
end

local function inventory_free()
    local info = windower.ffxi.get_bag_info(BAG_ID.inventory)
    if not info then return 0 end
    return (info.max or 0) - (info.count or 0)
end

-- Partial stacks of one item, current character only: {bag=, slot=, count=}.
local function partial_stacks(id, size)
    local items = windower.ffxi.get_items()
    local list = {}
    if not items then return list end
    for _, bag in ipairs(BAGS) do
        local b = items[bag]
        if b and b.max and b.max > 0 then
            for i = 1, b.max do
                local it = b[i]
                if it and it.id == id and it.count and it.count > 0 and it.count < size
                    and (it.status == nil or it.status == 0) then
                    list[#list + 1] = {bag = bag, slot = i, count = it.count}
                end
            end
        end
    end
    return list
end

-- Items worth gathering: stackable, on this character, 2+ partial stacks, not ignored/rare.
local function plan_moves(opts)
    local ignore_ids = ids_named(lower_set(settings.ignore_items))
    local found, me = {}, windower.ffxi.get_player().name
    gather_live(found, me, {})
    local plan = {}
    for id in pairs(found) do
        local item = res.items[id]
        if item and not ignore_ids[id] and stack_size(item) > 1 and (opts.rare or not is_rare(item)) then
            local partials = partial_stacks(id, stack_size(item))
            if #partials >= 2 then
                local total = 0
                for _, p in ipairs(partials) do total = total + p.count end
                local freed = #partials - math.ceil(total / stack_size(item))
                if freed > 0 then
                    plan[#plan + 1] = {id = id, item = item, size = stack_size(item), freed = freed}
                end
            end
        end
    end
    table.sort(plan, function(a, b)
        if a.freed ~= b.freed then return a.freed > b.freed end
        return (a.item.en or '') < (b.item.en or '')
    end)
    return plan
end

local function run_moves(opts)
    local player = windower.ffxi.get_player()
    if not player then
        say('dupefind: not logged in yet.', 123)
        return
    end
    if mover.running then
        say('dupefind: already moving items. //dupe stop to cancel.', 123)
        return
    end
    local plan = plan_moves(opts)
    if #plan == 0 then
        say('dupefind: no partial stacks to merge on this character.')
        return
    end
    if opts.dry or opts.preview then
        for _, p in ipairs(plan) do
            local where = {}
            for _, s in ipairs(partial_stacks(p.id, p.size)) do
                where[#where + 1] = bag_label(s.bag) .. ' ' .. s.count
                    .. (bag_reachable(s.bag, opts) and '' or ' (Mog House)')
            end
            say(('%s: frees %d | %s'):format(p.item.en, p.freed, table.concat(where, ', ')))
        end
        say(('dupefind: %d item(s) would be gathered into your inventory.'):format(#plan), 158)
        return
    end

    mover.running, mover.stop = true, false
    coroutine.schedule(function()
        local moved_items, skipped_bags, full = 0, {}, false
        -- Merge what's already in the inventory first, to make room.
        windower.ffxi.stack_items(BAG_ID.inventory)
        coroutine.sleep(STACK_DELAY)
        for _, p in ipairs(plan) do
            if mover.stop then break end
            local moved = 0
            -- Re-read before every move: slots change as things move.
            while not mover.stop do
                local next_stack
                for _, s in ipairs(partial_stacks(p.id, p.size)) do
                    if s.bag ~= 'inventory' then
                        if bag_reachable(s.bag, opts) then
                            next_stack = s
                            break
                        else
                            skipped_bags[bag_label(s.bag)] = true
                        end
                    end
                end
                if not next_stack then break end
                if inventory_free() < 1 then
                    full = true
                    break
                end
                windower.ffxi.get_item(BAG_ID[next_stack.bag], next_stack.slot, next_stack.count)
                moved = moved + 1
                coroutine.sleep(MOVE_DELAY)
                -- Merge as we go so the inventory doesn't fill up with partial stacks.
                if inventory_free() < 2 then
                    windower.ffxi.stack_items(BAG_ID.inventory)
                    coroutine.sleep(STACK_DELAY)
                end
            end
            if moved > 0 then
                windower.ffxi.stack_items(BAG_ID.inventory)
                coroutine.sleep(STACK_DELAY)
                moved_items = moved_items + 1
                say(('dupefind: gathered %s (%d stack(s) moved).'):format(p.item.en, moved))
            end
            if full then break end
        end
        -- Partial stacks that were already all in the inventory just need a stack.
        windower.ffxi.stack_items(BAG_ID.inventory)

        mover.running = false
        if mover.stop then say('dupefind: stopped.', 158) end
        if full then say('dupefind: inventory full, stopped. Free some space and run it again.', 123) end
        local skipped = {}
        for b in pairs(skipped_bags) do skipped[#skipped + 1] = b end
        if #skipped > 0 then
            table.sort(skipped)
            say('dupefind: skipped ' .. table.concat(skipped, ', ')
                .. ' (only reachable in your Mog House; add "nomad" at a Nomad Moogle).', 123)
        end
        say(('dupefind: done, %d item(s) gathered into your inventory.'):format(moved_items), 158)
    end, 0)
end

-------------------------------------------------------------------------------
-- Commands
-------------------------------------------------------------------------------
local function show_groups()
    local groups = pol_groups()
    if #groups == 0 then
        say('dupefind: no POL groups. Add one: //dupe group 1 Name1 Name2')
        return
    end
    say('dupefind POL groups:')
    for _, g in ipairs(groups) do
        local names = {}
        for n in pairs(g.names) do names[#names + 1] = n:gsub('^%l', string.upper) end
        table.sort(names)
        local label = tostring(g.key):gsub('^group', '')
        say(('  %s: %s'):format(label, table.concat(names, ', ')))
    end
end

local function help()
    say('dupefind: //dupe [findall] [ex] [rare] [nostack] [slips] [all] [file]')
    say('  findall: other characters (findAll data) | ex: POL-sendable Ex across your POL group')
    say('  rare | nostack: gear you own twice | slips: loose copies of slip items')
    say('  all: list even when merging frees nothing | file: save report to dupefind/data')
    say('  //dupe move [preview] [nomad] [rare]: gather partial stacks into inventory and merge them | //dupe stop')
    say('  //dupe group [<n> Name1 Name2... | clear <n>]')
end

windower.register_event('addon command', function(cmd, ...)
    local args = {...}
    cmd = cmd and cmd:lower()
    if cmd == 'r' then
        windower.send_command('lua r ' .. _addon.name)
    elseif cmd == 'help' then
        help()
    elseif cmd == 'move' or cmd == 'gather' then
        local opts = {}
        for _, a in ipairs(args) do opts[a:lower()] = true end
        run_moves(opts)
    elseif cmd == 'stop' then
        if mover.running then
            mover.stop = true
        else
            say('dupefind: nothing is moving.')
        end
    elseif cmd == 'group' then
        local param = args[1] and args[1]:lower()
        if not param or param == 'display' then
            show_groups()
        elseif param == 'clear' and tonumber(args[2]) then
            settings.accounts['group' .. args[2]] = nil
            settings.accounts[args[2]] = nil
            config.save(settings, 'all')
            say('dupefind: removed POL group ' .. args[2])
        elseif tonumber(param) then
            local names = {}
            for i = 2, #args do
                for n in args[i]:gmatch('[^,%s]+') do names[#names + 1] = n end
            end
            if #names < 2 then
                say('dupefind: a POL group needs at least two character names.', 123)
                return
            end
            settings.accounts[param] = nil
            settings.accounts['group' .. param] = table.concat(names, ',')
            config.save(settings, 'all')
            say(('dupefind: POL group %s: %s'):format(param, table.concat(names, ', ')))
        else
            say('dupefind: //dupe group <n> Name1 Name2... | //dupe group clear <n>', 123)
        end
    else
        local all = {}
        if cmd then all[1] = cmd end
        for _, a in ipairs(args) do all[#all + 1] = a end
        work(all)
    end
end)
