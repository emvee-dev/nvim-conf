-- Terraform / OpenTofu: completion, hover and validation (tofu-ls), linting (tflint)
local filetypes = { terraform = true, ["terraform-vars"] = true }

return {
  {
    "neovim/nvim-lspconfig",
    init = function()
      -- Nvim guesses TinyFugue for an empty .tf file and does not know .tofu
      vim.filetype.add({ extension = { tf = "terraform", tofu = "terraform" } })

      vim.lsp.config("tofu_ls", {
        -- Outside a Git repo or initialised module, use the file's own folder;
        -- without a folder tofu-ls warns and runs with reduced features.
        -- Not for ~ itself, which would make it scan the whole home folder.
        root_dir = function(bufnr, on_dir)
          local dir = vim.fs.dirname(vim.api.nvim_buf_get_name(bufnr))
          local root = vim.fs.root(bufnr, { ".terraform", ".git" })
          on_dir(root or (dir ~= vim.env.HOME and dir or nil))
        end,
        init_options = {
          ignoreSingleFileWarning = true,
          experimentalFeatures = {
            validateOnSave = true, -- needs `tofu init` in the module
            prefillRequiredFields = true,
          },
        },
      })
      vim.lsp.enable({ "tofu_ls", "tflint" })

      -- Show problems at the end of the line, for Terraform buffers only
      vim.diagnostic.config({
        virtual_text = function(_, bufnr)
          return filetypes[vim.bo[bufnr].filetype] and { source = "if_many" } or false
        end,
      })

      -- Same result as `tofu fmt`
      vim.api.nvim_create_autocmd("BufWritePre", {
        group = vim.api.nvim_create_augroup("terraform_format", {}),
        pattern = { "*.tf", "*.tofu", "*.tfvars" },
        callback = function(args)
          if #vim.lsp.get_clients({ bufnr = args.buf, name = "tofu_ls" }) > 0 then
            vim.lsp.buf.format({ bufnr = args.buf, name = "tofu_ls", timeout_ms = 3000 })
          end
        end,
      })
    end,
  },
  {
    "WhoIsSethDaniel/mason-tool-installer.nvim",
    -- a function, so the list in sonarlint.lua is extended and not replaced
    opts = function(_, opts)
      opts.ensure_installed = vim.list_extend(opts.ensure_installed or {}, { "tofu-ls", "tflint" })
    end,
  },
}
