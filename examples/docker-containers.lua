const Morph = require 'morph'
const h = Morph.h

-- Share the Table component with examples/_shared.lua. Load it by path rather
-- than through `require`: a session may replace `package.loaders`, which makes
-- `package.path` irrelevant, while `morph` itself still resolves through the
-- runtimepath. The chunk's own directory locates the sibling file regardless.
---@diagnostic disable-next-line: need-check-nil
local source = debug.getinfo(1, 'S').source
-- File chunks normally name their source with a leading `@`, but some loaders
-- pass the path bare; stripping it unconditionally would eat the leading `/`.
if source:sub(1, 1) == '@' then source = source:sub(2) end
--- @type { Table: fun(ctx: morph.Ctx<{ cells: morph.Tree[][] }, {}>): morph.Tree }
const Shared = dofile(vim.fs.joinpath(vim.fs.dirname(source), '_shared.lua'))

--------------------------------------------------------------------------------
-- Types
--------------------------------------------------------------------------------

--- @class morph.examples.DockerContainer
--- @field id string
--- @field name string
--- @field image string
--- @field status string
--- @field ports string
--- @field created string
--- @field raw unknown

--- @param cmd string
--- @param pos 'J' | 'L'
local function show_term(cmd, pos)
  vim.cmd '20new'
  vim.cmd.wincmd(pos)

  vim.bo.buflisted = false
  vim.wo[0][0].number = false
  vim.wo[0][0].relativenumber = false
  vim.cmd.terminal(cmd)
  vim.cmd.startinsert()
end

--  _   _      _
-- | | | | ___| |_ __
-- | |_| |/ _ \ | '_ \
-- |  _  |  __/ | |_) |
-- |_| |_|\___|_| .__/
--              |_|

--- @param ctx morph.Ctx<{ show_help: boolean }, {}>
local function Help(ctx)
  if not ctx.props.show_help then return {} end

  const help_table = {}

  table.insert(help_table, {
    h.Constant({}, 'KEY'),
    h.Constant({}, 'DESCRIPTION'),
  })

  const keymaps = {
    { 'gi', 'Inspect container (JSON)' },
    { 'gl', 'View container logs' },
    { 'gx', 'Execute bash in container' },
    { 'gs', 'Start/stop container' },
    { 'gr', 'Restart container' },
    { '<Leader>r', 'Refresh containers' },
    { 'g?', 'Toggle this help' },
  }

  for _, keymap in ipairs(keymaps) do
    table.insert(help_table, {
      h.Title({}, keymap[1]),
      h.Normal({}, keymap[2]),
    })
  end

  return {
    h['@markup.heading']({}, '## Help'),
    '\n\n',
    h(Shared.Table, { cells = help_table }),
  }
end

