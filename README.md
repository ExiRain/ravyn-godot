# ravyn-godot — Ravyn's avatar

The Live2D avatar for Ravyn, the stream mascot. A Godot 4.7 project
(GDCubism) that runs on the streaming PC next to the orchestrator
(`ravyn-lynx-p`), plays her voice and moves her face with it.

It does not think and it does not talk on its own: the PC tells it what to
say, how she feels and what is going on, over one WebSocket. Everything else —
blinking, looking around, ears, dozing off, waking — it does by itself.

| Branch | What it is |
|---|---|
| `prod-v2` | current, runs with `prod-v2` of `ravyn-lynx-p` and `ravyn-brain` |
| `main` | the v1 avatar, frozen |

The project-wide documents are in `ravyn-lynx-p` (`STATUS.md` §2 for this
repo, `docs/` for the rest).

## Run it

Open `project.godot` in Godot 4.7 and run, or use an exported build. On the
stream the PC's launchers start it for you (`scripts\start_league.bat` and the
others in `ravyn-lynx-p`): they run the exe named by `RAVYN_GODOT_EXE` in that
repo's `.env`, if it is not already running. It connects to the PC at
`ws://localhost:9000/ws/audio` and reconnects on its own, so the order you
start things in does not matter.

The script prints its version at startup (`SCRIPT_VERSION` in
`scripts/main.gd`) and sends it to the PC's log — bump it when you change
behaviour, so a log says which build was running.

### Exporting: the Cubism trap

Cubism model files are not Godot resources, so the exporter **silently leaves
them out** and the exported avatar is invisible while the editor is fine (the
log fills with `CubismMoc::Create()` failures). In **Export → Resources →
"Filters to export non-resource files/folders"** put:

```
*.moc3, *.model3.json, *.physics3.json, *.cdi3.json, *.motion3.json,
*.exp3.json, *.pose3.json, *.userdata3.json
```

`export_presets.cfg` is gitignored, so this setting lives only on the machine
that exports — set it again on a new one. The GDCubism extension itself loads
from `addons/gd_cubism/bin/` (`gd_cubism.gdextension`).

## Scenes and scripts

| | |
|---|---|
| `node_2d.tscn` | the avatar — the main scene |
| `recording.tscn` | an isolated animation recorder for Movie Maker capture (`record_main.gd`) |
| `scripts/main.gd` | the WebSocket to the PC and every message handler; plays her audio, drives the mouth from `MOUTH:` and `PHONEME:`, ghost-mode fades |
| `scripts/idle.gd` | where she looks and how her head moves: two groups (USER_FOCUS — on the viewer, Z tilt only; WANDERING — full presets), mood and tiredness, micro expressions, sleep and waking |
| `scripts/eyes.gd` | blinks, brows, expressions, eye colour, the mood/tired ceiling on how open her eyes are, the surprised face, weary lids |
| `scripts/ears.gd` | ear jiggle, and the perk when she starts talking |
| `scripts/action_log.gd` | `ActionLog`: a record of everything she does, sent to the PC |
| `scripts/record_main.gd` | keyframed animations for `recording.tscn` |
| `live2d/ravyn-lynx/` | the model: `.moc3`, `.model3.json`, physics, display info, 4096 textures |

**Sleep.** Idle for a minute (two in a League game), she may doze off: 50% at
the first check, +10% each minute after. A line wakes her before her voice
starts. The constants are at the top of the SLEEP section in `idle.gd`.

**Micro expressions** happen only while she is idle, never while talking, and
the pool is mood-gated — no smiles when she is angry, no anger when she is
happy.

## What the PC sends

All text, over the one socket (`ravyn-lynx-p/services/audio_server.py`; the
full table is in its `STATUS.md` §2):

| Message | Does |
|---|---|
| `GAME:0\|1` | a League game is on — she waits longer before dozing off |
| `WEARY:0\|1` | heavier eyelids (her temper is sour, or 3+ games tonight) |
| `LINE:req_id` | which line this is — stamped on everything the action log records for it |
| `MOOD:float`, `TIRED:float` | how she feels, before each line |
| `FACE:SURPRISED` | wide eyes before her thank-you for a sub or a follow |
| `SHOW:percent:fade_ms` | ghost mode only: fade in / out |
| `START` … `END` | a line: binary WAV audio in between, `RATE:` with the first sentence, `MOUTH:` and `PHONEME:` per sentence |

Every message added after the first ones is additive: an older avatar ignores
what it does not know, so the PC and the avatar never have to be updated in
lockstep.

**Back to the PC:** `LOG:<json array>` — batches from `ActionLog` (blinks,
looks, ear perks, expressions, sleep, the start and end of each line). The PC
files them in `logs/godot/`, and `ravyn-lynx-p/tools/join_logs.py` puts them
beside the line she was saying.

## The Live2D rig

The parameter map — every face parameter, its range and what it moves — is in
`ravyn-lynx-p/docs/ravyn_knowledge_base.md` §3, with the tested constraints.
The one that shapes the code most: **head Z rotation is exclusive** — when Z
tilts, X and Y stay at 0, because mixing them looks wrong on this rig. That is
why the USER_FOCUS group in `idle.gd` moves her head by Z tilt only.

Parameters are looked up by name from the model when it loads (`idle.gd`,
`eyes.gd`, `ears.gd`), so a renamed parameter in a new model export shows up as
a part that stops moving, not as an error.
