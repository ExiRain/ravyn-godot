extends Node2D

# =========================================================
# RAVYN — ISOLATED ANIMATION RECORDER (Catmull-Rom timeline)
# Plays ONE animation on scene run, for Movie Maker capture.
# Motion flows continuously through keyframes (no stops),
# every channel clamped to model limits, holds on the final
# pose at the end.
# Tuning surface = the KEYS_* tables.
#
# ALERT CLIPS — sub, follow, raid, donation, wake. Silent,
#   unchanged, proven on stream.
#
# THE SHORT — seq1, seq2, seq4, seq5, seq6. Each plays a TTS
#   .wav and each one RESUMES FROM THE LAST FRAME of the one
#   before, so the whole Short is one unbroken performance cut
#   into pieces. seq6 lands exactly on seq1's first frame, so
#   the Short loops. There is no seq3: that passage is her
#   voice over graph footage with Ravyn off screen.
#
#   Mouth: the audio opens it, the phonemes shape it (the
#   viseme table is the same one main.gd uses on stream, fed
#   from <line>.json instead of the socket). The KEYS own the
#   mouth before she starts talking and again after she stops,
#   which is how seq1 can sleep with her mouth open and seq6
#   can settle back onto that same pose.
#
#   Key "t" is SECONDS, and `voice_at` is the second her wav
#   starts — seq1 has a nine-second wakeup before she speaks,
#   so the arc cannot simply be stretched over the audio.
# =========================================================

@export_enum("sub", "follow", "raid", "donation", "wake",
	"seq1", "seq2", "seq4", "seq5", "seq6",
	"demo") var animation : String = "seq1"
@export var lead_in : float = 0.0
@export var loop    : bool  = false

# --- the Short: vertical frame, flat key background, framing ---
# `background` "scene" leaves the ColorRect exactly as the scene
# has it, so the existing clips record as before.
@export var vertical_frame : bool = false                                  # 1080x1920 for the Short
@export_enum("scene", "green", "black", "transparent") var background : String = "scene"
@export var cam_zoom : float   = 0.0                                       # 0 = leave the Camera2D alone
@export var cam_pos  : Vector2 = Vector2.ZERO

# --- voice ---
@export_dir var voice_dir : String = "res://voice"
@export var tail : float = 0.0             # hold the final pose this long, then quit (0 = hold forever)

@onready var model : GDCubismUserModel = $Sprite2D/GDCubismUserModel
@onready var player : AudioStreamPlayer = $Node/VoicePlayer
@onready var cam : Camera2D = $Camera2D
@onready var backdrop : ColorRect = $Camera2D/ColorRect

var model_ready := false

var eye_l_open
var eye_r_open
var eyeball_x
var eyeball_y
var angle_x
var angle_y
var angle_z
var brow_l_y
var brow_r_y
var brow_l_form
var brow_r_form
var mouth_open
var mouth_form
var breath_param
var eye_transition
var part8

var playing   := false
var finished  := false
var lead_t    := 0.0
var anim_time := 0.0
var tail_t    := 0.0
var keys : Array = []

# voice state
var voiced        := false
var voice_at      := 0.0
var voice_started := false
var voice_done    := false
var voice_rate    := 24000
var voice_frame   := 2       # bytes per audio frame (channels * 2 for 16-bit)
var voice_len     := 0.0
var phoneme_timeline : Array = []   # [{ "p": "a", "t": 0.12 }, ...] from <line>.json
var key_mf        := 0.0            # the keys' mouth-form, kept for the viseme blend

var breath_time  := 0.0
var breath_speed := 1.1

# channels: eo eye-open | br brow | rd red | lx/ly eye look | hy head-up | hz head-tilt | mo mouth-open | mf mouth-form
const CH := ["eo", "br", "rd", "lx", "ly", "hy", "hz", "mo", "mf"]
const LO := { "eo":0.0, "br":-1.0, "rd":0.0, "lx":-1.0, "ly":-1.0, "hy":-30.0, "hz":-16.0, "mo":0.0, "mf":-1.0 }
const HI := { "eo":1.4, "br":1.0,  "rd":1.0, "lx":1.0,  "ly":1.0,  "hy":15.0,  "hz":16.0,  "mo":1.0, "mf":1.0 }

# Optional per-key channels, defaulted when a key leaves them out:
#   "el" — her LEFT eye open on its own (defaults to "eo")
#   "hx" — head TURN, for looking off to the side (defaults to 0)
# AngleZ is exclusive on this rig: a key that tilts (hz) or turns
# (hx) keeps the others at 0. The slumped asleep poses are the one
# exception, as KEYS_WAKE has always been.
const HX_LO := -30.0
const HX_HI := 30.0

# which .wav each voiced animation plays, and the second it starts
const VOICE := {
	"seq1": "1_intro.wav",
	"seq2": "2_brain.wav",
	"seq4": "4_alerts.wav",
	"seq5": "5_grill.wav",
	"seq6": "6_outro.wav",
	"demo": "demo.wav",
}
const VOICE_AT := {
	"seq1": 5.60,      # after the wakeup drill
	"seq2": 0.30,
	"seq4": 0.80,      # after she tilts into the smug pose
	"seq5": 0.30,
	"seq6": 0.20,
	"demo": 0.00,
}

