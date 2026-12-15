# Entry points for working on this repo.
#
#   Repo conventions and skill layout      -> AGENTS.md
#   How the three eval layers fit together -> evals/README.md

SHELL := /bin/bash
.DEFAULT_GOAL := help
.PHONY: help validate lint test triggers behaviour install zip zip-openai clean

# The plugin folder: the only part of this repo that ships, and the only part
# Claude's plugin directory scans. Everything else here is tooling.
PLUGIN := plugins/owid

# The listing icon, kept outside the plugin folder because Claude's directory
# refuses it there (see the image check in validate). Only `make zip-openai`
# packages it.
ICON := assets/icon.png

# The Agent Skills spec's own reference validator. Pinned to 0.1.x because
# skills-ref is pre-1.0, where a minor bump may change behaviour. Note the
# published package's executable is `agentskills`, not `skills-ref` as the spec
# page still shows.
SKILLS_REF := uvx --quiet --from 'skills-ref>=0.1.1,<0.2' agentskills

# The Agent Plugins manifest schema, fetched over the network, so plugin.json is
# checked against the published spec rather than a copy that can drift.
CHECK_SCHEMA := uvx --quiet --from 'check-jsonschema>=0.33,<0.40' check-jsonschema
PLUGIN_SCHEMA := https://agent-plugins.org/schemas/1.0.0/plugin.schema.json

# `make install` installs this worktree. BRANCH=<ref> installs from GitHub
# instead, for the Codex half - to check what is actually published, or if the
# ChatGPT app does not list a local source.

# Where `make zip` writes the archive the Claude app uploads. Downloads by
# default, because that dialog is a file picker.
ZIP ?= $(HOME)/Downloads/owid-plugin.zip
# Info-ZIP reads $ZIP from the environment as extra arguments, and make exports
# a ZIP given on the command line, so keep it out of every recipe's environment.
unexport ZIP

# `make zip-openai` writes the upload for OpenAI's Plugins Directory. The portal
# wants a version the repo does not carry. Each submission is tagged
# openai-<version>, so the default is the patch after the newest such tag.
OPENAI_ZIP ?= $(HOME)/Downloads/owid-openai-plugin.zip
OPENAI_LAST := $(shell git tag -l 'openai-*' --sort=-v:refname 2>/dev/null | head -n1 | sed 's/^openai-//')
OPENAI_VERSION ?= $(if $(OPENAI_LAST),$(shell echo $(OPENAI_LAST) | awk -F. '{print $$1 "." $$2 "." $$3 + 1}'),1.0.0)

help: ## List the available targets
	@grep -hE '^[a-z][a-z-]*:.*## ' $(MAKEFILE_LIST) \
	  | awk -F':.*## ' '{printf "  \033[1m%-9s\033[0m %s\n", $$1, $$2}'
	@echo
	@echo "  test/triggers take SKILL=<name>, behaviour CASE=<name>, install BRANCH=<ref>, zip ZIP=<path>."
	@echo "  install and zip both package this worktree; BRANCH= makes install resolve from GitHub."
	@echo "  triggers also takes RUNS/MODEL/EFFORT and behaviour RUNS/JOBS - RUNS is the cost, JOBS the wall clock."

