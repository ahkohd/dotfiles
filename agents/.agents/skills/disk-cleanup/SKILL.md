---
name: disk-cleanup
description: Free disk space safely on moonstead's thin pool, its containers and boxes, or any Linux dev machine, with ms-tidy and container trims. Use when a disk or pool fills up, to find what takes space, or to add or change cleanup rules.
---

# Disk cleanup

Free space without anyone losing work. A clean that deletes the wrong thing costs far more than the space it frees, so the rules below decide what goes, not how full the disk is.

## Rules for you

- Clean through the tools below, not with your own `rm`, `git clean`, `docker system prune` or `docker volume prune`. The tools re-check each item just before deleting it.
- You may clean `junk` and `cold` items when the user asked you to free space. Everything else needs the owner's OK for those exact items: `warm`, `review`, Docker volumes, LVM snapshots and old logical volumes, other people's data.
- Ask before anything that keeps acting after you leave or changes how cleanup decides:
  - enabling, disabling or rescheduling the timers;
  - raising `--max-tier`;
  - editing `/etc/ms-tidy/` on moonstead;
  - adding a rule.
- Never pass `--max-tier warm` on a timer.
- Say what was freed, what was skipped and why, and what still needs a decision. Quote sizes from the tool's output; don't estimate them.

## Tiers

Lowest regret first. The weekly and guard runs clean `junk` and `cold` only.

| Tier | Meaning | Cleaned |
|---|---|---|
| junk | Nothing to rebuild: download caches, apt and pacman caches, journals over 1 GB, dangling Docker images | Automatically |
| cold | Rebuildable and unused longer than the rule allows: Rust `target` after 14 days, `node_modules` after 30, Docker build cache after 7 | Automatically |
| warm | Rebuildable but used recently, or unused Docker images over 30 days | Only with the owner's OK |
| hot | A process works in it now, or its tool is running | Never |
| review | May hold real work | Never; reported for a person |
| protected | Thread storage, Docker and containerd data, databases, `.ssh`, `.gnupg`, anything containing `.git` | Never |

Rules for generic names need a marker. A `target` folder counts only beside a `Cargo.toml` or holding `CACHEDIR.TAG`. A `node_modules` folder counts only beside a `package.json`. Cleanup looks only in development folders (`/root`, `/home` and `/workspace`). It skips `/srv`, `/opt` and `/data`, which hold deployed services that need their folders to restart.

Folder age is a poor signal for installed software. A tool used every day never writes to its own folder, so it looks unused. The build-folder rules therefore skip any path through a hidden folder (`~/.npm-packages`, `~/.pi`, `~/.bb/plugins`, `~/.vscode-server` and so on), global npm prefixes (`*/lib/node_modules/*`) and SDKs such as `emsdk`. The exceptions are BB worktrees and the npx cache, which are only build output. Keep that distinction when adding rules.

These stay report-only because they may hold real work, or their age does not show whether they are still used:
- thread storage
- Python venvs
- BB worktrees
- `/tmp` and `/var/tmp`
- agent transcripts
- rustup toolchains
- the pnpm store
- Playwright browsers
- Docker volumes

## moonstead

moonstead is the Proxmox host where most boxes and containers run, including GPU training. Its guests share one LVM thin pool, `pve/data`, about 7.1 TiB. The pool cannot grow: the volume group has almost no free space, and the second NVMe holds backups. If the pool fills, every guest that writes stops.

- **Access:** root SSH from agentctl, `ssh -i ~/.ssh/id_ed25519_moonstead_admin -o IdentitiesOnly=yes root@100.84.67.81`. The default key is refused.
- **Pool fill:** `lvs --noheadings -o data_percent pve/data`.
- **Container trims:** containers return deleted space to the pool only when their disk is trimmed. The host `fstrim.timer` does not do this; `pct-fstrim-all.timer` does, weekly on Saturdays at 04:00 GMT. To trim now, run `systemctl start pct-fstrim-all.service`, or `pct fstrim <id>` for one container. Trimming is safe while a container runs. The first full trim, on 26 November 2026, freed about 1.1 TiB.
- **ms-tidy:** `/usr/local/sbin/ms-tidy`, with `/etc/ms-tidy/rules.toml` and `config.toml`. It reads each running container through `/proc/<pid>/root` without following symlinks. It deletes inside the container with `pct exec`, and trims each container it freed space in.
  - `ms-tidy scan [--ct ID] [--json]` only reads.
  - `ms-tidy clean --dry-run` prints exactly what a run would do.
  - `ms-tidy clean` cleans `junk` and `cold` items, up to 500 GB a run.
  - `ms-tidy guard` cleans only when the pool is at or above 90%.
- **Timers:** `ms-tidy-weekly.timer` runs on Saturdays at 03:00, before the trim, and `ms-tidy-guard.timer` runs every 30 minutes. Check them with `systemctl list-timers 'ms-tidy*' 'pct-fstrim*'`.
- **Logs:** `/var/log/ms-tidy/runs.jsonl`, one line per item cleaned, skipped or failed, with the reason, plus a summary per run. Also check `journalctl -u ms-tidy-weekly -u ms-tidy-guard -u pct-fstrim-all`.
- **Writestead:** `wiki/analyses/moonstead-thin-pool-trim-2026-11-26.md`.

### When the pool is filling

1. Read the pool fill. Check the trim and ms-tidy timers and their last runs.
2. If containers have not been trimmed since they last deleted a lot, run the trim first. It deletes nothing.
3. Run `ms-tidy clean --dry-run`, then `ms-tidy clean` if the user asked you to free space.
4. Run `ms-tidy scan` for what is left. Give the owner the biggest review items, with container, path and size, and ask about them.
5. LVM snapshots (`lvs` names starting `snap_`), old logical volumes such as `*_beforegrow_*`, and stopped containers' disks are the owner's decision. Never remove them yourself.

## Changing the rules

The source is the git repo at `/home/var/Developer/ms-tidy` on devbox. It has no remote yet. The installed copy on moonstead is not the source.

1. Edit `rules.toml`, and `ms-tidy` itself if needed. A rule needs:
   - a marker or a fixed path;
   - a tier or an `unused_days`;
   - an action;
   - `running_tools` where the tool's own process could be using the folder.
2. Add a test to `tests/test_ms_tidy.py`. Run `python3 -m unittest tests/test_ms_tidy.py` on a bb-box, not on devbox or agentctl.
3. Copy the files to moonstead and run `ms-tidy clean --dry-run`. Check the new rule's items by hand before the timer uses it.
4. Install with `install.sh`. It keeps an existing `config.toml`, so merge any config changes by hand.
5. Commit with a plain message and no AI attribution.

Ideas for new rules come from poo's catalogue, `rules/core/*.toml` in github.com/morajabi/poo. Port a rule only when it applies to Linux containers and keeps its marker and age checks.

## Other machines

- **A Mac with `poo` installed:** use poo and follow its skill.
- **devbox, boxes or other Linux machines without ms-tidy:** apply the same tiers by hand, using the tool's own clean command where one exists:
  - `docker builder prune -f --filter until=168h` and `docker image prune -f`;
  - `npm cache clean --force`, `uv cache prune`, `go clean -cache`, `apt-get clean`;
  - `journalctl --vacuum-size=1G`.
- **Deleting a build folder by hand:** confirm the marker, the age, that no process has its working directory or open files inside, and that it contains no `.git`.
- **Releasing an old bb-box:** the owner decides, unless its data is backed up.