# =========================================================
# SUB — down/50% closed -> open + look up + head up -> POP
#       (red, max eyes, open max-smile). Holds on final.
# =========================================================
const KEYS_SUB := [
	{ "t":0.00, "eo":0.50, "br":0.0, "rd":0.0, "lx":0.0, "ly":-0.60, "hy":-12.0, "hz":0.0, "mo":0.00, "mf":0.0 }, # down, 50% closed
	{ "t":0.85, "eo":1.00, "br":0.2, "rd":0.0, "lx":0.0, "ly": 0.50, "hy": 12.0, "hz":0.0, "mo":0.00, "mf":0.0 }, # open, look up, head up
	{ "t":1.45, "eo":1.40, "br":1.0, "rd":1.0, "lx":0.0, "ly": 0.45, "hy": 12.0, "hz":0.0, "mo":0.95, "mf":1.0 }, # POP — final, holds here
]

# =========================================================
# FOLLOW — down/50% closed -> look up, closed-mouth smile,
#          red eyes, slightly bigger (not maxed), side tilt.
#          Head stays neutral on AngleY so tilt never mixes.
#          Holds on final.
# =========================================================
const KEYS_FOLLOW := [
	{ "t":0.00, "eo":0.50, "br":0.00, "rd":0.0, "lx":0.0, "ly":-0.60, "hy":0.0, "hz":0.0, "mo":0.0, "mf":0.00 }, # down, 50% closed
	{ "t":0.90, "eo":1.10, "br":0.25, "rd":0.6, "lx":0.0, "ly": 0.45, "hy":0.0, "hz":4.0, "mo":0.0, "mf":0.50 }, # rising, smiling, reddening, slight tilt
	{ "t":1.60, "eo":1.10, "br":0.40, "rd":1.0, "lx":0.0, "ly": 0.40, "hy":0.0, "hz":9.0, "mo":0.0, "mf":0.90 }, # final — closed smile, red, slightly bigger, tilted, holds
]

# =========================================================
# RAID — energetic nodding. Head bobs up/down ~4-5x.
#        Eyes counter the head (head down -> eyes up, head up
#        -> eyes down) to keep the stare locked on the viewer.
#        Smile, mouth somewhat closed, NO red (blue throughout).
#        Ends in the LOW position and holds (= start pose).
#        AngleZ stays 0 so AngleY never mixes with a tilt.
# =========================================================
const KEYS_RAID := [
	{ "t":0.00, "eo":1.00, "br":0.0, "rd":0.0, "lx":0.0, "ly": 0.00, "hy":  0.0, "hz":0.0, "mo":0.00, "mf":0.15 }, # casual (start)
	{ "t":0.40, "eo":1.40, "br":0.9, "rd":0.0, "lx":0.0, "ly": 0.85, "hy": 14.0, "hz":0.0, "mo":0.80, "mf":0.30 }, # FLASH — snap up, maxed wide, mouth open, look high
	{ "t":1.55, "eo":1.35, "br":0.7, "rd":0.0, "lx":0.0, "ly": 0.45, "hy":  8.0, "hz":0.0, "mo":0.65, "mf":0.30 }, # descending, still wide
	{ "t":2.75, "eo":1.20, "br":0.4, "rd":0.0, "lx":0.0, "ly":-0.20, "hy": -2.0, "hz":0.0, "mo":0.45, "mf":0.25 }, # lower, softening
	{ "t":3.95, "eo":1.05, "br":0.2, "rd":0.0, "lx":0.0, "ly":-0.70, "hy": -9.0, "hz":0.0, "mo":0.20, "mf":0.20 }, # settling toward bottom
	{ "t":4.70, "eo":1.05, "br":0.1, "rd":0.0, "lx":0.0, "ly":-0.80, "hy":-11.0, "hz":0.0, "mo":0.10, "mf":0.20 }, # lowest — final, holds here
]

# =========================================================
# DONATION — heartbeat. Eyes locked on viewer, no head move,
#            mouth held mid-open. "tum-tum .. tum-tum" double
#            beat: eyes pump bigger and redden to full red at
#            the peak, back to small + blue at rest. ~3 reps.
#            Ends on the calm blue resting stare (= start pose).
# =========================================================
const KEYS_DONATION := [
	{ "t":0.00, "eo":1.00, "br":0.1, "rd":0.0, "lx":0.0, "ly":0.0, "hy":0.0, "hz":0.0, "mo":0.45, "mf":0.2 }, # calm blue (start)
	# --- iteration 1: tum-tum ---
	{ "t":0.25, "eo":1.40, "br":0.1, "rd":1.0, "lx":0.0, "ly":0.0, "hy":0.0, "hz":0.0, "mo":0.45, "mf":0.2 }, # TUM
	{ "t":0.45, "eo":1.05, "br":0.1, "rd":0.1, "lx":0.0, "ly":0.0, "hy":0.0, "hz":0.0, "mo":0.45, "mf":0.2 }, # tum-dip
	{ "t":0.65, "eo":1.40, "br":0.1, "rd":1.0, "lx":0.0, "ly":0.0, "hy":0.0, "hz":0.0, "mo":0.45, "mf":0.2 }, # TUM
	{ "t":1.05, "eo":1.00, "br":0.1, "rd":0.0, "lx":0.0, "ly":0.0, "hy":0.0, "hz":0.0, "mo":0.45, "mf":0.2 }, # rest (pause)
	# --- iteration 2: tum-tum ---
	{ "t":1.30, "eo":1.40, "br":0.1, "rd":1.0, "lx":0.0, "ly":0.0, "hy":0.0, "hz":0.0, "mo":0.45, "mf":0.2 }, # TUM
	{ "t":1.50, "eo":1.05, "br":0.1, "rd":0.1, "lx":0.0, "ly":0.0, "hy":0.0, "hz":0.0, "mo":0.45, "mf":0.2 }, # tum-dip
	{ "t":1.70, "eo":1.40, "br":0.1, "rd":1.0, "lx":0.0, "ly":0.0, "hy":0.0, "hz":0.0, "mo":0.45, "mf":0.2 }, # TUM
	{ "t":2.10, "eo":1.00, "br":0.1, "rd":0.0, "lx":0.0, "ly":0.0, "hy":0.0, "hz":0.0, "mo":0.45, "mf":0.2 }, # rest (pause)
	# --- iteration 3: tum-tum ---
	{ "t":2.35, "eo":1.40, "br":0.1, "rd":1.0, "lx":0.0, "ly":0.0, "hy":0.0, "hz":0.0, "mo":0.45, "mf":0.2 }, # TUM
	{ "t":2.55, "eo":1.05, "br":0.1, "rd":0.1, "lx":0.0, "ly":0.0, "hy":0.0, "hz":0.0, "mo":0.45, "mf":0.2 }, # tum-dip
	{ "t":2.75, "eo":1.40, "br":0.1, "rd":1.0, "lx":0.0, "ly":0.0, "hy":0.0, "hz":0.0, "mo":0.45, "mf":0.2 }, # TUM
	{ "t":3.25, "eo":1.00, "br":0.1, "rd":0.0, "lx":0.0, "ly":0.0, "hy":0.0, "hz":0.0, "mo":0.45, "mf":0.2 }, # calm blue — final, holds here
]

