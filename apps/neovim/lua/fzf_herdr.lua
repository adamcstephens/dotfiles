local function start(cmd, job)
  local core = { env = { HC_SOCKET = vim.env.HC_TERMINAL_SOCKET } }
  local argv = {
    "herdr-core",
    "run",
    "--json",
    "--bg",
    "--no-notify",
    "--cwd",
    job.cwd or vim.fn.getcwd(),
    "--",
    "env",
    "PATH=" .. vim.env.PATH,
    "NVIM=" .. vim.v.servername,
  }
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
      core,
      vim.schedule_wrap(function(result)
        if result.code ~= 0 then
          return fail(result)
        end
        local status = vim.json.decode(result.stdout)
        if not status.ended then
          return wait(terminal)
        end
        vim.system({ "herdr-core", "rm", terminal }, core)
        job.on_exit(nil, tonumber(status.exit_code) or 130)
      end)
    )
  end

  local function peek(terminal, attempts)
    vim.system(
      { "herdr-app", "do", "terminal.peek", "--terminal", terminal },
      {},
      vim.schedule_wrap(function(result)
        if result.code == 0 then
          return wait(terminal)
        end
        -- Desktop learns about new Core terminals asynchronously.
        if attempts > 1 and (result.stderr .. result.stdout):find("no running terminal", 1, true) then
          vim.defer_fn(function()
            peek(terminal, attempts - 1)
          end, 50)
          return
        end
        vim.system({ "herdr-core", "kill", terminal }, core, function()
          vim.system({ "herdr-core", "rm", terminal }, core)
        end)
        fail(result)
      end)
    )
  end

  vim.system(
    argv,
    core,
    vim.schedule_wrap(function(result)
      if result.code ~= 0 then
        return fail(result)
      end
      peek(vim.json.decode(result.stdout).address, 20)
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
