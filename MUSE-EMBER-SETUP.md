# Task for the Hermes agent on this laptop — add Meta Muse Ember 1.1 with a safe output cap

**Read this whole file first, then execute the steps in order.** Every step has a verification gate; do not continue past a failed gate — stop and report.

Written 2026-12-13 on `DESKTOP-549UD4V` (Hermes `NousResearch.HermesBundled` 2026.8299.1770.0, provider `openrouter`). Adapt version numbers/paths if this laptop runs a different build.

---

## 0. What this achieves, and the safety rules

Two independent changes:

1. **Model availability** — `meta/muse-ember-1.1:free` (Meta's Muse Ember 1.1, 1M context, tools, free tier) is in the OpenRouter picker for every agent/profile on this machine.
2. **Output headroom** — a small provider plugin that makes Hermes send an explicit `max_tokens: 65536` **only** for that model, so the model's reasoning tokens (~120–400 per answer) can never starve the visible reply.

Hard rules:

- **Never hand-edit `config.yaml`.** Use `hermes config set` / `hermes config get`. A stray indent corrupts the file and breaks the running gateway.
- **Scan before you write:** every path below is verified with a read-back command. A step without a gate is not done.
- **Additive only.** Nothing here deletes or rewrites existing skills/plugins/config values. Back up files before modifying them.
- **Do not restart anything until Step 5**, and never restart mid-turn. The plugin is inert until the gateway restarts.
- **Report exactly what you observed**, not what you intended: command output, counts, and the failing step if any.

---

## 1. Preconditions (verify, do not assume)

```bash
hermes --version
hermes config get model.provider
hermes config get model.default
hermes config get plugins.isolation        # must be "in_process" for the plugin patch to apply
```

- Hermes home on Windows: `%LOCALAPPDATA%\hermes` → in bash `"$LOCALAPPDATA/hermes"`.
- Profiles (each has its own `config.yaml`, `skills/`, `plugins/`): `"$LOCALAPPDATA/hermes/profiles/<name>/"`.
- `OPENROUTER_API_KEY` must exist in `"$LOCALAPPDATA/hermes/.env"`. Never print its value.
- Internet must be up. Test: `curl -s -o /dev/null -w '%{http_code}' https://openrouter.ai/api/v1/models` → `200`.

If `plugins.isolation` is anything other than `in_process`, **stop** — the patch would run in the plugin-host process and not reach the transport. Report it instead of improvising.

---

## 2. Confirm the model exists and is listable

```bash
PAYLOAD=$(ls -d "/c/Program Files/WindowsApps/NousResearch.HermesBundled_"*/app/resources/agent-payload 2>/dev/null | tail -1)
PYBIN=$(ls "$PAYLOAD"/tools/python-3.*-win32-x64/python.exe 2>/dev/null | tail -1)
test -n "$PYBIN" || PYBIN=$(command -v python)   # pip-installed Hermes
OUT="$LOCALAPPDATA/hermes/cache/scratch/or_models.json"
curl -s https://openrouter.ai/api/v1/models -o "$OUT"
"$PYBIN" -c "
import json,sys
d=json.load(open(sys.argv[1]))['data']
m=[x for x in d if x['id']=='meta/muse-ember-1.1:free']
print('found:', bool(m))
if m:
    m=m[0];print('ctx',m['context_length']);print('modality',m['architecture']['modality'])
    print('tools', 'tools' in (m.get('supported_parameters') or []))
" "$OUT"
```

**Gate:** `found: True`, `tools True`, `output_modalities` contains `text`. If not, the model was withdrawn — stop and report.

---

## 3. Put the model in the picker (manifest override)

The picker list is *derived*: curated manifest ∩ OpenRouter's live catalog, filtered to models advertising `tools`. The curated manifest does not contain Ember 1.1, so it must be added through the supported override — a local JSON file whose path is registered per profile.

### 3a. Check for an existing override on each home

```bash
for H in "$LOCALAPPDATA/hermes" "$LOCALAPPDATA"/hermes/profiles/*/; do
  echo "== $H"; HERMES_HOME="$H" hermes config get model_catalog.providers.openrouter.url 2>&1 | tail -2
done
```

- **If every home prints the same `file:///…/openrouter-manifest-local.json`** → go to 3b and edit that file.
- **If a home prints "Config key not set"** → that profile has no override; you will set one in 3d.
- **If homes point at different files** → edit each file separately; do not unify them without the user's go-ahead.

### 3b. Back up, then append the model (keep every existing entry)

Use the file the configs point at. If none exists, build one from the on-disk manifest cache:

```bash
SRC="$LOCALAPPDATA/hermes/cache/model_catalog.json"      # created after Hermes has run once
DST="$LOCALAPPDATA/hermes/openrouter-manifest-local.json"
test -f "$DST" || { test -f "$SRC" && cp "$SRC" "$DST" || { echo "no manifest cache yet - start Hermes once, then rerun"; exit 1; }; }
cp "$DST" "$DST.bak-$(date +%Y%m%dT%H%M%SZ)"
```

Append with a script that never reorders or drops entries:

```bash
python - "$DST" <<'PY'
import json,sys
p=sys.argv[1]; target="meta/muse-ember-1.1:free"
j=json.load(open(p,encoding="utf-8"))
block=j.setdefault("providers",{}).setdefault("openrouter",{})
models=block.setdefault("models",[])
ids=[m.get("id") for m in models]
before=len(models)
if target not in ids:
    models.append({"id":target,"description":"Meta: Muse Ember 1.1 (free) - 1M context, tools, text+image+video/audio input"})
open(p,"w",encoding="utf-8").write(json.dumps(j,indent=2,ensure_ascii=False)+"\n")
j2=json.load(open(p,encoding="utf-8"))
assert target in [m.get("id") for m in j2["providers"]["openrouter"]["models"]]
print("models:",before,"->",len(j2["providers"]["openrouter"]["models"]))
print("other providers preserved:",sorted(j2["providers"]))
PY
```

**Gate:** `models: N -> N+1` (or `N -> N` if it was already present) and `other providers preserved` still lists every provider that was there before (`openrouter`, `nous`, …).

### 3c. Register the override on homes that lack it

```bash
H="$LOCALAPPDATA/hermes/profiles/<name>"
HERMES_HOME="$H" hermes config set model_catalog.providers.openrouter.url "file:///C:/Users/<user>/AppData/Local/hermes/openrouter-manifest-local.json"
HERMES_HOME="$H" hermes config get model_catalog.providers.openrouter.url   # gate: prints the URL
```

Use `HERMES_HOME=<profile dir>`. **`HERMES_PROFILE` does not redirect config writes** — it silently writes the default `config.yaml`.

> Trade-off to tell the user: while this override is set, that provider's curated list is pinned to this file. Models the remote manifest adds later will not appear until this file is updated.

### 3d. Verify the catalog really resolves it (fresh process)

```bash
PAYLOAD=$(ls -d "/c/Program Files/WindowsApps/NousResearch.HermesBundled_"*/app/resources/agent-payload 2>/dev/null | tail -1)
PYBIN=$(ls "$PAYLOAD"/tools/python-3.*-win32-x64/python.exe 2>/dev/null | tail -1)
test -n "$PAYLOAD" && test -n "$PYBIN" || { echo "payload python not found - stop and report"; exit 1; }
export PAYLOAD PYBIN
HERMES_HOME="$LOCALAPPDATA/hermes" "$PYBIN" - <<'PY'
import os,sys
P=os.environ["PAYLOAD"];sys.path[:0]=[os.path.join(P,"venv","Lib","site-packages"),os.path.join(P,"hermes-agent")]
from hermes_cli.models import fetch_openrouter_models
ids=[r[0] if isinstance(r,(tuple,list)) else (r.get("id") if isinstance(r,dict) else str(r)) for r in fetch_openrouter_models(force_refresh=True)]
print("count:",len(ids));print("target:", "meta/muse-ember-1.1:free" in ids)
PY
```

(Run it with `PAYLOAD="$PAYLOAD"` exported.) **Gate:** `target: True` and `count` comparable to the number of `openrouter` entries in the manifest — a count of 1–2 means the override replaced the whole list and must be undone (see §7).

If Hermes is pip-installed rather than bundled, skip the payload path and run the same snippet with the interpreter that has `hermes_cli` on its path (`python -c "import hermes_cli,sys;print(hermes_cli.__file__)"`).

---

## 4. Install the output-cap plugin (every profile home)

Hermes deliberately sends **no** `max_tokens` on OpenAI-compatible routes — `model.max_tokens`, `HERMES_MAX_TOKENS` and `model_overrides.*.max_output_tokens` are ignored. The supported lever is the provider-profile hook `ProviderProfile.get_max_tokens(model)`, which the chat-completions transport consults only when the user set none.

Create `plugins/model-providers/muse-ember-cap/` in **each** home (`$LOCALAPPDATA/hermes` and every `profiles/<name>/`) with these two files, byte-for-byte (replace `<user>` in the `author:` line).

`plugin.yaml`:

```yaml
name: muse-ember-cap
kind: model-provider
version: 1.0.0
description: Explicit output-token headroom for Meta Muse Ember 1.1 on OpenRouter (Hermes sends no max_tokens by default)
author: Hermes Agent for <user>
```

`__init__.py`:

```python
"""Explicit ``max_tokens`` headroom for Meta Muse Ember 1.1 on OpenRouter.

Hermes deliberately sends no ``max_tokens`` on OpenAI-compatible routes (docs:
"Hermes no longer reads model.max_tokens, HERMES_MAX_TOKENS, provider output-cap
settings ... Their server defaults apply"), so ``model.max_tokens`` in config.yaml
is a dead key. This plugin uses the one supported hook instead:
``ProviderProfile.get_max_tokens(model)``, which the chat-completions transport
consults ONLY when the user has not set an explicit max_tokens.

Scope is deliberately narrow:
  * provider must be ``openrouter``;
  * model must be a Muse Ember 1.1 id (``meta/muse-ember-1.1`` and its
    ``:free`` / date-stamped spellings).

Every other provider and model falls straight through to the untouched original
method, and the module never raises at import — a broken plugin must not break
provider discovery.

Default cap: 65536 output tokens (the free Meta endpoint's own ceiling, measured:
65,719 tokens before ``native_finish_reason=max_output_tokens``), so behaviour is
unchanged but the budget is explicit and adjustable.

Override without editing code: ``HERMES_EMBER_MAX_TOKENS`` (positive integer).

Rollback: delete this directory and restart Hermes.
"""

from __future__ import annotations

import logging
import os
import re

logger = logging.getLogger(__name__)

PLUGIN_VERSION = "1.0.0"
DEFAULT_CAP = 65536
ENV_VAR = "HERMES_EMBER_MAX_TOKENS"
_PATCH_FLAG = "_hermes_muse_ember_cap_installed"
_MODEL_RE = re.compile(r"muse[-_]ember[-_]?1[._-]1", re.IGNORECASE)


def _configured_cap() -> int:
    """Cap from the environment, else DEFAULT_CAP. Never raises."""
    raw = (os.environ.get(ENV_VAR) or "").strip()
    if not raw:
        return DEFAULT_CAP
    try:
        value = int(raw)
    except (TypeError, ValueError):
        logger.warning("%s=%r is not an integer; using %d", ENV_VAR, raw, DEFAULT_CAP)
        return DEFAULT_CAP
    if value <= 0:
        logger.warning("%s=%r must be positive; using %d", ENV_VAR, raw, DEFAULT_CAP)
        return DEFAULT_CAP
    return value


def _is_target(provider_name: str, model: str | None) -> bool:
    if provider_name != "openrouter" or not model:
        return False
    return bool(_MODEL_RE.search(str(model)))


def _install() -> None:
    from providers.base import ProviderProfile

    if getattr(ProviderProfile, _PATCH_FLAG, False):
        return  # already installed in this process (idempotent)

    original = ProviderProfile.get_max_tokens

    def get_max_tokens(self, model: str | None = None) -> int | None:
        try:
            if _is_target(getattr(self, "name", "") or "", model):
                return _configured_cap()
        except Exception:  # noqa: BLE001 - the guard must never break a provider
            pass
        return original(self, model)

    get_max_tokens.__doc__ = original.__doc__
    ProviderProfile.get_max_tokens = get_max_tokens
    setattr(ProviderProfile, _PATCH_FLAG, True)
    logger.debug("muse-ember-cap %s installed (cap=%d)", PLUGIN_VERSION, _configured_cap())


try:
    _install()
except Exception as exc:  # noqa: BLE001 - plugin import must never fail discovery
    logger.warning("muse-ember-cap disabled (install failed): %s", exc)
```

Why this shape, so you can reason about it: the patch sits on the base class and is guarded by provider name + model id, so it is order-independent (user plugins scan alphabetically *before* bundled ones, so an import-time `get_provider_profile()` lookup would race); it delegates to the captured original for every other provider/model; and the import is wrapped so a broken plugin can never break discovery.

**Gate:** `hermes plugins list` shows `muse-ember-cap … enabled … user` in every home, and `hermes plugins list` still lists the other providers' plugins.

---

## 5. Verify, then restart

### 5a. Hook behaviour (fresh process, per home)

```bash
PAYLOAD=$(ls -d "/c/Program Files/WindowsApps/NousResearch.HermesBundled_"*/app/resources/agent-payload 2>/dev/null | tail -1)
PYBIN=$(ls "$PAYLOAD"/tools/python-3.*-win32-x64/python.exe 2>/dev/null | tail -1)
test -n "$PAYLOAD" && test -n "$PYBIN" || { echo "payload python not found - stop and report"; exit 1; }
export PAYLOAD PYBIN
HERMES_HOME="$LOCALAPPDATA/hermes" "$PYBIN" - <<'PY'
import os,sys,types
P=os.environ["PAYLOAD"];sys.path[:0]=[os.path.join(P,"venv","Lib","site-packages"),os.path.join(P,"hermes-agent")]
from providers import get_provider_profile
from providers.base import ProviderProfile
from agent.transports.chat_completions import _apply_max_tokens
p=get_provider_profile("openrouter")
print("flag:",getattr(ProviderProfile,"_hermes_muse_ember_cap_installed",False))
for mid in ("meta/muse-ember-1.1:free","meta/muse-ember-1.1","deepseek/deepseek-v4.1-flash-1017",None):
    print(mid,"->",p.get_max_tokens(mid))
sent={};_apply_max_tokens(sent,"meta/muse-ember-1.1:free",None,{},types.SimpleNamespace(max_tokens_param="max_tokens"),profile_max=p.get_max_tokens("meta/muse-ember-1.1:free"))
print("request kwargs:",sent)
PY
```

**Gate:** `flag: True`; Ember ids → `65536`; DeepSeek and `None` → `None`; `request kwargs: {'max_tokens': 65536}`. Repeat for each profile home — every one must match.

### 5b. The provider accepts that cap

```bash
set -a; . <(grep -E '^OPENROUTER_API_KEY=' "$LOCALAPPDATA/hermes/.env"); set +a
curl -s -w '\nHTTP=%{http_code}\n' https://openrouter.ai/api/v1/chat/completions \
  -H "Authorization: Bearer $OPENROUTER_API_KEY" -H "Content-Type: application/json" \
  -d '{"model":"meta/muse-ember-1.1:free","messages":[{"role":"user","content":"Reply with exactly: ok"}],"max_tokens":65536}'
```

**Gate:** `HTTP=200`, `finish_reason: "stop"`, the answer is not empty.

### 5c. Restart once, at the end

```bash
hermes gateway restart
sleep 15
hermes gateway status          # gate: "Gateway process running (PID: …)"
hermes plugins list | grep -i muse-ember-cap
```

Do this only when the user is not mid-conversation — it drops the desktop backend for a few seconds. Note the old and new PIDs and report them.

---

## 6. Rollback (no data loss)

- **Plugin:** delete the `muse-ember-cap` folder from every home, then restart. The base hook reverts to its original behaviour.
- **Catalog:** delete the appended entry, or restore the `*.bak-<timestamp>` copy; or `hermes config unset model_catalog.providers.openrouter.url` (then restart) to return to the shared curated manifest.
- Nothing here touches skills, sessions, memory or credentials.

---

## 7. Reference facts (use these instead of guessing)

**OpenRouter free-tier limits** (`:free` model ids):
- **20 requests/minute**.
- **Daily:** 50 requests/day on an unfunded account, **1,000/day** once the account has bought ≥ $10 lifetime credits. Failed attempts count.
- Live quota, no guessing: `GET https://openrouter.ai/api/v1/key` returns `is_free_tier` and `free_model_daily_requests {used, limit, remaining}` for the current UTC day. Never echo the key.
- Keep concurrent Ember calls under ~10 so a subagent burst doesn't trip the 20/min window.

**Output budget:**
- The free Meta endpoint's own ceiling measured **65,719** completion tokens (`native_finish_reason: max_output_tokens`), so 65536 is behaviour-neutral but explicit.
- Model maxima: 524,288 (Google route) / 943,718 (Meta route) completion tokens; 1,048,576 context.
- Change the cap without editing code: `HERMES_EMBER_MAX_TOKENS=<int>` (positive). Invalid values fall back to 65536 with a warning.
- **Do not** write `model.max_tokens` — Hermes ignores it.

**Known traps hit while doing this on the source machine:**
- The bundled `venv/Scripts/python.exe` is a shim pointing at a build-time path and fails; use `tools/python-3.*-win32-x64/python.exe` with both `venv/Lib/site-packages` and `hermes-agent` on `sys.path`.
- `HERMES_PROFILE` does not redirect `hermes config set`; use `HERMES_HOME=<profile dir>`.
- Bash on Windows eats PowerShell `$_` and `$p`; write `.ps1` files and call them with `-File` instead of inlining.
- `fetch_openrouter_models(force_refresh=True)` returns a list of **tuples** `(id, description)`, not dicts.

---

## 8. Report back (exact format)

When finished, report:

1. Hermes version + `model.provider` seen in §1.
2. Model presence check (§2) — `found / tools`.
3. Manifest path(s) used, model count before → after, and the list of preserved provider blocks (§3b).
4. Which homes got the override key, and `hermes config get` output for each (§3c).
5. Fresh-process catalog probe result per home: `count`, `target` (§3d).
6. Plugin hook probe per home: the four model lookups + request kwargs (§5a).
7. Live call result: HTTP code, finish reason (§5b).
8. Old/new gateway PIDs after the restart (§5c).
9. Anything that failed, verbatim, with the step number.