# =========================================================
# WAKE — speed-paint intro. Asleep, mouth open 2.5s -> her
#        LEFT (red) eye cracks 30% + mouth closes, holds 1s
#        -> dozes off again 1.5s -> SNAP awake, both wide,
#        red -> fades to blue over 2s -> holds 4s for the cut.
#        "el" = her left eye open; keys without it use "eo".
# =========================================================
const KEYS_WAKE := [
	{ "t": 0.00, "eo":0.00, "el":0.00, "br":-0.30, "rd":1.0, "lx":0.0, "ly":-0.60, "hy":-24.0, "hz":10.0, "mo":0.20, "mf":-0.2 }, # asleep, mouth open
	{ "t": 2.50, "eo":0.00, "el":0.00, "br":-0.30, "rd":1.0, "lx":0.0, "ly":-0.60, "hy":-24.0, "hz":10.0, "mo":0.20, "mf":-0.2 }, # asleep (hold)
	{ "t": 3.00, "eo":0.00, "el":0.30, "br":-0.15, "rd":1.0, "lx":0.0, "ly":-0.20, "hy":-22.0, "hz": 9.0, "mo":0.00, "mf":-0.2 }, # red eye cracks 30%, mouth closes
	{ "t": 4.00, "eo":0.00, "el":0.30, "br":-0.15, "rd":1.0, "lx":0.0, "ly":-0.20, "hy":-22.0, "hz": 9.0, "mo":0.00, "mf":-0.2 }, # peek (hold 1s)
	{ "t": 4.60, "eo":0.00, "el":0.00, "br":-0.30, "rd":1.0, "lx":0.0, "ly":-0.60, "hy":-24.0, "hz":10.0, "mo":0.00, "mf":-0.2 }, # dozes off again
	{ "t": 6.10, "eo":0.00, "el":0.00, "br":-0.30, "rd":1.0, "lx":0.0, "ly":-0.60, "hy":-24.0, "hz":10.0, "mo":0.00, "mf":-0.2 }, # asleep (hold 1.5s)
	{ "t": 6.25, "eo":1.40, "el":1.40, "br": 1.00, "rd":1.0, "lx":0.0, "ly": 0.00, "hy":  6.0, "hz": 0.0, "mo":0.35, "mf": 0.0 }, # SNAP awake, red
	{ "t": 8.25, "eo":1.40, "el":1.40, "br": 0.90, "rd":0.0, "lx":0.0, "ly": 0.00, "hy":  4.0, "hz": 0.0, "mo":0.30, "mf": 0.0 }, # faded to blue (2s)
	{ "t":12.25, "eo":1.40, "el":1.40, "br": 0.90, "rd":0.0, "lx":0.0, "ly": 0.00, "hy":  4.0, "hz": 0.0, "mo":0.30, "mf": 0.0 }, # hold 4s — held
]

# =========================================================
# THE SHORT
#
# Two poses the sequences hand to each other:
#
#   ASLEEP  eo 0.00 el 0.00 br -0.30 rd 1.0 ly -0.60 hy -24 hz 10 mo 0.20 mf -0.20
#           — the Short's first and last frame, same slump as KEYS_WAKE
#   DEFAULT eo 1.00 el 1.00 br  0.10 rd 0.0 ly  0.00 hy   0 hz  0 mo 0.00 mf  0.10
#           — awake, level, on the viewer. seq1 ends here, seq2 starts
#             and ends here, seq4 starts here
# =========================================================

