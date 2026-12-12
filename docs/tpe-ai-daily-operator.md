# tpe-ai-worker — daily operator runbook

One worker rental backs the DeepSeek-V4-Pro-0813-UD-Q4_K_XL endpoint
served at `https://ai-api.tpe/v1`. This document describes the day-to-day
operator loop that keeps the worker useful without destroying any state.

## Fixed identity

| name              | value                                 |
|-------------------|---------------------------------------|
| Vast instance id  | `65324415`                            |
| Vast machine id   | `44790`                               |
| Vast host id      | `295624`                              |
| Vast volume id    | `65324245` (1500 GB, model cache)     |
| VPN IP            | `100.64.0.13` (Headscale node 15)     |
| Admin SSH key     | `~/.ssh/id_ed25519_tpe`               |
| Gateway           | `https://ai-api.tpe` on 100.64.0.2    |
| Gateway CA        | `~/.config/opencode/tpe-internal.crt` |
| API key           | `~/.config/opencode/tpe-ai.key` (600) |
| Model             | `DeepSeek-V4-Pro-0813-UD-Q4_K_XL`     |

The daily helper refuses to act if any of the Vast IDs drift, if the
volume is missing, or if a response looks like it belongs to a different
rental.

## Helper CLI

```
tpe-ai status             # instance, volume, gateway, /health, VRAM
tpe-ai resume             # start if stopped; wait up to 40 min for /health
tpe-ai develop [project]  # open OpenCode TUI against the gateway
tpe-ai pause              # stop container only (volume, enrolment retained)
```

Installed from `bin/tpe-ai` in this repo; symlinked at
`~/.local/bin/tpe-ai`. `resume` and `pause` are the only commands that
mutate the Vast rental; neither will ever create a second rental.

## Daily flow

1. `tpe-ai status` — one-line sanity check.
2. `tpe-ai resume` — if the worker is stopped. Bounded wait; if Vast
   reports `scheduling` because machine 44790 has no free GPUs, the
   helper waits and reports. **Do not create a second rental; do not
   migrate the model.** Scheduling clears when the operator frees GPUs
   or another tenant releases them.
3. `tpe-ai develop ~/some/project` — opens OpenCode TUI already pointed
   at the gateway + model. All file edits and tests run locally on the
   Mac; inference is on the worker.
4. `tpe-ai pause` — when you're done. Container stops, volume + keys
   remain. Cost drops to the stopped-container + volume rate.

## Costs (checked 2026-12-12)

| line                              | rate                                |
|-----------------------------------|-------------------------------------|
| Instance running                  | `$5.5531/hr` (gpu + base storage)   |
| Container disk when stopped       | `$0.0278/hr ≈ $0.667/day`           |
| Persistent volume (1500 GB)       | `$0.400/GB·mo ≈ $20.00/day`         |
| **Stopped (24 h retention)**      | **≈ `$20.67`**                      |
| Account balance                   | `$171.97`                           |
| Contract end                      | `2026-12-24T00:00:00Z`              |

Top-ups are off. The balance covers ~8 days of stopped state or ~31 h of
running state; plan accordingly.

## Copy-paste commands

Resume the worker:

```
cd ~/Documents/repos-inprogress/tpe-infrastructure-vast-production
./bin/tpe-ai resume
```

Readiness check:

```
cd ~/Documents/repos-inprogress/tpe-infrastructure-vast-production
./bin/tpe-ai status
```

Open OpenCode inside a project:

```
cd ~/path/to/your-project
tpe-ai develop .
```

Stop the worker:

```
cd ~/Documents/repos-inprogress/tpe-infrastructure-vast-production
./bin/tpe-ai pause
```

## When not to touch anything

* `vastai show instance 65324415` says `scheduling` → **wait, don't
  migrate**. The user has shards + enrolment on machine 44790; moving
  providers forfeits both.
* Health times out but the container is `running` → check
  `/command/s6-rc -a list` for `tpe-ai-llama`; the role's async
  activation recovery brings it back without re-downloading. See
  `ansible/roles/tpe_ai_worker/tasks/_detect_model_chain_job.yml`.
* `vastai show volumes` is missing `65324245` → **stop and escalate**.
  Never pause, resume, or reconfigure until the volume comes back.
