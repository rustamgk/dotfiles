-- DevOps and Infrastructure related plugins
return {
  -- Kubernetes YAML support
  {
    "someone-stole-my-name/yaml-companion.nvim",
    dependencies = {
      { "neovim/nvim-lspconfig" },
      { "nvim-lua/plenary.nvim" },
      { "nvim-telescope/telescope.nvim" },
    },
    config = function()
      require("telescope").load_extension("yaml_schema")
    end,
  },

  -- Helm support
  {
    "towolf/vim-helm",
    ft = "helm",
  },

  -- Enhanced Git integration
  {
    "tpope/vim-fugitive",
    cmd = { "Git", "G" },
  },

  -- Docker syntax highlighting
  {
    "ekalinin/Dockerfile.vim",
    ft = "dockerfile",
  },

  -- Terraform additional features
  {
    "hashivim/vim-terraform",
    ft = "terraform",
    config = function()
      vim.g.terraform_align = 1
      vim.g.terraform_fold_sections = 1
      vim.g.terraform_fmt_on_save = 1
    end,
  },

  -- NGINX configuration syntax
  {
    "chr4/nginx.vim",
    ft = "nginx",
  },

  -- Markdown preview for documentation
  {
    "iamcco/markdown-preview.nvim",
    cmd = { "MarkdownPreviewToggle", "MarkdownPreview", "MarkdownPreviewStop" },
    ft = { "markdown" },
    build = function() vim.fn["mkdp#util#install"]() end,
  },

  -- REST client: lazyvim.plugins.extras.util.rest (kulala.nvim, <leader>R...).
  -- Pinned to v5: from v6 on it downloads kulala-core, which asks for a paid
  -- license token on first use (an inputsecret() prompt that blocks nvim).
  { "mistweaverco/kulala.nvim", tag = "v5.3.4" },
}