# ---------------------------------------------------------
# SEQ 1 — INIT. The wakeup drill, then she introduces herself.
#   Asleep with the head bobbing -> red eye cracks 30% -> eyes
#   flick left and right -> both shut for a second -> wakes
#   slowly and gracefully -> finds the viewer -> speaks (voice
#   in at 9.5s) -> returns to DEFAULT, which is seq2's frame 1.
# ---------------------------------------------------------
const KEYS_SEQ1 := [
	{ "t": 0.00, "eo":0.00, "el":0.00, "br":-0.30, "rd":1.0, "lx": 0.00, "ly":-0.60, "hy":-24.0, "hz":10.0, "mo":0.20, "mf":-0.20 }, # ASLEEP — the Short's frame 1
	{ "t": 0.57, "eo":0.00, "el":0.00, "br":-0.30, "rd":1.0, "lx": 0.00, "ly":-0.60, "hy":-27.0, "hz":10.0, "mo":0.20, "mf":-0.20 }, # head bobs down
	{ "t": 1.14, "eo":0.00, "el":0.00, "br":-0.28, "rd":1.0, "lx": 0.00, "ly":-0.60, "hy":-21.0, "hz": 9.5, "mo":0.18, "mf":-0.20 }, # bobs up
	{ "t": 1.71, "eo":0.00, "el":0.00, "br":-0.30, "rd":1.0, "lx": 0.00, "ly":-0.60, "hy":-26.0, "hz":10.0, "mo":0.20, "mf":-0.20 }, # bobs down
	{ "t": 2.20, "eo":0.00, "el":0.30, "br":-0.15, "rd":1.0, "lx": 0.00, "ly":-0.30, "hy":-23.0, "hz": 9.0, "mo":0.10, "mf":-0.18 }, # red eye cracks 30%
	{ "t": 2.52, "eo":0.00, "el":0.30, "br":-0.15, "rd":1.0, "lx":-0.25, "ly":-0.30, "hy":-23.0, "hz": 9.0, "mo":0.08, "mf":-0.18 }, # eye flicks left
	{ "t": 2.88, "eo":0.00, "el":0.30, "br":-0.15, "rd":1.0, "lx": 0.25, "ly":-0.30, "hy":-23.0, "hz": 9.0, "mo":0.08, "mf":-0.18 }, # and right
	{ "t": 3.16, "eo":0.00, "el":0.28, "br":-0.18, "rd":1.0, "lx": 0.00, "ly":-0.35, "hy":-23.5, "hz": 9.5, "mo":0.06, "mf":-0.18 }, # back to centre
	{ "t": 3.41, "eo":0.00, "el":0.00, "br":-0.30, "rd":1.0, "lx": 0.00, "ly":-0.60, "hy":-24.0, "hz":10.0, "mo":0.05, "mf":-0.20 }, # both eyes shut
	{ "t": 3.98, "eo":0.00, "el":0.00, "br":-0.30, "rd":1.0, "lx": 0.00, "ly":-0.60, "hy":-24.0, "hz":10.0, "mo":0.05, "mf":-0.20 }, # shut, held 1s
	{ "t": 4.83, "eo":0.75, "el":0.75, "br": 0.00, "rd":1.00, "lx": 0.00, "ly":-0.15, "hy": -8.0, "hz": 4.0, "mo":0.00, "mf":-0.05 }, # wakes slowly, gracefully
	{ "t": 5.40, "eo":1.00, "el":1.00, "br": 0.15, "rd":0.00, "lx": 0.00, "ly": 0.00, "hy":  0.0, "hz": 0.0, "mo":0.00, "mf": 0.05 }, # upright, finds the viewer
	{ "t":8.44, "eo":0.95, "el":0.95, "br": 0.30, "rd":0.00, "lx": 0.00, "ly": 0.00, "hy":  0.0, "hz": 5.0, "mo":0.00, "mf": 0.40 }, # names herself — tilts in, smug
	{ "t":11.71, "eo":1.00, "el":1.00, "br": 0.35, "rd":0.0, "lx": 0.00, "ly": 0.00, "hy":  0.0, "hz": 7.0, "mo":0.00, "mf": 0.50 }, # the list of what she is
	{ "t":13.82, "eo":0.95, "el":0.95, "br": 0.30, "rd":0.00, "lx": 0.00, "ly": 0.00, "hy":  0.0, "hz": 8.0, "mo":0.00, "mf": 0.55 }, # "all of that is me"
	{ "t":15.22, "eo":1.00, "el":1.00, "br": 0.10, "rd":0.0, "lx": 0.00, "ly": 0.00, "hy":  0.0, "hz": 0.0, "mo":0.00, "mf": 0.10 }, # DEFAULT — final, = seq2 frame 1
]

# ---------------------------------------------------------
# SEQ 2 — THE BRAIN. Resumes DEFAULT. Turns head and eyes
#   SLIGHTLY to her right, where the graph is keyed in, talks
#   about the nodes, glances back, lands the "just think of it
#   as a brain" on the viewer, returns to DEFAULT and stops.
#   Uses "hx" (head turn), so hz stays 0 until the head is back.
# ---------------------------------------------------------
const KEYS_SEQ2 := [
	{ "t":0.00, "eo":1.00, "br":0.10, "rd":0.0, "lx":0.00, "ly":0.00, "hx":0.0, "hy":0.0, "hz":0.0, "mo":0.00, "mf":0.10 }, # DEFAULT — = seq1 final
	{ "t":0.99, "eo":1.00, "br":0.25, "rd":0.0, "lx":0.45, "ly":0.10, "hx":1.50, "hy":0.0, "hz":0.0, "mo":0.00, "mf":0.15 }, # turns slightly to the brain
	{ "t":3.37, "eo":1.10, "br":0.45, "rd":0.0, "lx":0.50, "ly":0.15, "hx":1.50, "hy":0.0, "hz":0.0, "mo":0.00, "mf":0.20 }, # explaining the nodes
	{ "t":5.45, "eo":1.00, "br":0.30, "rd":0.0, "lx":0.15, "ly":0.05, "hx":0.80, "hy":0.0, "hz":0.0, "mo":0.00, "mf":0.25 }, # glances back toward the viewer
	{ "t":6.73, "eo":0.95, "br":0.35, "rd":0.0, "lx":0.00, "ly":0.00, "hx":0.0, "hy":0.0, "hz":5.0, "mo":0.00, "mf":0.55 }, # "...just think of it as a brain"
	{ "t":7.92, "eo":1.00, "br":0.10, "rd":0.0, "lx":0.00, "ly":0.00, "hx":0.0, "hy":0.0, "hz":0.0, "mo":0.00, "mf":0.10 }, # DEFAULT — final, stops
]

# ---------------------------------------------------------
# (no seq3 — her voice over the graph footage, Ravyn off screen)
# ---------------------------------------------------------

