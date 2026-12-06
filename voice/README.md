# voice/ — TTS takes for the "What is Ravyn" Short

`recording.tscn` plays one of these while it records a sequence, and the mouth
opens with the audio. Filenames are fixed — the `VOICE` table in
`scripts/record_main.gd` maps each animation to one.

| Animation | File | Line | Read |
|---|---|---|---|
| `seq1` | `1_intro.wav` | "…Hm. You woke me for that? Fine. I'm Ravyn — the face of this channel. Every alert, every bad joke at the streamer's expense." | 9.02s |
| `seq2` | `2_brain.wav` | "This is my brain. Nodes, mostly. One decides how I react, one how I think, the rest argue about it. …Just a brain." | 7.22s |
| `seq3` | `3_voice.wav` | "Hearing you is a stack — voice detection, speech to text, then this voice. In League I read his heart rate." | 7.54s |
| `seq4` | `4_alerts.wav` | "The thanks are my job. Raids, follows, donations — that's me. I read your messages out loud, too. Don't take that as an invitation." | 9.34s |
| `seq5` | `5_grill.wav` | "My other job is the streamer. Grill him, or carry him — depends on my mood. There's a speed paint of how he made me." | 6.74s |
| `seq6` | `6_outro.wav` | "Well. It's been a long day. If you want to see me live, join the stream." | 5.86s |

These are the trimmed lines. The first set of reads totalled 59.8s of speech
against a 58s Short — over budget before a single frame of silence — so each
line lost about a quarter of its words and `seq1`'s wakeup came down from 7.8s
to 5.6s. 45.72s of speech now, and 56.56s of Short.

`seq1`'s line answers the chat overlay. The overlay types **@Ravyn hey, who
are you?**, so an earlier read — "you're still here" — was answering a question
nobody asked and landed as a complaint about the viewer. She is annoyed at
being *woken*, not at being watched.

`ravyn-lynx-p` generates these on its `recordings` branch:

```powershell
python tools/record_voice.py                 # all six
python tools/record_voice.py --only 1_intro  # re-roll one read
python tools/record_voice.py --takes 3       # _t1.._t3, to pick from
```

It writes the wav and its phoneme json straight into this directory. A
re-rolled line is a different length, so the sequence that plays it has to be
retimed to match — `KEYS_<SEQ>`'s last key is the clip length, and the recorder
warns on run if the voice overruns it.

`seq3` has no animation — Ravyn is off screen for that passage and only her
voice plays over the graph footage. Its wav still belongs here so the whole
script lives in one place.

## Phonemes

Beside each wav, `<same name>.json` holds the phoneme timeline that shapes her
mouth: a flat array of `{"p": "<IPA>", "t": <seconds>}`, ascending by time.
`ravyn-lynx-p` writes these on its `recordings` branch
(`tools/phoneme_timeline.py`), using the same IPA alphabet `main.gd` expects —
the two-character symbols `oʊ eɪ aɪ ɔː uː iː ɑː` stay as single entries.

With the json present the visemes pick the mouth shape and the amplitude only
decides how far it opens, so an "m" closes her mouth properly. Without it the
mouth falls back to amplitude alone, which reads as flat.

## Format

Chatterbox writes 16-bit mono PCM at 24 kHz, which is what the recorder wants.
Any sample rate works (the RIFF header is parsed, not assumed) but it must be
16-bit PCM — not IMA-ADPCM, not QOA, not float.

Pick the take you want per line and name it as above; keep the other takes
elsewhere, or the Short records the wrong read.

The recorder reads these with `FileAccess`, so the source file has to be on
disk — which it is when you record from the editor. Godot also imports them as
`AudioStreamWAV` and leaves `.import` files beside them; harmless and unused
here. `voice_dir` on the Main Node points elsewhere if you would rather keep
the takes outside the project.
