# Privacy checks

Two checks keep private information out of TrailGood's history. Both are published by the **Esau History Privacy**
GitHub App from one protected job, `.github/workflows/history-privacy.yml`. They follow the ones in MadeGood.

| Check | Looks at | Fails when |
|---|---|---|
| `history-privacy` | Every new commit, tree, blob, annotated tag and branch/tag name, including files deleted again before the tip | A value on the operator's private denylist appears anywhere, in any letter case |
| `commit-privacy` | Author and committer of every new commit | An identity is not a GitHub noreply address or an approved bot, or the protected account uses anything but its own noreply |

They back up the local `git-privacy-guard` hooks, which stay the first line of defense: CI runs after GitHub already has
the push, so it blocks the merge but cannot retract a pushed branch. They also cover commits that never pass through
those hooks (GitHub web edits, cloud agents, bots).

They do not look for general secrets such as API keys, do not unpack compressed files, and do not read the contents of
submodules: MadeGood checks its own history.

## Denylist fingerprints

The denylist itself is never committed. `policy.json` holds, for each entry, its length and HMAC-SHA256 fingerprints of
the lower-cased value and of its first two bytes. The 256-bit key is the `history-privacy` environment secret
`HISTORY_PRIVACY_HMAC_KEY`, used only by this repository. The scanner recovers the two-byte prefixes in memory to find
candidate offsets and compares full values by HMAC only. A failure never prints the value, path or object ID.

Both checks fail when `policy.json` is missing or damaged. Only `history-privacy` gets the key, and it also fails when
the key is missing or does not match the policy. `commit-privacy` compares no fingerprints, so it is not given the key.

`baseline` in `policy.json` is an audited clean commit. Pull requests are scanned from the baseline to their head, so
earlier commits on a branch cannot hide behind a clean tip. Because a check run belongs to a commit, not a branch, a
pull request audit also checks the name of every branch and tag (and every annotated tag object) pointing at the same
head; a clean twin branch cannot overwrite a failure. Pushes to `main`, the daily run and a plain manual dispatch scan
every branch and tag in full, and `commit-privacy` then checks identities on all of them back to the baseline, since
unmerged branches become public if the repository does.

## Trust boundary

- `pull_request_target`, `push` to `main` and `schedule` run the workflow and scanner as they exist on `main`; the scanner
  is checked out at `github.workflow_sha`, never the pull request's head. A pull request that edits the scanner is audited
  by the current one.
- The `history-privacy` environment releases its secrets to `main` only. That limit is what protects a manual run
  (`workflow_dispatch`): someone can start one from another branch, which then uses that branch's copy of the workflow, but
  the environment refuses the job.
- Incoming objects are fetched into a fresh bare repository as data. Nothing is checked out, built or executed. Git
  subprocesses get no key or App token; only `git fetch` and `git ls-remote` get the job's read-only `GITHUB_TOKEN`,
  through Git's environment configuration, because this repository is private.
- `pull_request_target` runs on the base commit, so the job publishes both checks on the exact pull request head through
  the App. The rule on `main` must bind both checks to that App: a check with the same name from any other source, such
  as a workflow on a pull request branch, does not satisfy it.
- Each check is opened on the commit before its work starts, so a run that breaks off halfway cannot leave an older pass
  in place. If GitHub does not accept the new check at all (an outage, a bad App key), nothing can be recorded: the run is
  red, but an earlier result for that same commit stays. Run the audit again before you merge.

## Setup

In this order. GitHub creates a missing environment by itself, without any limits, the first time the workflow runs, so
create it before the workflow reaches `main`.

1. Install the Esau History Privacy App on this repository (checks: write, metadata: read).
2. Create the `history-privacy` environment with deployment branches limited to `main`.
3. Add the environment secret `HISTORY_PRIVACY_APP_PRIVATE_KEY` and the repository variable
   `HISTORY_PRIVACY_APP_CLIENT_ID`.
4. Make a key and `policy.json` as below, add the key as the environment secret `HISTORY_PRIVACY_HMAC_KEY`, and commit
   `policy.json` through a pull request.
5. After an App-published run passes on `main`, require `history-privacy` and `commit-privacy` from the App on `main`.

Never store these as repository or organization secrets: only the environment limits them to `main`.

Merge queues are not supported: candidates would never receive these checks.

## Changing the policy