# ---------------------------------------------------------
# SEQ 4 — THE ALERTS. She reappears, so this starts from
#   DEFAULT rather than chaining. Smug, tilts in, tells the
#   viewer the thank-yous are hers, flattens out for the sanity
#   checks, deadpans the warning, then drops her eyes — which
#   is where seq5 picks up.
# ---------------------------------------------------------
const KEYS_SEQ4 := [
	{ "t": 0.00, "eo":1.00, "br": 0.10, "rd":0.0, "lx":0.0, "ly": 0.00, "hy":0.0, "hz":0.0, "mo":0.00, "mf": 0.10 }, # DEFAULT
	{ "t": 0.83, "eo":0.88, "br": 0.25, "rd":0.0, "lx":0.0, "ly": 0.00, "hy":0.0, "hz":7.0, "mo":0.00, "mf": 0.45 }, # tilts in — smug
	{ "t": 3.55, "eo":1.00, "br": 0.45, "rd":0.0, "lx":0.0, "ly": 0.00, "hy":0.0, "hz":8.0, "mo":0.00, "mf": 0.60 }, # raids, follows, donations — opens fully
	{ "t": 4.30, "eo":1.15, "br": 0.60, "rd":0.0, "lx":0.0, "ly": 0.00, "hy":0.0, "hz":8.0, "mo":0.00, "mf": 0.65 }, # "that's me" — one beat of wider
	{ "t": 6.15, "eo":0.85, "br": 0.40, "rd":0.0, "lx":0.0, "ly": 0.00, "hy":0.0, "hz":9.0, "mo":0.00, "mf": 0.50 }, # reads messages out loud
	{ "t": 7.80, "eo":0.80, "br": 0.00, "rd":0.0, "lx":0.0, "ly": 0.00, "hy":0.0, "hz":5.0, "mo":0.00, "mf": 0.10 }, # flattens
	{ "t": 9.22, "eo":0.80, "br":-0.40, "rd":0.0, "lx":0.0, "ly": 0.00, "hy":0.0, "hz":3.0, "mo":0.00, "mf":-0.30 }, # "don't take that as an invitation"
	{ "t": 10.64, "eo":0.80, "br":-0.20, "rd":0.0, "lx":0.0, "ly":-0.20, "hy":0.0, "hz":0.0, "mo":0.00, "mf": 0.00 }, # soft smug — final, = seq5 frame 1
]

# ---------------------------------------------------------
# SEQ 5 — THE GRILL. Starts on seq4's dropped eyes, brings
#   them back up to the viewer, and her signature RED comes in
#   as she says what she does to the streamer. Softens for the
#   speed-paint mention, then squints and looks UP on the
#   question — the pose seq6 reuses.
# ---------------------------------------------------------
const KEYS_SEQ5 := [
	{ "t": 0.00, "eo":0.80, "br":-0.20, "rd":0.0, "lx":0.0, "ly":-0.20, "hy":0.0, "hz":0.0, "mo":0.00, "mf": 0.00 }, # = seq4 final
	{ "t": 1.72, "eo":0.80, "br": 0.05, "rd":0.0, "lx":0.0, "ly":-0.10, "hy":0.0, "hz":0.0, "mo":0.00, "mf": 0.15 }, # "my other job is the streamer"
	{ "t": 3.13, "eo":0.80, "br": 0.30, "rd":1.0, "lx":0.0, "ly": 0.00, "hy":0.0, "hz":0.0, "mo":0.00, "mf": 0.30 }, # red, in one span
	{ "t": 4.23, "eo":0.80, "br": 0.40, "rd":1.0, "lx":0.0, "ly": 0.00, "hy":0.0, "hz":6.0, "mo":0.00, "mf": 0.50 }, # "grill him, or carry him"
	{ "t": 5.64, "eo":0.80, "br": 0.30, "rd":1.0, "lx":0.0, "ly": 0.00, "hy":0.0, "hz":4.0, "mo":0.00, "mf": 0.40 }, # "depends on my mood"
	{ "t": 6.74, "eo":0.80, "br": 0.40, "rd":1.0, "lx":0.0, "ly": 0.00, "hy":0.0, "hz":2.0, "mo":0.00, "mf": 0.40 }, # the speed paint
	{ "t": 7.44, "eo":0.80, "br": 0.40, "rd":1.0, "lx":0.0, "ly": 0.00, "hy":0.0, "hz":0.0, "mo":0.00, "mf": 0.35 }, # final, = seq6 frame 1
]

# ---------------------------------------------------------
# SEQ 6 — OUTRO. Reuses seq5's squint-up, brings her eyes down
#   and closes them over the sign-off, then slumps into ASLEEP
#   — the exact pose seq1 opens on, so the Short loops. The
#   recorder checks that on run and warns if the two drift.
# ---------------------------------------------------------
const KEYS_SEQ6 := [
	{ "t": 0.00, "eo":0.80, "el":0.80, "br": 0.40, "rd":1.0, "lx":0.0, "ly": 0.00, "hy":  0.0, "hz": 0.0, "mo":0.00, "mf": 0.35 }, # = seq5 final
	{ "t": 1.80, "eo":0.90, "el":0.90, "br": 0.25, "rd":1.0, "lx":0.0, "ly": 0.00, "hy":  3.0, "hz": 0.0, "mo":0.00, "mf": 0.35 }, # "it's been a long day"
	{ "t": 3.40, "eo":1.00, "el":1.00, "br": 0.35, "rd":1.0, "lx":0.0, "ly": 0.00, "hy":  0.0, "hz": 0.0, "mo":0.00, "mf": 0.45 }, # "join the stream" — straight at you
	{ "t": 4.90, "eo":0.45, "el":0.45, "br": 0.00, "rd":1.0, "lx":0.0, "ly":-0.30, "hy":-10.0, "hz": 6.0, "mo":0.00, "mf": 0.15 }, # settling
	{ "t": 6.30, "eo":0.10, "el":0.10, "br":-0.20, "rd":1.0, "lx":0.0, "ly":-0.55, "hy":-20.0, "hz": 9.0, "mo":0.10, "mf":-0.10 }, # nearly under
	{ "t": 7.50, "eo":0.00, "el":0.00, "br":-0.30, "rd":1.0, "lx":0.0, "ly":-0.60, "hy":-24.0, "hz":10.0, "mo":0.20, "mf":-0.20 }, # ASLEEP — must equal seq1 frame 1
]

