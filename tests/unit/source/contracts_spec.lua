local MiniTest = require "mini.test"
local unit_helpers = require "unit_helpers"

local T = MiniTest.new_set()

local function assert_nonempty_strings(values, names)
  for _, name in ipairs(names) do
    assert.equals("string", type(values[name]), name)
    assert.is_true(#values[name] > 0, name)
  end
end

local function read_file(path)
  local file = assert(io.open(path, "rb"))
  local contents = assert(file:read "*a")
  file:close()
  return (contents:gsub("\r\n", "\n"))
end

local function workflow_job(workflow, name)
  local start = assert(workflow:find("\n  " .. name .. ":\n", 1, true))
  local finish = workflow:find("\n  [_%a][_%w-]*:\n", start + 1)
  return workflow:sub(start, finish and finish - 1 or #workflow)
end

local function workflow_ref(job, workflow_name)
  local pattern = workflow_name:gsub("%.", "%%.")
  return job:match("uses:%s+.-/" .. pattern .. "@([^%s]+)")
end

T["DECL-01 enables the AstroTheme dashboard integration"] = function()
  unit_helpers.with_module("astronvim.plugins._astrotheme", nil, function(spec)
    assert.equals("AstroNvim/astrotheme", spec[1])
    assert.is_true(spec.lazy)
    assert.is_true(spec.opts.plugins["dashboard-nvim"])
  end)
end

T["DECL-01 keeps selected AstroUI icon, text-icon, and LazyGit theme declarations"] = function()
  local calls = {}

  unit_helpers.with_module("astronvim.plugins._astroui", {
    vim = {
      fn = {
        stdpath = function(name)
          table.insert(calls, { name = "stdpath", argument = name })
          return "/cache"
        end,
      },
      fs = {
        normalize = function(path)
          table.insert(calls, { name = "normalize", argument = path })
          return "normalized:" .. path
        end,
      },
    },
  }, function(spec)
    local options = spec.opts

    assert.equals("astrotheme", options.colorscheme)
    assert_nonempty_strings(options.icons, { "ActiveLSP", "DiagnosticError", "FolderClosed", "GitBranch", "TabClose" })
    assert.equals("LSP:", options.text_icons.ActiveLSP)
    assert.equals("...", options.text_icons.Ellipsis)
    assert.equals("[lock]", options.text_icons.FileReadOnly)
    assert.equals("|", options.text_icons.GitSign)

    assert.equals("normalized:/cache/astroui-lazygit-config.yml", options.lazygit.theme_path)
    for _, name in ipairs { "activeBorderColor", "selectedLineBgColor", "unstagedChangesColor" } do
      local color = options.lazygit.theme[name]
      assert.equals("table", type(color), name)
      assert.is_true(type(color.fg) == "string" or type(color.bg) == "string", name)
    end
  end)

  assert.same({
    { name = "stdpath", argument = "cache" },
    { name = "normalize", argument = "/cache/astroui-lazygit-config.yml" },
  }, calls)
end

T["CI-CONTRACT-01 delegates Neovim testing and separates unprivileged CI from release"] = function()
  local root = vim.fn.getcwd()
  local workflow = read_file(root .. "/.github/workflows/ci.yml")
  local ci = workflow_job(workflow, "CI")
  local tests = workflow_job(workflow, "Tests")
  local release = workflow_job(workflow, "Release")
  local pr = workflow_job(workflow, "PR")
  local announcement = workflow_job(workflow, "Announcement")

  assert.is_truthy(workflow:find("pull_request_target:", 1, true))
  assert.is_truthy(workflow:find("types: [opened, edited, synchronize]", 1, true))
  assert.is_truthy(workflow:find("types: [published]", 1, true))
  assert.is_truthy(workflow:find('cron: "0 6 * * *"', 1, true))
  assert.is_truthy(workflow:find('cron: "0 8 * * 1"', 1, true))

  local shared_ci_ref = assert(workflow_ref(ci, "plugin_ci.yml"))
  local shared_release_ref = assert(workflow_ref(release, "plugin_ci.yml"))
  local shared_pr_ref = assert(workflow_ref(pr, "validate_pr.yml"))
  local shared_announcement_ref = assert(workflow_ref(announcement, "discord_announcement.yml"))

  assert.equals(shared_ci_ref, shared_release_ref)
  assert.equals(shared_ci_ref, shared_pr_ref)
  assert.equals(shared_ci_ref, shared_announcement_ref)
  assert.is_truthy(ci:find("github.event_name == 'pull_request'", 1, true))
  assert.is_truthy(ci:find("contents: read", 1, true))
  assert.is_truthy(ci:find("is_production: false", 1, true))
  assert.is_truthy(ci:find("docs: false", 1, true))
  assert.is_nil(ci:find("secrets:", 1, true))

  local e2e_workflow_ref = assert(workflow_ref(tests, "neovim_testing.yml"))
  local e2e_test_ref = assert(tests:match "test_ref:%s+([^%s]+)")
  assert.equals(e2e_workflow_ref, e2e_test_ref)
  assert.is_truthy(tests:find("github.event_name == 'push'", 1, true))
  assert.is_truthy(tests:find("github.event_name == 'pull_request'", 1, true))
  assert.is_truthy(tests:find("github.event_name == 'schedule'", 1, true))
  assert.is_nil(tests:find("pull_request_target", 1, true))
  assert.is_truthy(tests:find("source_repository:", 1, true))
  assert.is_truthy(tests:find("source_ref:", 1, true))
  assert.is_truthy(tests:find("github.event.pull_request.head.sha", 1, true))
  assert.is_truthy(tests:find("test_repository: AstroNvim/AstroNvim-e2e", 1, true))
  assert.is_truthy(tests:find('minimum_neovim: "0.12.0"', 1, true))
  assert.is_truthy(tests:find('visual_neovim: "0.12.4"', 1, true))
  assert.is_truthy(tests:find('compatibility_neovim: "0.13.0"', 1, true))
  assert.is_truthy(tests:find('nightly_neovim: "nightly"', 1, true))
  assert.is_truthy(tests:find("timeout_minutes: 30", 1, true))
  assert.is_truthy(tests:find("contents: read", 1, true))
  assert.is_nil(tests:find("secrets:", 1, true))

  assert.is_truthy(release:find("needs: Tests", 1, true))
  assert.is_nil(workflow:find("NightlyTests", 1, true))
  assert.is_truthy(
    release:find(
      "concurrency:\n      group: ${{ github.event.repository.name }}-release\n      cancel-in-progress: false",
      1,
      true
    )
  )
  assert.is_truthy(release:find("github.event_name == 'push'", 1, true))
  assert.is_truthy(release:find("contents: write", 1, true))
  assert.is_truthy(release:find("pull-requests: write", 1, true))
  assert.is_truthy(release:find("RELEASE_TOKEN: ${{ secrets.RELEASE_TOKEN }}", 1, true))
  assert.is_truthy(release:find("is_production: true", 1, true))
  assert.is_truthy(release:find("docs: false", 1, true))

  assert.is_truthy(pr:find("pull-requests: read", 1, true))
  assert.is_nil(pr:find("with:", 1, true))
  assert.is_nil(pr:find("secrets:", 1, true))

  assert.is_truthy(announcement:find("github.event_name == 'release'", 1, true))
  assert.is_truthy(announcement:find("contents: read", 1, true))
  assert.is_truthy(announcement:find("DISCORD_WEBHOOK_URL: ${{ secrets.DISCORD_WEBHOOK_URL }}", 1, true))
end

T["CI-CONTRACT-03 delegates test execution to the optional e2e repository"] = function()
  local makefile = read_file(vim.fn.getcwd() .. "/Makefile")

  assert.is_truthy(makefile:find("E2E_REPOSITORY ?= ../AstroNvim-e2e", 1, true))
  assert.is_truthy(makefile:find("E2E_MAKEFILE := $(E2E_ROOT)/Makefile", 1, true))
  assert.is_truthy(makefile:find('SOURCE_ROOT="$(CURDIR)"', 1, true))
  assert.is_truthy(makefile:find('HARNESS_ROOT="$(E2E_ROOT)"', 1, true))
  assert.is_truthy(makefile:find("$(call RUN_E2E,test)", 1, true))
  assert.is_truthy(makefile:find("$(call RUN_E2E,test-semantic)", 1, true))
  assert.is_truthy(makefile:find("$(call RUN_E2E,test-e2e)", 1, true))
end

T["CI-CONTRACT-02 exposes the standalone compatibility fingerprint command"] = function()
  local makefile = read_file(vim.fn.getcwd() .. "/Makefile")

  assert.is_truthy(makefile:find(".PHONY:", 1, true))
  assert.is_truthy(makefile:find("test-fingerprint", 1, true))
  assert.is_truthy(makefile:find("$(call RUN_E2E,test-fingerprint)", 1, true))
end

return T
