local function start(cmd, job)
  local argv = { "env", "PATH=" .. vim.env.PATH, "NVIM=" .. vim.v.servername }
  for key, value in pairs(job.env) do
    table.insert(argv, key .. "=" .. value)
  end
  vim.list_extend(argv, cmd)

  local function fail(result)
    vim.notify(vim.trim(result.stderr .. result.stdout), vim.log.levels.ERROR)
    job.on_exit(nil, 2)
  end

  local function wait(terminal)
    vim.system(
      { "herdr-core", "wait", "--json", terminal },
      { env = { HC_SOCKET = vim.env.HC_TERMINAL_SOCKET } },
      vim.schedule_wrap(function(result)
        if result.code ~= 0 then
          return fail(result)
        end
        local status = vim.json.decode(result.stdout)
        if not status.ended then
          return wait(terminal)
        end
        job.on_exit(nil, tonumber(status.exit_code) or 130)
      end)
    )
  end

  local args = { place = "down", folder = job.cwd or vim.fn.getcwd(), argv = argv }
  vim.system(
    { "herdr-app", "do", "terminal.open", vim.json.encode(args) },
    {},
    vim.schedule_wrap(function(result)
      if result.code ~= 0 then
        return fail(result)
      end
      wait(vim.json.decode(result.stdout).terminal)
    end)
  )
end

return function()
  if not vim.env.HC_TERMINAL_ID or vim.env.TMUX or vim.fn.executable("herdr-app") == 0 then
    return
  end
  local home = vim.env.HERDR_APP_HOME or (vim.env.HOME .. "/.config/herdr-app")
  if not vim.uv.fs_stat(home .. "/herdr-app.sock") then
    return
  end

  _G.fzf_jobstart = start
  return function(opts)
    -- Use fzf-lua's windowless path without requesting a tmux popup.
    opts._is_fzf_tmux = true
    opts.winopts.backdrop = false
    return opts
  end
end