# =========================================================
# DEMO — lipsync test only. Deliberately a dead neutral face:
# no smile, no red, no tilt, eyes level on the viewer, just a
# touch of head drift so she is not a statue. Everything you
# see moving in the mouth is the audio and the phonemes doing
# it, so the lipsync can be judged on its own.
# =========================================================
const KEYS_DEMO := [
	{ "t":0.00, "eo":1.00, "br":0.10, "rd":0.0, "lx":0.0, "ly":0.00, "hy":0.0, "hz":0.0, "mo":0.0, "mf":0.0 },
	{ "t":3.50, "eo":1.00, "br":0.15, "rd":0.0, "lx":0.0, "ly":0.05, "hy":2.0, "hz":0.0, "mo":0.0, "mf":0.0 },
	{ "t":7.00, "eo":1.00, "br":0.10, "rd":0.0, "lx":0.0, "ly":0.00, "hy":0.0, "hz":0.0, "mo":0.0, "mf":0.0 },
]


func _ready():
	randomize()
	_setup_frame()
	call_deferred("_wait_for_model")


# =========================================================
# FRAME / BACKGROUND  (the Short needs 1080x1920 and a flat
# key colour; both are scene-local so the live avatar in
# node_2d.tscn is untouched.)
# =========================================================

func _setup_frame():
	if vertical_frame:
		get_window().size = Vector2i(1080, 1920)

	match background:
		"green":       backdrop.color = Color(0.0, 1.0, 0.0, 1.0)   # pure #00FF00 for keying
		"black":       backdrop.color = Color(0.0, 0.0, 0.0, 1.0)
		"transparent": backdrop.visible = false                     # PNG sequence — no keying needed
		_:             pass                                         # "scene" — leave it as saved

	if cam_zoom > 0.0:
		cam.zoom     = Vector2(cam_zoom, cam_zoom)
		cam.position = cam_pos


func _wait_for_model():
	while model.get_parameters().is_empty():
		await get_tree().process_frame

	for p in model.get_parameters():
		match p.id:
			"ParamEyeLOpen":   eye_l_open     = p
			"ParamEyeROpen":   eye_r_open     = p
			"ParamEyeBallX":   eyeball_x      = p
			"ParamEyeBallY":   eyeball_y      = p
			"ParamAngleX":     angle_x        = p
			"ParamAngleY":     angle_y        = p
			"ParamAngleZ":     angle_z        = p
			"ParamBrowLY":     brow_l_y       = p
			"ParamBrowRY":     brow_r_y       = p
			"ParamBrowLForm":  brow_l_form    = p
			"ParamBrowRForm":  brow_r_form    = p
			"ParamMouthOpenY": mouth_open     = p
			"ParamMouthForm":  mouth_form     = p
			"ParamBreath":     breath_param   = p
			"EyeTransition":   eye_transition = p

	for part in model.get_part_opacities():
		if part.id == "Part8":
			part8 = part

	voiced   = VOICE.has(animation)
	voice_at = float(VOICE_AT.get(animation, 0.0))
	keys     = _keys_for(animation)

	if voiced:
		_prepare_voice()

	_check_loop_match()

	model_ready = true
	_apply_pose(keys[0])        # first frame = the start pose, not neutral
	print("Recorder ready — animation:", animation,
		" | clip:", snappedf(keys[keys.size() - 1]["t"], 0.01), "s",
		(" | voice in at %.2fs" % voice_at) if voiced else " | silent")


func _keys_for(name: String) -> Array:
	match name:
		"follow":   return KEYS_FOLLOW
		"raid":     return KEYS_RAID
		"donation": return KEYS_DONATION
		"wake":     return KEYS_WAKE
		"seq1":     return KEYS_SEQ1
		"seq2":     return KEYS_SEQ2
		"seq4":     return KEYS_SEQ4
		"seq5":     return KEYS_SEQ5
		"seq6":     return KEYS_SEQ6
		"demo":     return KEYS_DEMO
		_:          return KEYS_SUB


# The Short only loops if seq6 lands exactly on seq1's first
# frame. Cheap to check, expensive to notice late.
func _check_loop_match():
	var a = KEYS_SEQ1[0]
	var b = KEYS_SEQ6[KEYS_SEQ6.size() - 1]
	var bad : Array = []
	for c in CH:
		if abs(float(a[c]) - float(b[c])) > 0.0001:
			bad.append(c)
	if abs(float(a["el"]) - float(b["el"])) > 0.0001:
		bad.append("el")
	if bad.is_empty():
		print("Loop check: seq6 lands on seq1 frame 1 — clean cut.")
	else:
		push_warning("Loop check: seq1/seq6 differ on " + str(bad) + " — the Short will jump.")


# =========================================================
# VOICE — loads the line's .wav and its phoneme timeline.
# Mouth OPENING comes from the audio, SHAPE from the phonemes.
# =========================================================