- **Denylist entries:** make `policy.json` again with the current key and merge it. The secret stays as it is. Never commit
  plaintext values or unkeyed hashes.
- **Key rotation:** pull requests are audited with the policy on `main`, so the key there has to match until the new policy
  is merged. Keep this order:
  1. Make `policy.json` with the new key and open a pull request. Leave the secret alone; the checks pass with the old key.
  2. Merge it, then replace the secret right away. Every run in between fails.
  3. Audit `main` by hand: `gh workflow run history-privacy.yml --ref main`.
  4. Audit each open pull request that failed in between as described under "Auditing one commit by hand". Do not use
     "Re-run jobs" for these: it repeats the old run, which still reads the old policy.
- **Approved identities:** edit `PROTECTED_LOGINS`, `PUBLIC_DISPLAY_NAMES` or the bot tables in `commit_privacy.py`.
  Public handles only.

### 1. Load the key

Use one terminal for all of this, with command tracing off (`set +x`). Neither way shows the key or leaves it in the
shell history.

**For new denylist entries, use the current key.** Paste it from the password manager; nothing appears while you do. The
last line tests it against the policy on `main`, not a local copy. If that fails, it is the wrong key: stop there.

```sh
read -rs HISTORY_PRIVACY_HMAC_KEY && export HISTORY_PRIVACY_HMAC_KEY
git fetch origin main &&
python3 .github/privacy/history_privacy.py --repo . --head "$(git rev-parse origin/main)" \
  --policy <(git show origin/main:.github/privacy/policy.json)
```

**Only for the first setup or a key rotation, make a new one:**

```sh
export HISTORY_PRIVACY_HMAC_KEY="$(openssl rand -hex 32)"
printf %s "$HISTORY_PRIVACY_HMAC_KEY" | pbcopy   # paste it into the password manager, then copy something else
```

### 2. Make and check the policy

This reads the local denylist and writes only fingerprints. Run it at the root of an up-to-date checkout:

```sh
PYTHONPATH=.github/privacy python3 - <<'EOF'
import json, os, subprocess
from pathlib import Path
from history_privacy import POLICY_VERSION, fingerprint

key = bytes.fromhex(os.environ["HISTORY_PRIVACY_HMAC_KEY"])
lines = (Path.home() / ".config/git/privacy-denylist.txt").read_text(encoding="utf-8").splitlines()
values = [v.strip().encode("utf-8").lower() for v in lines if v.strip() and not v.lstrip().startswith("#")]
baseline = subprocess.check_output(["git", "rev-parse", "origin/main"], text=True).strip()
Path(".github/privacy/policy.json").write_text(json.dumps({
    "version": POLICY_VERSION, "baseline": baseline,
    "verification_digest": fingerprint(key, b"key", b"history-privacy-v1"),
    "identifiers": [{"length": len(v), "prefix_digest": fingerprint(key, b"prefix", v[:2]),
                     "digest": fingerprint(key, b"value", v)} for v in values]}, indent=2) + "\n")
EOF
```

Then audit the whole history with it. The baseline is only valid if this passes:

```sh
python3 .github/privacy/history_privacy.py --repo . --full --head "$(git rev-parse origin/main)"
```

### 3. Store a new key, and forget it

Skip the first line if you used the current key. For a new one, run it at the moment "Setup" or "Key rotation" says so:

```sh
printf %s "$HISTORY_PRIVACY_HMAC_KEY" | gh secret set HISTORY_PRIVACY_HMAC_KEY --env history-privacy
unset HISTORY_PRIVACY_HMAC_KEY
```

## Auditing one commit by hand

This starts a new run from `main`, with the policy that is there now, and publishes both checks on the pull request's
head. Use it after a key rotation, or when a run could not publish. That can happen on a pull request opened by
Dependabot, whose runs receive only Dependabot secrets.

**Since this repository is public, every new head of a pull request needs it.** GitHub blocks `pull_request_target` in
public repositories unless an Actions policy allows it, and the automatic run ends with "Startup failure". Until both
checks have passed on the head, `main` takes no merge:

```sh
gh workflow run history-privacy.yml --ref main -f audit_head="$(gh pr view <number> --json headRefOid --jq .headRefOid)"
```

## Tests

```sh
python3 -m unittest discover -s .github/privacy -p 'test_*.py'
```

They use synthetic identifiers and throwaway repositories, need no key, and run in `privacy-tests.yml` on changes to
these files or any workflow.