validate: ## Check spec conformance, both plugin manifests and marketplace registration
	@# Spec conformance, per skill, using the validator the spec itself recommends.
	@# Agent-agnostic: these skills are also read by Codex, Gemini CLI, Cursor, ...
	@if command -v uv >/dev/null 2>&1; then \
	  fail=0; \
	  for dir in $(PLUGIN)/skills/*/; do \
	    $(SKILLS_REF) validate "$${dir%/}" || fail=1; \
	  done; \
	  [ $$fail -eq 0 ] || exit 1; \
	else echo "  ~ uv not found - skipping spec validation"; fi
	@# The marketplace manifest is Claude-specific and outside the spec.
	@# The directory profile runs the subset of the plugin directory's checks the
	@# CLI knows, on the folder the directory scans.
	@if command -v claude >/dev/null 2>&1; then \
	  claude plugin validate . && claude plugin validate --profile directory $(PLUGIN); \
	else echo "  ~ claude CLI not found - skipping manifest validation"; fi
	@# plugin.json is what ChatGPT and Codex read, and neither CLI above looks at
	@# it. Its schema forbids unknown keys, so a typo makes the whole package
	@# unreadable rather than degrading - worth catching here.
	@if command -v uv >/dev/null 2>&1; then \
	  $(CHECK_SCHEMA) --schemafile $(PLUGIN_SCHEMA) $(PLUGIN)/plugin.json; \
	else echo "  ~ uv not found - skipping plugin.json validation"; fi
	@# Eval files must never be referenced from a skill (SKILL.md or anything under
	@# references/). A reference would pull test prose into the context budget of
	@# every user who triggers the skill, and it is the one way the evals could
	@# leak into an agent's context at all.
	@if grep -rnE '(^|[^a-z-])evals?/|triggers\.json|evals\.json|contract\.sh' $(PLUGIN)/skills/ --include='*.md'; then \
	  echo "  x a skill file references eval files - drop the reference or inline the content"; \
	  exit 1; \
	else echo "  ok  no skill file references eval files"; fi
	@# Every markdown link inside a skill must resolve to a file that ships with it,
	@# otherwise the agent is told to read a reference that does not exist.
	@fail=0; \
	for dir in $(PLUGIN)/skills/*/; do \
	  for f in $$(find "$$dir" -name '*.md'); do \
	    for link in $$(grep -oE '\]\(([^)#:]+)(#[^)]*)?\)' "$$f" | sed -E 's/^\]\(([^)#]+).*$$/\1/'); do \
	      case "$$link" in http*|mailto*) continue ;; esac; \
	      if [ ! -e "$$(dirname "$$f")/$$link" ]; then \
	        echo "  x $$f links to $$link, which does not exist"; fail=1; \
	      fi; \
	    done; \
	  done; \
	done; \
	if [ $$fail -eq 0 ]; then echo "  ok  every relative link inside $(PLUGIN)/skills/ resolves"; else exit 1; fi
	@# `strict: false` makes the marketplace entry the whole definition, which
	@# conflicts with the plugin.json that ships beside it: Claude Code then refuses
	@# to load the plugin at install time. Neither validator above catches it.
	@if grep -q '"strict": *false' .claude-plugin/marketplace.json; then \
	  echo "  x marketplace.json sets strict: false, which conflicts with plugin.json - drop the field"; \
	  exit 1; \
	else echo "  ok  no marketplace entry overrides plugin.json"; fi
	@# Claude's directory refuses images and fonts it can't check unless they are
	@# unchanged from the live version, and custom listing icons are for Verified
	@# organisations only, while OWID's is Community. So the plugin ships none, and
	@# neither manifest names one: the icon lives at $(ICON), outside the plugin,
	@# and `make zip-openai` adds it to its copy. Once OWID is Verified, the icon
	@# can return as .claude-plugin/icon.png with an `icon` key in Claude's
	@# manifest, and these two checks change with it (see AGENTS.md).
	@extra=$$(find $(PLUGIN) -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' \
	  -o -iname '*.gif' -o -iname '*.webp' -o -iname '*.svg' -o -iname '*.ico' \
	  -o -iname '*.woff*' -o -iname '*.ttf' -o -iname '*.otf' \)); \
	if [ -n "$$extra" ]; then echo "$$extra"; echo "  x the plugin ships the image(s) or font(s) above - Claude's directory refuses them (see AGENTS.md)"; exit 1; \
	else echo "  ok  the plugin ships no image or font"; fi
	@named=$$(jq -r '.icon // empty' $(PLUGIN)/.claude-plugin/plugin.json && \
	  jq -r '.extensions["com.openai"].interface | .composerIcon, .logo | values' $(PLUGIN)/plugin.json) || exit 1; \
	if [ -n "$$named" ]; then echo "$$named"; echo "  x a manifest names the image(s) above, which the plugin does not ship - make zip-openai adds the icon to its copy only"; exit 1; \
	else echo "  ok  neither manifest names an image"; fi
	@# OpenAI's plugin portal refuses a skill upload whose agents/openai.yaml has
	@# no interface.short_description, although its docs call the field optional.
	@fail=0; \
	for f in $(PLUGIN)/skills/*/agents/openai.yaml; do \
	  [ -e "$$f" ] || continue; \
	  grep -qE '^  short_description: *"?[^" ]' "$$f" || { echo "  x $$f has no interface.short_description"; fail=1; }; \
	done; \
	if [ $$fail -eq 0 ]; then echo "  ok  every openai.yaml has a short_description"; else exit 1; fi
	@# Claude's directory and OpenAI's list the same plugin from different
	@# manifests, so each copy of the description and links has to match.
	@d=$$( { jq -r '.description' $(PLUGIN)/.claude-plugin/plugin.json $(PLUGIN)/plugin.json; \
	  jq -r '.metadata.description, .plugins[].description' .claude-plugin/marketplace.json; } | sort -u | wc -l); \
	l=$$(jq -c '[.homepage, .author, .license, .keywords]' $(PLUGIN)/.claude-plugin/plugin.json $(PLUGIN)/plugin.json | sort -u | wc -l); \
	if [ $$d -eq 1 ] && [ $$l -eq 1 ]; then echo "  ok  the Claude and OpenAI manifests describe the plugin alike"; \
	else echo "  x the manifests disagree: compare description, homepage, author, license, keywords"; exit 1; fi
	@# Eval JSON is hand-authored and hand-reviewed, so it must stay readable. A
	@# python json.dumps without ensure_ascii=False silently rewrites every em dash
	@# and accent as a \uXXXX escape, which is unreviewable prose.
	@if grep -rln '\\u[0-9a-fA-F]\{4\}' evals/skills/*/*.json 2>/dev/null; then \
	  echo "  x the file(s) above contain escaped unicode - rewrite with ensure_ascii=False"; \
	  exit 1; \
	else echo "  ok  eval json has no escaped unicode"; fi
	@# Registration: none of the validators above knows about marketplace.json, and an
	@# unregistered skill is installable by neither route.
	@fail=0; \
	for dir in $(PLUGIN)/skills/*/; do \
	  name=$$(basename "$$dir"); \
	  if ! grep -q "\"./skills/$$name\"" .claude-plugin/marketplace.json; then \
	    echo "  x $$name: not registered in .claude-plugin/marketplace.json"; fail=1; \
	  fi; \
	done; \
	if [ $$fail -eq 0 ]; then \
	  echo "  ok  every skill is registered in the marketplace"; \
	else exit 1; fi

lint: ## Lint the harness: shellcheck for shell, ruff for Python
	@# --external-sources lets shellcheck follow the dynamic `source "$$EVALS_LIB/..."`.
	@if command -v uv >/dev/null 2>&1; then \
	  uvx --quiet --from shellcheck-py shellcheck --severity=warning \
	    --external-sources --source-path=evals/lib \
	    evals/lib/assert.sh evals/skills/*/contract.sh evals/run-contract-tests.sh && \
	  uvx --quiet ruff check --select E,F,W,UP --line-length 130 \
	    evals/run-trigger-eval.py prompts/src/*.py && \
	  echo "  ok  shell and python lint clean"; \
	else echo "  ~ uv not found - skipping lint"; fi

test: ## Contract tests: do the OWID endpoints still match what the skills document?
	@./evals/run-contract-tests.sh $(SKILL)

triggers: ## Trigger evals: does the right skill fire? (needs the claude CLI, costs tokens)
	@# Cost scales as queries x RUNS x skills. While iterating on a description, pin
	@# SKILL and RUNS=1; use the defaults for a measurement you intend to record.
	@./evals/run-trigger-eval.py $(if $(SKILL),--skill $(SKILL),--all) \
	  $(if $(RUNS),--runs $(RUNS),) $(if $(MODEL),--model $(MODEL),) $(if $(EFFORT),--effort $(EFFORT),)

JOBS ?= 4

behaviour: ## Behaviour evals: what does the plugin change about what Claude does? (costs tokens)
	@# Grants are deliberately narrow. WebFetch to ourworldindata.org is all these
	@# cases need, and it is what makes the no-plugin arm a fair comparison: the
	@# baseline can reach the same site, so a positive delta is the skill's doing
	@# and not the tool grant's. Granting Bash would also pull in the OS sandbox,
	@# whose preconditions vary by machine.
	@# JUDGE=sonnet swaps the default small judge for a stronger one when an llm
	@# grader keeps failing an answer that reads as correct.
	@# Runs are independent claude sessions, so they parallelise; the CLI allows
	@# 1-8, and all of them share your rate limit. JOBS=1 if it starts throttling.
	@# --keep-temp keeps each run's trace.jsonl (its tool calls and final reply) at
	@# the tracePath in aggregate-result.json. The HTML report shows only verdicts,
	@# and reading why a grader failed needs the reply it failed on.
	@# The CLI reads cases only from inside the plugin folder, and refuses a link
	@# out of it, while evals/ stays outside so the directory never scans it. So
	@# each run evaluates a throwaway copy of the plugin with evals/ copied in, and
	@# writes its results back here. --trust-plugin answers the CLI's trust prompt,
	@# which would otherwise ask about every new temporary copy: the copy is always
	@# this worktree's own code.
	@stage=$$(mktemp -d) || exit 1; trap 'rm -rf "$$stage"' EXIT; \
	  out="$(CURDIR)/evals/results/$$(date +%Y-%m-%dT%H-%M-%S)"; \
	  cp -R $(PLUGIN)/. "$$stage/" && \
	  rsync -a --exclude /results evals/ "$$stage/evals/" && \
	  claude plugin eval "$$stage" -j $(JOBS) \
	  $(if $(CASE),--case $(CASE),) $(if $(TAG),--tag $(TAG),) $(if $(RUNS),--runs $(RUNS),) \
	  $(if $(JUDGE),--judge-model $(JUDGE),) $(if $(MODEL),--model $(MODEL),) \
	  --allow-tools "WebFetch(domain:ourworldindata.org)" --keep-temp --no-publish \
	  --trust-plugin --output-dir "$$out" --report "$$out/report.html"

install: ## Install this worktree as a plugin for Claude Code, Codex and the ChatGPT app
	@# Both CLIs read a local marketplace live, so both halves get this worktree,
	@# uncommitted edits included, and neither needs the branch pushed. That is the
	@# only way to try a branch at all: `claude plugin marketplace add` takes no
	@# ref, and for the ChatGPT app a local marketplace is what stands in for one.
	@if command -v claude >/dev/null 2>&1; then \
	  claude plugin marketplace remove owid-skills >/dev/null 2>&1 || true; \
	  claude plugin marketplace add "$(CURDIR)" >/dev/null && \
	  claude plugin install owid@owid-skills >/dev/null && \
	  echo "  ok  Claude Code: owid@owid-skills -> $(CURDIR)"; \
	else echo "  ~ claude CLI not found - skipping Claude Code"; fi
	@# BRANCH=<ref> swaps this half to GitHub, where a ref that was never pushed -
	@# or a typo - would otherwise install something else without saying so.
	@if ! command -v codex >/dev/null 2>&1; then \
	  echo "  ~ codex CLI not found - skipping Codex and the ChatGPT app"; \
	  echo "      install it from https://developers.openai.com/codex"; \
	else \
	  if [ -n "$(BRANCH)" ]; then \
	    remote=$$(git ls-remote --heads origin "$(BRANCH)" 2>/dev/null | cut -f1); \
	    [ -n "$$remote" ] || { \
	      echo "  x origin has no branch $(BRANCH) - push it first"; exit 1; }; \
	    local=$$(git rev-parse --verify --quiet "$(BRANCH)" || true); \
	    if [ -n "$$local" ] && [ "$$local" != "$$remote" ]; then \
	      echo "  x origin/$(BRANCH) is behind your local $(BRANCH) - push first, or"; \
	      echo "      Codex installs the older commit and reports success"; exit 1; \
	    fi; \
	    src="owid/skills at $(BRANCH)"; \
	  else src="$(CURDIR)"; fi; \
	  codex plugin remove owid@owid-skills >/dev/null 2>&1 || true; \
	  codex plugin marketplace remove owid-skills >/dev/null 2>&1 || true; \
	  codex plugin marketplace add $(if $(BRANCH),owid/skills --ref $(BRANCH),"$(CURDIR)") >/dev/null && \
	  codex plugin add owid@owid-skills >/dev/null && \
	  echo "  ok  Codex: owid@owid-skills -> $$src"; \
	fi
	@echo
	@echo "  Claude Code picks it up in the next session - /plugin shows it."
	@echo "  For the ChatGPT app: turn on Settings > Security and login > Developer mode,"
	@echo "  restart the desktop app, then install Our World in Data from Plugins."
	@echo "  To undo: claude plugin marketplace remove owid-skills"
	@echo "           codex plugin remove owid@owid-skills && codex plugin marketplace remove owid-skills"

zip: ## Package the plugin as an archive the Claude app can upload (ZIP=<path>)
	@# The app's "Upload a plugin" wants an archive with .claude-plugin/plugin.json
	@# at its root. The rest of this repo serves the other install routes: the Agent
	@# Plugins manifest is ChatGPT's, and a marketplace entry beside plugin.json is
	@# what makes Claude Code refuse to load the plugin - so ship neither.
	@# This is a snapshot of the worktree, which is the point: uploading is the only
	@# way to try a branch in the Claude app, whose marketplaces serve main.
	@# ZIP has to be absolute: the zip runs from the staging directory, so a
	@# relative path would be written there and deleted with it, while we print ok.
	@case "$(ZIP)" in /*) out="$(ZIP)";; *) out="$(CURDIR)/$(ZIP)";; esac; \
	  stage=$$(mktemp -d) && \
	  mkdir -p "$$stage/.claude-plugin" "$$(dirname "$$out")" && \
	  cp $(PLUGIN)/.claude-plugin/plugin.json "$$stage/.claude-plugin/" && \
	  cp -R $(PLUGIN)/skills "$$stage/skills" && \
	  rm -f "$$out" && \
	  (cd "$$stage" && zip -qr "$$out" . -x '*.DS_Store') && \
	  rm -rf "$$stage" && \
	  [ -f "$$out" ] || { echo "  x zip produced nothing at $$out"; exit 1; }; \
	  echo "  ok  $$out" && \
	  echo "      Customize > Plugins > + > Upload a plugin. Turn the installed owid" && \
	  echo "      plugin off first, or both answer the same prompts."

zip-openai: ## Package the plugin for OpenAI's Plugins Directory portal (OPENAI_ZIP=<path>, OPENAI_VERSION=<x.y.z>)
	@# The portal takes the Agent Plugins layout: plugin.json at the root, skills/,
	@# and the images the manifest names. The plugin folder ships no image (see the
	@# image check in validate), so the copy gets the icon and the two keys that
	@# name it. The portal also requires a version, which the repo leaves out on
	@# purpose (see AGENTS.md, Versioning), so only the copy gets one.
	@case "$(OPENAI_ZIP)" in /*) out="$(OPENAI_ZIP)";; *) out="$(CURDIR)/$(OPENAI_ZIP)";; esac; \
	  stage=$$(mktemp -d) && \
	  mkdir -p "$$(dirname "$$out")" "$$stage/assets" && \
	  cp -R $(PLUGIN)/skills "$$stage/" && \
	  cp $(ICON) "$$stage/assets/icon.png" && \
	  jq --arg v "$(OPENAI_VERSION)" \
	    '.version = $$v | .extensions["com.openai"].interface += {composerIcon: "./assets/icon.png", logo: "./assets/icon.png"}' \
	    $(PLUGIN)/plugin.json > "$$stage/plugin.json" && \
	  rm -f "$$out" && \
	  (cd "$$stage" && zip -qr "$$out" . -x '*.DS_Store') && \
	  rm -rf "$$stage" && \
	  [ -f "$$out" ] || { echo "  x zip produced nothing at $$out"; exit 1; }; \
	  echo "  ok  $$out (version $(OPENAI_VERSION))" && \
	  echo "      platform.openai.com/plugins > Upload new or existing plugin."; \
	  [ -z "$$(git status --porcelain -- $(PLUGIN) $(ICON))" ] || \
	    echo "  !   $(PLUGIN) or $(ICON) has uncommitted or untracked files, so a tag on HEAD would not match the upload."; \
	  echo "      Once it is accepted, record the submission, which closes the reminder issue:" && \
	  echo "      git tag -a openai-$(OPENAI_VERSION) -m \"Submitted to OpenAI's Plugins Directory as $(OPENAI_VERSION)\" $$(git rev-parse --short HEAD) && git push origin openai-$(OPENAI_VERSION)"

clean: ## Delete eval run outputs (evals/results/)
	@rm -rf evals/results