func _prepare_voice():
	var path = voice_dir.path_join(VOICE[animation])
	var stream = _load_wav(path)

	if stream == null:
		push_warning("No voice at " + path + " — recording this sequence silently.")
		return

	player.stream = stream
	voice_rate    = stream.mix_rate
	voice_frame   = 4 if stream.stereo else 2
	voice_len     = float(stream.data.size()) / float(voice_rate * voice_frame)

	phoneme_timeline = _load_phonemes(path.get_basename() + ".json")
	print("Voice: ", path, " | ", voice_rate, " Hz | ",
		snappedf(voice_len, 0.01), "s | phonemes: ",
		phoneme_timeline.size() if not phoneme_timeline.is_empty() else "none (amplitude only)")

	var clip_len = float(keys[keys.size() - 1]["t"])
	if voice_at + voice_len > clip_len + 0.05:
		push_warning("Voice runs %.2fs past the end of this clip — extend the last keys."
			% (voice_at + voice_len - clip_len))


# The PC already builds this timeline for the live avatar; for a recording it
# comes from a JSON file written beside the .wav, same shape as the PHONEME:
# stream in main.gd. Missing file = amplitude-only mouth.
func _load_phonemes(path: String) -> Array:
	if not FileAccess.file_exists(path):
		return []
	var f = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return []
	var txt = f.get_as_text()
	f.close()
	var data = JSON.parse_string(txt)
	if typeof(data) != TYPE_ARRAY:
		push_warning("Phoneme file is not a JSON array: " + path)
		return []
	for item in data:
		if typeof(item) != TYPE_DICTIONARY or not item.has("p") or not item.has("t"):
			push_warning("Phoneme file has a bad entry: " + path)
			return []
	return data


# Parses the RIFF chunks rather than assuming a 44-byte header,
# so a re-rendered or resampled take still loads and the real
# sample rate is used for the amplitude window.
func _load_wav(path: String) -> AudioStreamWAV:
	if not FileAccess.file_exists(path):
		return null

	var f = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null

	if f.get_buffer(4).get_string_from_ascii() != "RIFF":
		f.close()
		push_warning("Not a RIFF file: " + path)
		return null
	f.get_32()                                              # riff size
	if f.get_buffer(4).get_string_from_ascii() != "WAVE":
		f.close()
		push_warning("Not a WAVE file: " + path)
		return null

	var rate     := 0
	var channels := 1
	var bits     := 16
	var pcm      := PackedByteArray()

	while f.get_position() + 8 <= f.get_length():
		var id   = f.get_buffer(4).get_string_from_ascii()
		var size = f.get_32()
		var next = f.get_position() + size + (size & 1)      # chunks are word-aligned
		if id == "fmt ":
			f.get_16()                                       # format tag
			channels = f.get_16()
			rate     = f.get_32()
			f.get_32()                                       # byte rate
			f.get_16()                                       # block align
			bits     = f.get_16()
		elif id == "data":
			pcm = f.get_buffer(size)
		f.seek(next)
	f.close()

	if pcm.is_empty() or rate <= 0:
		push_warning("No PCM data in " + path)
		return null
	if bits != 16:
		push_warning(path + " is " + str(bits) + "-bit; Chatterbox writes 16-bit PCM.")
		return null

	var stream := AudioStreamWAV.new()
	stream.data     = pcm
	stream.format   = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = rate
	stream.stereo   = channels == 2
	return stream


func _process(delta):
	if not model_ready:
		return

	breathe(delta)

	if not playing and not finished:
		lead_t += delta
		_apply_pose(keys[0])
		if lead_t >= lead_in:
			playing   = true
			anim_time = 0.0
	elif playing:
		anim_time += delta

		# her wav starts partway into the clip, not at frame 1
		if voiced and not voice_started and anim_time >= voice_at:
			if player.stream != null:
				player.play()
			voice_started = true
		if voice_started and not voice_done and not player.playing:
			voice_done = true          # hand the mouth back to the keys

		_apply_pose(_sample(anim_time))
		if anim_time >= keys[keys.size() - 1]["t"]:
			if loop:
				anim_time     = 0.0
				voice_started = false
				voice_done    = false
				player.stop()
			else:
				playing  = false
				finished = true
	else:
		_apply_pose(keys[keys.size() - 1])   # hold final pose
		if tail > 0.0:
			tail_t += delta
			if tail_t >= tail:
				get_tree().quit()            # ends the Movie Maker file cleanly

	if _audio_owns_mouth():
		_update_lipsync()

	model.advance(delta)


# True only while she is actually speaking. Before the voice comes
# in and after it finishes, the KEYS own the mouth — that is how
# seq1 sleeps with her mouth open and seq6 settles back onto it.
func _audio_owns_mouth() -> bool:
	return voiced and voice_started and not voice_done


# =========================================================
# LIP SYNC — ported from main.gd. Reads the amplitude of the
# PCM around the playback head; no PC, no MOUTH: messages.
# =========================================================