--   ____            _        _
--  / ___|___  _ __ | |_ __ _(_)_ __   ___ _ __ ___
-- | |   / _ \| '_ \| __/ _` | | '_ \ / _ \ '__/ __|
-- | |__| (_) | | | | || (_| | | | | |  __/ |  \__ \
--  \____\___/|_| |_|\__\__,_|_|_| |_|\___|_|  |___/

--- @param ctx morph.Ctx<{ loading: boolean, containers: morph.examples.DockerContainer[] }, { filter: string }>
local function Containers(ctx)
  if ctx.phase == 'mount' then ctx.state = { filter = '' } end
  const state = assert(ctx.state)

  const containers_table = {}

  table.insert(containers_table, {
    h.Constant({}, 'NAME'),
    h.Constant({}, 'IMAGE'),
    h.Constant({}, 'ID'),
    h.Constant({}, 'STATUS'),
    h.Constant({}, 'PORTS'),
  })

  for _, container in ipairs(ctx.props.containers) do
    const passes_filter = state.filter == ''
      or container.name:find(state.filter, 1, true) ~= nil
      or container.image:find(state.filter, 1, true) ~= nil
      or container.id:find(state.filter, 1, true) ~= nil

    if passes_filter then
      table.insert(containers_table, {
        h.Constant({
          nmap = {
            ['gi'] = function()
              vim.schedule(
                || -> do
                  show_term('docker inspect ' .. container.id .. ' | yq -Po yaml ".[0]"', 'L')
                end
              )
              return ''
            end,
            ['gl'] = function()
              vim.schedule(|| -> do show_term('docker logs -f ' .. container.id, 'J') end)
              return ''
            end,
            ['gx'] = function()
              vim.schedule(
                || -> do show_term('docker exec -it ' .. container.id .. ' bash', 'J') end
              )
              return ''
            end,
            ['gs'] = function()
              vim.schedule(function()
                if container.status:find 'Up' then
                  show_term('docker stop ' .. container.id, 'J')
                else
                  show_term('docker start ' .. container.id, 'J')
                end
                vim.defer_fn(|| -> do vim.cmd 'normal! \\<Leader>r' end, 1000)
              end)
              return ''
            end,
            ['gr'] = function()
              vim.schedule(function()
                show_term('docker restart ' .. container.id, 'J')
                vim.defer_fn(|| -> do vim.cmd 'normal! \\<Leader>r' end, 1000)
              end)
              return ''
            end,
          },
        }, container.name),
        h.String({}, container.image),
        h.Normal({}, container.id),
        h[container.status:find 'Up' ? 'DiagnosticOk' : 'DiagnosticError']({}, container.status),
        h.Comment({}, container.ports),
      })
    end
  end

  return {
    h['@markup.heading'](
      {},
      ('## Containers%s%s'):format(
        #state.filter > 0 ? ' (filter: ' .. state.filter .. ')' : '',
        ctx.props.loading ? '...' : ''
      )
    ),

    '\n\n',

    'Filter: [',
    h.String({
      on_change = function(e)
        state.filter = e.text
        ctx:update(state)
      end,
    }, state.filter),
    ']',

    ctx.props.containers ? '\n\n' : '',

    h(Shared.Table, { cells = containers_table }),
  }
end

--     _
--    / \   _ __  _ __
--   / _ \ | '_ \| '_ \
--  / ___ \| |_) | |_) |
-- /_/   \_\ .__/| .__/
--         |_|   |_|

--- @param ctx morph.Ctx<{}, { loading: boolean, containers: morph.examples.DockerContainer[], show_help: boolean }>
local function App(ctx)
  --
  -- Helper: refresh_containers:
  const refresh_containers = vim.schedule_wrap(function()
    const state = assert(ctx.state)
    state.loading = true
    ctx:update(state)

    const cmd = { 'docker', 'ps', '--format', 'json', '--all' }

    vim.system(cmd, { text = true }, function(out)
      ---@type morph.examples.DockerContainer[]
      const containers = {}

      --- @type string[]
      const lines = vim.iter(vim.split(out.stdout or '', '\n')):filter(l -> l ~= ''):totable()
      for _, line in ipairs(lines) do
        --- @diagnostic disable-next-line: unchecked-cast Docker prints one object of strings per line.
        const raw_container = vim.json.decode(line) --[[@as table<string, string?>]]

        ---@type morph.examples.DockerContainer
        const container = {
          id = raw_container.ID or '',
          name = raw_container.Names or '',
          image = raw_container.Image or '',
          status = raw_container.Status or '',
          ports = raw_container.Ports or '',
          created = raw_container.CreatedAt or '',
          raw = raw_container,
        }
        table.insert(containers, container)
      end

      table.sort(containers, |a, b| -> a.name < b.name)

      state.loading = false
      state.containers = containers
      ctx:update(state)
    end)
  end)

  if ctx.phase == 'mount' then
    -- Initialize state:
    ctx.state = {
      loading = false,
      containers = {},
      show_help = false,
    }
    refresh_containers()
  end
  const state = assert(ctx.state)

  return h('text', {
    -- Global maps:
    nmap = {
      ['<Leader>r'] = function()
        refresh_containers()
        return ''
      end,
      ['g?'] = function()
        state.show_help = not state.show_help
        ctx:update(state)
        return ''
      end,
    },
  }, {
    h['@markup.heading']({}, '# Docker'),
    '\n\n',

    --
    -- Help (if enabled)
    --
    state.show_help and {
      h(Help, {
        show_help = state.show_help,
      }),
      '\n\n',
    },

    --
    -- List of containers
    --
    {
      h(Containers, {
        loading = state.loading,
        containers = state.containers,
      }),
    },
  })
end

--------------------------------------------------------------------------------
-- Buffer/Render
--------------------------------------------------------------------------------

vim.cmd.tabnew()
vim.bo.buftype = 'nofile'
vim.bo.bufhidden = 'wipe'
vim.bo.buflisted = false
Morph.new():mount(h(App))
