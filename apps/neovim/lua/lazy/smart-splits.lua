return {
  "smart-splits.nvim",

  lazy = false,

  after = function()
    local options = { move = { at_edge = "stop" } }

    if vim.env.TUIOS_SESSION then
      local function send(command, value)
        io.stdout:write("\27]7777;tuios-nvim-navigator;" .. command .. ";" .. value .. "\7")
        io.stdout:flush()
      end

      options.multiplexer_integration = false
      options.move.at_edge = function(context)
        send("focus", context.direction)
      end

      local group = vim.api.nvim_create_augroup("TuiosSmartSplits", { clear = true })
      vim.api.nvim_create_autocmd({ "VimResume", "FocusGained" }, {
        group = group,
        callback = function()
          send("state", "active")
        end,
      })
      vim.api.nvim_create_autocmd({ "VimSuspend", "VimLeavePre" }, {
        group = group,
        callback = function()
          send("state", "inactive")
        end,
      })
      send("state", "active")
    elseif vim.env.HC_TERMINAL_ID and vim.env.HC_TERMINAL_SOCKET then
      options.move.at_edge = function(context)
        if context.backend then
          return
        end

        local core = vim.fn.executable("herdr-core") == 1 and "herdr-core" or "hc"
        local request = "smart-splits.focus=" .. context.direction .. ":" .. vim.uv.hrtime()
        vim.system({ core, "label", vim.env.HC_TERMINAL_ID, request }, {
          env = { HC_SOCKET = vim.env.HC_TERMINAL_SOCKET },
        }, function(result)
          if result.code ~= 0 then
            vim.schedule(function()
              vim.notify(vim.trim(result.stderr), vim.log.levels.ERROR)
            end)
          end
        end)
      end
    end

    require("smart-splits").setup(options)
  end,

  keys = {
    -- moving between splits
    {
      "<A-h>",
      function()
        require("smart-splits").move_cursor_left()
      end,
      mode = { "n", "i", "t" },
    },
    {
      "<A-j>",
      function()
        require("smart-splits").move_cursor_down()
      end,
      mode = { "n", "i", "t" },
    },
    {
      "<A-k>",
      function()
        require("smart-splits").move_cursor_up()
      end,
      mode = { "n", "i", "t" },
    },
    {
      "<A-l>",
      function()
        require("smart-splits").move_cursor_right()
      end,
      mode = { "n", "i", "t" },
    },

    -- resizing splits
    -- these keymaps will also accept a range,
    -- for example `10<A-h>` will `resize_left` by `(10 * config.default_amount)`
    {
      "<S-Left>",
      function()
        require("smart-splits").resize_left()
      end,
      mode = { "n", "i", "t" },
    },
    {
      "<S-Down>",
      function()
        require("smart-splits").resize_down()
      end,
      mode = { "n", "i", "t" },
    },
    {
      "<S-Up>",
      function()
        require("smart-splits").resize_up()
      end,
      mode = { "n", "i", "t" },
    },
    {
      "<S-Right>",
      function()
        require("smart-splits").resize_right()
      end,
      mode = { "n", "i", "t" },
    },
  },
}