func _update_lipsync():
	if not mouth_open:
		return

	if not player.playing:
		mouth_open.value = lerp(mouth_open.value, 0.0, 0.15)
		return

	var amp          := 0.0
	var playback_pos  = player.get_playback_position()
	var stream        = player.stream as AudioStreamWAV

	if stream and stream.data.size() > 0:
		var frame_idx = int(playback_pos * voice_rate)
		var window   := 128
		var byte_start = clamp((frame_idx - window / 2) * voice_frame, 0, stream.data.size() - 2)
		var byte_end   = clamp(byte_start + window * voice_frame, 0, stream.data.size())

		var sum   := 0.0
		var count := 0
		var i      = byte_start
		while i < byte_end - 1:
			var lo     = stream.data[i]
			var hi     = stream.data[i + 1]
			var sample = (hi << 8) | lo
			if sample > 32767:
				sample -= 65536
			sum   += abs(sample)
			count += 1
			i     += voice_frame          # left channel only when stereo
		if count > 0:
			var raw_amp = (sum / count) / 32767.0
			amp = clamp(raw_amp * 25.0, 0.0, 1.0)

	# With phonemes the VISEME picks the shape and the amplitude only decides
	# how far it goes — so an "m" stays shut however loud she is, and "a" opens
	# wide where a flat amplitude mouth just gaped at everything.
	var target_open := amp
	if not phoneme_timeline.is_empty():
		var v = _current_viseme(playback_pos)
		target_open = float(v["open"]) * clamp(amp * 2.5, 0.0, 1.0)
		if mouth_form:
			var form_target = clamp(key_mf + float(v["form"]) * 0.6, -1.0, 1.0)
			mouth_form.value = lerp(mouth_form.value, form_target, 0.25)

	mouth_open.value = lerp(mouth_open.value, target_open, 0.5)


# =========================================================
# VISEME — copied from main.gd so the Short's mouth and the
# live stream's mouth are shaped by the same table.
# =========================================================

func _current_viseme(playback_time: float) -> Dictionary:
	if phoneme_timeline.is_empty():
		return { "open": 0.4, "form": 0.0 }

	var current = phoneme_timeline[0]
	for item in phoneme_timeline:
		if playback_time >= float(item["t"]):
			current = item
		else:
			break

	return _map_phoneme_to_viseme(str(current["p"]))


func _map_phoneme_to_viseme(p: String) -> Dictionary:
	var s = p.to_lower()

	if s in ["a","ɑ","æ","ɐ","ɑː"]:
		return { "open": 1.0, "form": 0.0 }
	if s in ["o","ɔ","oʊ","ʊ","u","uː","ɔː"]:
		return { "open": 0.5, "form": -0.25 }
	if s in ["i","ɪ","e","ɛ","eɪ","aɪ","iː"]:
		return { "open": 0.6, "form": 0.6 }
	if s in ["m","b","p"]:
		return { "open": 0.0, "form": 0.0 }
	if s in ["f","v","θ","ð"]:
		return { "open": 0.25, "form": 0.3 }
	if s in ["s","z","ʃ","ʒ"]:
		return { "open": 0.3, "form": 0.4 }

	return { "open": 0.35, "form": 0.0 }


# =========================================================
# TIMELINE — Catmull-Rom (continuous velocity through keys)
# =========================================================

func _spline(p0: float, p1: float, p2: float, p3: float, t: float) -> float:
	var t2 = t * t
	var t3 = t2 * t
	return 0.5 * ((2.0 * p1) \
		+ (-p0 + p2) * t \
		+ (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 \
		+ (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3)


func _sample(time: float) -> Dictionary:
	var n = keys.size()
	if time <= keys[0]["t"]:
		return keys[0]
	if time >= keys[n - 1]["t"]:
		return keys[n - 1]

	var i = 0
	for j in range(n - 1):
		if time >= keys[j]["t"] and time <= keys[j + 1]["t"]:
			i = j
			break

	var p1 = keys[i]
	var p2 = keys[i + 1]
	var p0 = keys[i - 1] if i > 0 else p1
	var p3 = keys[i + 2] if i + 2 < n else p2

	var span = p2["t"] - p1["t"]
	var lt   = 0.0 if span <= 0.0 else (time - p1["t"]) / span

	var out = {}
	for c in CH:
		out[c] = clamp(_spline(p0[c], p1[c], p2[c], p3[c], lt), LO[c], HI[c])
	out["el"] = clamp(_spline(p0.get("el", p0["eo"]), p1.get("el", p1["eo"]), p2.get("el", p2["eo"]), p3.get("el", p3["eo"]), lt), 0.0, 1.4)
	out["hx"] = clamp(_spline(p0.get("hx", 0.0), p1.get("hx", 0.0), p2.get("hx", 0.0), p3.get("hx", 0.0), lt), HX_LO, HX_HI)
	return out


func _apply_pose(p: Dictionary):
	_face(p["eo"], p["br"], p["rd"])
	_pset(eye_l_open, p.get("el", p["eo"]))
	_pset(eyeball_x, p["lx"])
	_pset(eyeball_y, p["ly"])
	_pset(angle_x, p.get("hx", 0.0))
	_pset(angle_y, p["hy"])
	_pset(angle_z, p["hz"])
	_mouth(p["mo"], p["mf"])


# =========================================================
# POSE / UTIL
# =========================================================

func _face(eye_open: float, brow: float, red: float):
	_pset(eye_l_open, eye_open)
	_pset(eye_r_open, eye_open)
	_pset(part8, red)
	_pset(eye_transition, red * 30.0)
	_pset(brow_l_y, brow)
	_pset(brow_r_y, brow)
	_pset(brow_l_form, brow)
	_pset(brow_r_form, brow)


# While she is speaking the audio owns mouth OPEN, and with a phoneme
# file the visemes own FORM too (the keys only bias it through key_mf).
# Writing the key value here first would reset the lerp in
# _update_lipsync() every frame and cap the mouth at half amplitude.
func _mouth(open_v: float, form_v: float):
	key_mf = form_v
	if not _audio_owns_mouth():
		_pset(mouth_open, open_v)
		_pset(mouth_form, form_v)
		return
	if phoneme_timeline.is_empty():
		_pset(mouth_form, form_v)


func breathe(delta):
	if not breath_param:
		return
	breath_time += delta * breath_speed
	breath_param.value = (cos(breath_time) * -0.5) + 0.5


func _pset(p, v: float):
	if p:
		p.value = v
