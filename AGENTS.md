# Repository guide for agents

This repository publishes **agent skills for working with Our World in Data** (see [README.md](README.md)). The folder `plugins/owid/` is a plugin named `owid` that bundles every skill under its `skills/`, with a manifest for each ecosystem so one commit serves both:

- `plugins/owid/.claude-plugin/plugin.json` — Claude's plugin manifest, listed from `.claude-plugin/marketplace.json` at the root.
- `plugins/owid/plugin.json` — the vendor-neutral [Agent Plugins](https://agent-plugins.org/) format, which ChatGPT and Codex read, listed from `.agents/plugins/marketplace.json`.

**Only `plugins/owid/` ships, and it is all Claude's plugin directory scans.** Everything else at the root (the Makefile, evals, workflows, prompts) is tooling. Keep it out of the plugin folder: the directory's automatic checks read every file in it, and a test script or CI job there gets held for review as if users ran it. That is why `plugins/owid/` is a subfolder rather than the repo root. The repository root's `README.md` is the one the directory listing shows, since the plugin folder has none of its own.

Today there is one skill, `owid`, structured as a short `SKILL.md` plus a
`references/` directory the agent reads on demand. That is deliberate: the
tasks people bring to OWID (find a chart, get its data, check a number, embed
it) share one workflow and two endpoints, and one skill with a broad trigger
routes better than several narrow ones competing for the same prompt.

## Structure

```
FAQ.md                            # common user and contributor questions
Makefile                          # entry points: make validate / lint / install / test / triggers / behaviour
.claude-plugin/marketplace.json   # Claude Code marketplace: points at plugins/owid
.agents/plugins/                  # repo-scoped catalog: lets ChatGPT/Codex install from the repo
plugins/owid/                     # the plugin: everything that ships, and nothing else
├── skills/owid/SKILL.md          # the workflow and the rules (~150 lines, always loaded)
├── skills/owid/references/*.md   # one file per endpoint or topic, read when needed
├── .claude-plugin/plugin.json    # the plugin's Claude manifest; `claude plugin eval` needs it
└── plugin.json                   # Agent Plugins manifest (ChatGPT, Codex)
assets/icon.png                   # the listing icon, kept out of the plugin; only `make zip-openai` ships it
evals/skills/<skill-name>/        # that skill's test cases and fixtures
evals/                            # shared eval harness + playbook (evals/README.md)
prompts/                          # tool-agnostic synthetic prompt library (prompts/README.md)
```

**Everything under `plugins/owid/skills/<skill-name>/` ships to every user.** A skill
directory is copied recursively into users' projects by the cross-agent
installer, which has no ignore mechanism. Put only `SKILL.md` and the
`references/`, `scripts/` or `assets/` the skill genuinely needs there, and no
images or fonts: Claude's directory refuses them (see Versioning), and `make
validate` fails on them. Evals live in a sibling `evals/skills/<skill-name>/` for
exactly this reason; see
[evals/README.md](evals/README.md).

## Changing the skill

- **`SKILL.md` is the context budget.** It is loaded whole whenever the skill
  triggers, so it holds the workflow, the hard rules, the quick reference and
  the traps, and nothing an agent only needs sometimes. Aim to keep it near its
  current length; move detail into a reference.
- **References are the documentation.** Each file under `references/` covers
  one endpoint or topic exhaustively: every parameter, the response shape,
  recipes, traps. `SKILL.md` names the reference to read for each kind of task.
  Link between references with relative links; `make validate` checks they
  resolve.
- **The `description` field decides when the skill fires.** It is the only
  thing an agent sees before choosing to load the skill. Keep it about *what
  the skill does and when to use it*, under 1024 characters. After changing it,
  re-run the trigger eval (`make triggers`).
- **Every claim about the API should have a contract test.** The skill is
  documentation over live endpoints, and it rots when the API changes, not when
  the prose gets worse. Add a check to `evals/skills/owid/contract.sh` when you
  document a new parameter, endpoint or behaviour, and use the `doc_contains`
  helper to pin the documentation to it.
- **Public endpoints, and no prescribed tools.** Skills must rely on public OWID
  endpoints, and must document them as URLs rather than as commands. Naming a
  tool assumes something about the reader's environment that we have no business
  assuming: people reach this API from a shell, from Python, from R, from a
  notebook, on machines where `jq` was never installed. The repository's own
  tests may use whatever they like; the shipped skill may not. Do **not** add
  anything that requires OWID-internal infrastructure or credentials; this
  repository is public.
- **Keep responses out of context.** Instruct agents to narrow a request with
  `country=` and `time=` and read only the fields they need, rather than pulling
  a large payload into context. Do not tell them which tool to do that with.

## Adding a skill

Prefer extending `owid` with a reference over adding a sibling skill: two
skills with overlapping triggers steal each other's traffic. If a genuinely
separate skill is warranted:

1. Create `plugins/owid/skills/<skill-name>/SKILL.md` with YAML frontmatter. The `name` field **must** match the directory name.
2. **Register it** in the `skills` array of the `owid` plugin in `.claude-plugin/marketplace.json` (paths there are relative to `plugins/owid/`). Without this it is not installable via the marketplace. `plugins/owid/plugin.json` needs no edit — the Agent Plugins format discovers everything under the plugin's `skills/`, and a `skills` declaration there is ignored for packages that have a root manifest.
3. Add `evals/skills/<skill-name>/` with at least a `contract.sh` and a `triggers.json`, and add `expected_skill` negatives to the sibling's `triggers.json` so misrouting is measured.

## Versioning

Plugins here are intentionally **versionless**: `.claude-plugin/marketplace.json`, `plugins/owid/.claude-plugin/plugin.json`, `plugins/owid/plugin.json` and the plugin entries carry no `version` field, so every commit to `main` is a new release and update mechanisms pick it up automatically. Do not add version fields back — `version` is optional in the Agent Plugins schema, hosts that need one fall back to `1.0.0`, and `make validate` warning about the missing version is the convention working, not a defect to fix.

The plugin is also submitted to both public directories, which treat releases differently:

- **Claude's plugin directory** tracks `main` and scans each new commit, so a merge reaches it like any other install route. The submission's plugin path is `plugins/owid`, so that is the only folder whose files it scans. The root README is checked against the directory policy too: a line there saying Anthropic reviewed, approved or verified the plugin gets the version refused, and `make validate` does not catch it. The listing is read from `plugins/owid/.claude-plugin/plugin.json` and the root README. `make validate` runs the subset of the directory's checks that `claude plugin validate --profile directory` knows; the directory also runs a safety scan and policy review that only it can, which is why a finding can still appear after a merge. The plugin ships no image or font and its manifest names no `icon`: the directory refuses images it can't check unless they are unchanged from the live version, and custom icons are for Verified organisations, while OWID's is Community. The icon waits in `assets/icon.png`. To restore it, someone proves `ourworldindata.org` with a DNS TXT record in the directory portal and requests Verified; then it goes back as `plugins/owid/.claude-plugin/icon.png` with `"icon": "./.claude-plugin/icon.png"` in Claude's manifest, and `make validate`'s two image checks change to allow exactly that file and key.
- **OpenAI's Plugins Directory** (ChatGPT and Codex) is a snapshot. Each update is a new upload through the portal at platform.openai.com/plugins, with release notes and another review; nothing in this repo triggers it. Resubmit when the skill changes meaningfully, not after every merge. Each submission is marked by an `openai-<version>` tag on the commit it was built from, and while the plugin on `main` differs from the newest tag, the `openai-directory-reminder` workflow keeps an issue labelled `openai-directory` open that lists the changes. It blocks nothing: resubmit and push the tag, or close the issue. `make zip-openai` builds the upload: the Agent Plugins layout, with the `version` the portal requires, and the icon from `assets/icon.png` with the `composerIcon` and `logo` keys that name it, added to the copy only, so the repo stays versionless and the plugin folder imageless. Installs from the repo's own marketplace read `plugins/owid/plugin.json` live, so they show a generic icon until the icon can return to the plugin. The listing text and links come from `extensions.com.openai.interface` in `plugins/owid/plugin.json`, whose `shortDescription` is the 30-character subtitle. Submitting for the OWID organization needs the Apps Management Write role. The portal also requires `interface.short_description` in the skill's `agents/openai.yaml`, which `make validate` checks.

## Testing

Run `make` for the full list. The two you need most:

- `make validate` — four checks with distinct jobs: spec conformance via
  `skills-ref`, the reference validator the [Agent Skills
  spec](https://agentskills.io/specification) recommends (agent-agnostic, so it
  covers Codex/Gemini/Cursor users too); the Claude marketplace manifest via
  `claude plugin validate`, and the plugin folder against the plugin
  directory's profile; `plugin.json` against the published Agent Plugins
  schema, which no CLI here looks at; that every skill is registered in
  `.claude-plugin/marketplace.json` and that no skill file references eval
  files, which none of the validators knows about; and that every relative link
  inside the plugin's `skills/` resolves. Run the make target rather than any single CLI —
  none of them subsumes another.
- `make test` — the contract tests. These check that the OWID endpoints and
  response shapes the skill documents still match what the API returns, which
  is the way this skill is most likely to break. This is what CI runs.

For a single session without installing anything, load the plugin directly:
`claude --debug --plugin-dir plugins/owid`

`make install` installs it properly, into Claude Code and into Codex - which is
also where the ChatGPT desktop app looks. Both CLIs take a local marketplace and
read it live, so both halves install this worktree, uncommitted edits included,
and neither needs the branch pushed. That is also the only way to try a branch:
`claude plugin marketplace add` takes a URL, a path or a GitHub repo but no ref,
and for the ChatGPT app a local marketplace is what stands in for one (Codex
reads the repo's own `.agents/plugins/marketplace.json`). `BRANCH=<ref>` swaps
the Codex half to GitHub, behind a `git ls-remote` gate, for checking what is
actually published.

The ChatGPT app has its own, shorter route that needs neither: **Plugins → Add
marketplace** takes a repo *and a branch*, so a pushed branch installs there
without the CLI at all. `make install` remains the way to try uncommitted edits.

Both halves clear their own marketplace entry first, because `marketplace add`
refuses to re-point an existing marketplace at a different source. `claude
plugin list` and `codex plugin list` show what resolved; an installed plugin
shadows a same-named one synced from claude.ai, so the local one is what a
session loads.

The Claude app takes neither route: its marketplaces serve a repo's default
branch, and it has no local-path option, so a branch reaches it only as an
upload. `make zip` writes an archive of the plugin - `.claude-plugin/plugin.json`
and `skills/`, nothing else - to `~/Downloads`, for Customize > Plugins > + >
Upload a plugin. Turn the installed `owid` plugin off while testing one, or both
answer the same prompts. There is no ChatGPT equivalent to build: ChatGPT
installs from marketplaces only, never from an archive, which is what `make
install` covers.

A plugin that installs but reports `failed to load` is usually a manifest
conflict: `strict: false` in the marketplace entry makes it the whole definition
of the plugin's components, which the `plugin.json` beside it contradicts.
`make validate` checks for that, because neither validator does and the error
only appears at install time.

For live edits rather than a pushed branch, point a personal marketplace
(`~/.agents/plugins/marketplace.json`, whose paths are relative to `$HOME`) at a
worktree's `plugins/owid` folder, not at the worktree root.

## Evals

Each skill has an `evals/skills/<skill-name>/` directory holding its test inputs; the
shared harness and the playbook live in [evals/README.md](evals/README.md). Two
rules, both enforced by `make validate`:

- **Commit inputs, not outputs.** Test cases and fixtures are source. Everything
  a run produces goes to `evals/results/`, which is gitignored.
- **Never reference eval files from a skill.** Skills that route to their own
  evals spend the user's context budget on test prose. This is the only path by
  which eval content could reach an agent's context, so it is a hard check
  rather than a convention, and it covers `references/` as well as `SKILL.md`.

When you change the skill's `description`, re-run its trigger eval
(`make triggers`).

When you change what the skill *teaches*, run its behaviour cases
(`make behaviour CASE=<name>`). These run the plugin against a real prompt and
again with no plugin at all, and report the difference. A case that scores the
same both ways is measuring nothing — see
[evals/README.md](evals/README.md#the-baseline-arm-is-the-whole-point) before
writing one, because that trap catches almost every first attempt.

**When you run behaviour evals for a PR, always put the report in the PR.**
Each run writes a self-contained `report.html` under `evals/results/`, which is
gitignored and invisible to reviewers. Publish it as a Claude artifact and link
it from the PR description under an `## Eval report` heading (not "Verified").
Artifacts are private by default, so remind whoever ran the evals to share it
before review.

The report itself is long and lists only verdicts, so the section must also say
what it means. Give per-case scores with and without the plugin, then a
qualitative read of the runs: open each run's `trace.jsonl` (its path is
`tracePath` in the run's `aggregate-result.json`) and say what the agent actually
did in each arm, why each failing grader failed, and whether that is the skill
falling short or the case being wrong: a grader too literal to accept a correct
answer, or a tool grant that stopped the agent. Fix a broken case before
reporting its numbers.
