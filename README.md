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
| `scripts/main.gd` | the WebSocket to the PC and every message handler; plays her audio, opens the mouth with the audio itself and shapes it from `PHONEME:` (`MOUTH:` is only counted, for the log), ghost-mode fades |
| `scripts/idle.gd` | where she looks and how her head moves: two groups (USER_FOCUS — on the viewer, Z tilt only; WANDERING — full presets), mood and tiredness, micro expressions, sleep and waking |
| `scripts/eyes.gd` | blinks, brows, expressions, eye colour, the mood/tired ceiling on how open her eyes are, the surprised face, weary lids |
| `scripts/ears.gd` | ear jiggle, and the perk when she starts talking |
| `scripts/action_log.gd` | `ActionLog`: a record of everything she does, sent to the PC |
| `scripts/record_main.gd` | keyframed animations for `recording.tscn`: the alert clips, and the voiced lines and loop clips for the Short |
| `live2d/ravyn-lynx/` | the model: `.moc3`, `.model3.json`, physics, display info, 4096 textures |

**The recorder.** `recording.tscn` plays one animation per run, chosen by
`animation` on the Main Node, and holds the final pose for the capture. The
alert clips (`sub`, `follow`, `raid`, `donation`, `wake`) are silent and
unchanged. The "What is Ravyn" Short is `seq1`, `seq2`, `seq4`, `seq5`, `seq6`
— each plays a take from `voice/` and each one **resumes from the last frame of
the one before**, so the whole Short is one unbroken performance cut into
pieces. `seq6` lands exactly on `seq1`'s first frame, so it loops; the recorder
checks that on run and warns if the two drift apart. There is no `seq3`: that
passage is her voice over graph footage with Ravyn off screen.

Key times are seconds, and `VOICE_AT` holds the second each take starts —
`seq1` spends 5.6s waking up before she speaks, so its arc cannot just be
stretched over the audio. The five clips run 15.22 + 7.92 + 10.64 + 7.44 +
7.50 = 48.72s, and with `seq3`'s 7.84s of voice-only footage the Short is
56.56s, inside the 58s target. Every clip is cut to its own take with a little
tail, so re-rolling a line means retiming that sequence. The keys own her mouth before the voice comes in
and again after it ends, which is how `seq1` sleeps with her mouth open and
`seq6` settles back onto that same pose.

**Her eyes, across the Short.** Two rules, both learned from watching it
back. `rd` is never parked between 0 and 1: it drives `Part8` and
`EyeTransition` together, so a slow ramp blends the red and the blue into a
colour that is neither, and a partial value reads as a broken rig rather than
a mood. It holds at 1.0 or 0.0 and flips inside a single key span — red while
she sleeps in `seq1` and while she is menacing from `seq5` on, blue while she
is awake and talking. And her eyelids do not act: `seq4` goes smug at 88%,
opens to 100%, takes one beat at 115% and settles to a soft 80%, and `seq5`
holds that 80% the whole way through, so the menace is carried by the brow and
the colour instead of a squint. `seq6` picks that 80% up, which is also what
makes the two clips butt together cleanly.

Head turn is the other thing kept on a short leash. `hx` exists so `seq2` can
glance at her own brain, but it peaks at 1.5 of a 30 range — 5%. The look is
the eyeballs (`lx`); the head barely acknowledges it.

**Her mouth, when recorded.** No PC is attached during a capture, so the
amplitude reader from `main.gd` is ported into the recorder and the phoneme
timeline comes from `<take>.json` instead of the `PHONEME:` stream. The viseme
table is copied from `main.gd` verbatim, so the Short's mouth and the live
stream's mouth are shaped by the same rules. The visemes pick the shape and the
amplitude decides how far it opens; with no json it degrades to amplitude only,
which looks flat. `ravyn-lynx-p` writes the json on its own `recordings`
branch.

For the Short set `vertical_frame` (1080x1920) and `background` on the Main
Node — `green` for keying, or `transparent` to render a PNG sequence and skip
keying altogether, which the project is already set up for
(`viewport/transparent_background`). Both are scene-local, so the live avatar
in `node_2d.tscn` is unaffected. `tail` quits after holding that long, so a
Movie Maker file ends on its own. Two optional per-key channels exist for the
Short: `el` (her left eye alone) and `hx` (head turn, for looking off at a
graph).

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
| `SHOW:percent:fade_ms` | ghost mode: fade in / out. Without it, `SHOW:100:0` once on connect |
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
