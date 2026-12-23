extends Node2D

const SCRIPT_VERSION = 2.7

# =========================================================
# MODEL
# =========================================================

@onready var model          : GDCubismUserModel = $Sprite2D/GDCubismUserModel
@onready var player         : AudioStreamPlayer = $Node/VoicePlayer
@onready var ears_node                          = $Sprite2D/GDCubismUserModel/Ears
@onready var eyes_node                          = $Sprite2D/GDCubismUserModel/Eyes
@onready var idle_node                     = $Sprite2D/GDCubismUserModel/Idle

# The node that actually draws her, for ghost mode's fade. If modulate on the
# Sprite2D turns out not to affect the Cubism render in your setup, point this
# at `self` instead — the fade only ever touches `modulate.a`.
@onready var avatar         : CanvasItem        = $Sprite2D

var model_ready := false

# =========================================================
# PARAMETERS - only what main script owns
# =========================================================

var breath_param
var mouth_open
var mouth_form

# =========================================================
# AUDIO / WEBSOCKET / PHONEMES
# =========================================================

var socket          := WebSocketPeer.new()
var audio_buffer    := PackedByteArray()
var receiving_audio := false
var talking         := false
var phoneme_timeline: Array = []
var mouth_frames    := 0        # MOUTH messages this line — counted for the log only
var audio_duration  := 0.0
var reconnect_timer := 0.0
var reconnect_interval := 3.0

# A keepalive to the PC, which ignores it. Once a second is plenty: it used
# to go out every frame, 60 times a second.
const PING_INTERVAL_S := 1.0
var ping_timer        := 0.0

# How often to look whether the Live2D model has loaded. It used to be asked
# every frame until it had.
const MODEL_POLL_S := 0.1
var ws_connected    := false    # for the action log: say it once, not per frame

# What she actually looks like, written to the action log on a clock: twice a
# second while her voice plays, every few seconds otherwise. Sampled, not
# per frame — enough to see where her eyes and head were during each line.
const STATE_TALKING_S := 0.5
const STATE_IDLE_S    := 3.0
var state_timer       := 0.0
var was_playing       := false
var playing_line      := ""      # the req_id of the audio in the player

# She keeps her talking stance (eyes and head on him, no idle wandering, no
# micro expressions) until her voice has actually finished. END only means
# the last audio chunk has ARRIVED: the line is played after it. Calling
# stop_talking() at END released her the moment she started speaking — the
# 2026-11-12 avatar log had attention on him in 0 of 577 samples taken
# while her voice played, and idle looks in most of them.
var hold_talking_stance := false

# The audio server runs on the PC (AUDIO_SERVER_HOST = "0.0.0.0", port 9000)
# and so does Godot, so localhost is right. 192.168.1.154 is the NOTEBOOK —
# that was correct only while the notebook did TTS, which it has not for a
# while. If Godot ever runs on another machine, this becomes the PC's IP.
var ws_url := "ws://localhost:9000/ws/audio"

# The rate the PCM actually arrives at. The PC sends RATE:<int> with the first
# sentence of every utterance; this default is what an older PC build, which
# sends none, is assumed to be using.
var sample_rate := 24000

# =========================================================
# GHOST MODE
# =========================================================
#
# The PC sends SHOW:percent:fade_ms before START and after END when it is
# started with --ghost. Without it, only SHOW:100:0 once on connect, which
# brings her back if the session before was a ghost one and left her hidden.
#
# Visibility follows the UTTERANCE, not the amplitude: alpha driven from MOUTH
# would strobe, because speech hits zero between syllables several times a
# word. MOUTH keeps doing the mouth.

var ghost_mode    := false
var fade_from     := 1.0
var fade_to       := 1.0
var fade_elapsed  := 0.0
var fade_duration := 0.0

# =========================================================
# BREATH
# =========================================================

var breath_time  := 0.0
var breath_speed := 1.1


# =========================================================
# READY
# =========================================================

func _ready():
	print("Ravyn avatar script version:", SCRIPT_VERSION)
	randomize()
	print("Connecting WebSocket")
	socket.connect_to_url(ws_url)
	ActionLog.add("avatar_start", {"version": SCRIPT_VERSION})
	call_deferred("_wait_for_model")


# =========================================================
# INITIALIZATION
# =========================================================

func _wait_for_model():
	var params = model.get_parameters()
	while params.is_empty():
		await get_tree().create_timer(MODEL_POLL_S).timeout
		params = model.get_parameters()

	for p in params:
		match p.id:
			"ParamBreath":     breath_param = p
			"ParamMouthOpenY": mouth_open   = p
			"ParamMouthForm":  mouth_form   = p

	model_ready = true
	idle_node.eyes_node        = eyes_node
	idle_node.mouth_form_param = mouth_form
	eyes_node.idle_node 	   = idle_node
	print("mouth_form:", mouth_form != null)


# =========================================================
# MAIN LOOP
# =========================================================

func _process(delta):
	if not model_ready:
		return

	_handle_websocket()
	breathe(delta)
	_update_visibility(delta)
	_update_lipsync()
	_update_talking_stance()
	_log_state(delta)
	model.advance(delta)


# =========================================================
# WEBSOCKET
# =========================================================

func _handle_websocket():
	socket.poll()
	var state = socket.get_ready_state()

	if state == WebSocketPeer.STATE_OPEN:
		reconnect_timer = 0.0
		ping_timer += get_process_delta_time()
		if ping_timer >= PING_INTERVAL_S:
			ping_timer = 0.0
			socket.send_text("ping")
		if not ws_connected:
			ws_connected = true
			ActionLog.add("connected")

		while socket.get_available_packet_count():
			var pkt = socket.get_packet()

			if socket.was_string_packet():
				var msg = pkt.get_string_from_utf8()

				# Whether a League game is on: she waits longer before
				# dozing off in one (idle.gd).
				if msg.begins_with("GAME:"):
					var live: bool = msg.substr(5) == "1"
					if live != idle_node.in_game:
						idle_node.in_game = live
						ActionLog.add("game", {"live": live})

				# Worn out (PC: temper sour or 3+ games): heavier lids.
				elif msg.begins_with("WEARY:"):
					var on: bool = msg.substr(6) == "1"
					if on != (eyes_node.weary_target > 0.5):
						eyes_node.set_weary(on)
						ActionLog.add("weary", {"on": on})

				# Which line this is: the PC's req_id, sent before START.
				elif msg.begins_with("LINE:"):
					ActionLog.line_id = msg.substr(5)

				elif msg == "START":
					talking         = true
					receiving_audio = true
					audio_buffer    = PackedByteArray()
					audio_duration  = 0.0
					mouth_frames    = 0
					phoneme_timeline.clear()
					ears_node.perk_up()
					idle_node.start_talking()
					# A new line while the last one still plays keeps the
					# stance; its own END decides when to let go.
					hold_talking_stance = false
					ActionLog.add("talk_start")

				# An END whose START was missed (a reconnect mid-line) has no
				# audio of its own: playing the buffer would repeat the line
				# before it.
				elif msg == "END" and receiving_audio:
					talking         = false
					receiving_audio = false
					_prepare_audio()
					audio_buffer = PackedByteArray()
					# Released when her voice ends — see _update_talking_stance.
					# Nothing to play (an empty line) releases her now.
					hold_talking_stance = player.playing
					if not hold_talking_stance:
						idle_node.stop_talking()
					ActionLog.add("talk_end", {
						"audio_s": snappedf(audio_duration, 0.01),
						"phonemes": phoneme_timeline.size(),
						"mouth_frames": mouth_frames})

				elif msg.begins_with("MOOD:"):
					var value = float(msg.split(":")[1])
					eyes_node.set_mood(float(msg.split(":")[1]))
					idle_node.set_mood(value)
					ActionLog.add("mood", {"value": value})

				elif msg.begins_with("TIRED:"):
					var value = float(msg.split(":")[1])
					eyes_node.set_tired(float(msg.split(":")[1]))
					idle_node.set_tired(value)
					ActionLog.add("tired", {"value": value})

				# A sub or a follow: wide eyes before her thank-you. The PC has
				# sent FACE:SURPRISED for them all along (services/audio_server.py
				# send_face) and eyes.gd had prepare_surprised() waiting, but
				# nothing here passed it on, so the face never showed (found
				# 2026-11-22 by the combined graph's message check).
				elif msg.begins_with("FACE:"):
					if msg.substr(5) == "SURPRISED":
						eyes_node.prepare_surprised()

				# Ghost mode: SHOW:percent:fade_ms. Sent only with --ghost.
				elif msg.begins_with("SHOW:"):
					var show_parts = msg.split(":")
					if show_parts.size() >= 3:
						_set_visibility(
							float(show_parts[1]) / 100.0,
							float(show_parts[2]) / 1000.0)
						ActionLog.add("visibility", {
							"percent": int(show_parts[1]),
							"fade_ms": int(show_parts[2])})

				# The rate the PCM is at, sent once per utterance with the
				# first sentence. Hardcoding 24000 was only right while the
				# TTS happened to run there.
				elif msg.begins_with("RATE:"):
					var rate_parts = msg.split(":")
					if rate_parts.size() >= 2:
						var rate = int(rate_parts[1])
						if rate > 0:
							sample_rate = rate

				elif msg.begins_with("PHONEME:"):
					var parts = msg.split(":")
					if parts.size() >= 3:
						var word_phoneme = parts[1]
						var t            = float(parts[2])
						var chars        = []
						var i            = 0
						while i < word_phoneme.length():
							if i + 1 < word_phoneme.length():
								var two = word_phoneme.substr(i, 2)
								if two in ["oʊ","eɪ","aɪ","ɔː","uː","iː","ɑː"]:
									chars.append(two)
									i += 2
									continue
							chars.append(word_phoneme[i])
							i += 1
						var char_duration = 0.18
						for idx in range(chars.size()):
							phoneme_timeline.append({
								"p": chars[idx],
								"t": t + idx * char_duration
							})

				# The mouth follows the audio itself (_update_lipsync) and the
				# phonemes; MOUTH frames are only counted, for the action log.
				elif msg.begins_with("MOUTH:"):
					mouth_frames += 1

			elif receiving_audio:
				audio_buffer.append_array(pkt)

		ActionLog.flush(socket)

	elif state == WebSocketPeer.STATE_CLOSED or state ==  WebSocketPeer.STATE_CLOSING:
		if ws_connected:
			ws_connected = false
			ActionLog.add("disconnected")
			_drop_unfinished_line()
		reconnect_timer += get_process_delta_time()
		if reconnect_timer >= reconnect_interval:
			reconnect_timer = 0.0
			print("Reconnect WebSocket...")
			socket = WebSocketPeer.new()
			socket.connect_to_url(ws_url)


# The PC went away between START and END, so END will never come: without this
# she keeps the talking stance, eyes locked on him, until a later line ends.
func _drop_unfinished_line() -> void:
	if not receiving_audio:
		return
	talking         = false
	receiving_audio = false
	audio_buffer    = PackedByteArray()
	# The line before may still be playing; its end lets go of the stance.
	hold_talking_stance = player.playing
	ActionLog.line_id   = playing_line if player.playing else ""
	if not hold_talking_stance:
		idle_node.stop_talking()


# =========================================================
# GHOST MODE — FADE
# =========================================================

func _set_visibility(target: float, seconds: float) -> void:
	if avatar == null:
		return

	# The first SHOW is what turns the fades on. Before one arrives she is
	# simply visible, which is what an older PC build gives.
	if not ghost_mode:
		ghost_mode = true
		print("The PC controls her visibility (SHOW)")

	fade_from     = avatar.modulate.a
	fade_to       = clamp(target, 0.0, 1.0)
	fade_duration = max(seconds, 0.0)
	fade_elapsed  = 0.0

	# A zero-length fade is a snap, not a division by zero.
	if fade_duration <= 0.0:
		_apply_alpha(fade_to)


func _update_visibility(delta: float) -> void:
	if not ghost_mode or avatar == null:
		return
	if fade_duration <= 0.0 or fade_elapsed >= fade_duration:
		return

	fade_elapsed += delta
	var t = clamp(fade_elapsed / fade_duration, 0.0, 1.0)

	# Smoothstep rather than linear: over 200ms a linear fade starts and stops
	# abruptly enough to read as a cut.
	t = t * t * (3.0 - 2.0 * t)
	_apply_alpha(lerp(fade_from, fade_to, t))


# =========================================================
# ACTION LOG — HER STATE, ON A CLOCK
# =========================================================

# =========================================================
# TALKING STANCE — HELD UNTIL HER VOICE ENDS
# =========================================================

func _update_talking_stance() -> void:
	if hold_talking_stance and not player.playing:
		hold_talking_stance = false
		idle_node.stop_talking()


func _log_state(delta: float) -> void:
	var playing: bool = player.playing
	if playing and not was_playing:
		ActionLog.add("voice_start")
		state_timer = STATE_TALKING_S      # sample at once
	elif was_playing and not playing:
		_log_state_now("state")
		ActionLog.add("voice_end")
		# Not when the next line has already announced itself: that id is its.
		if ActionLog.line_id == playing_line:
			ActionLog.line_id = ""
	was_playing = playing

	state_timer += delta
	if state_timer >= (STATE_TALKING_S if playing else STATE_IDLE_S):
		state_timer = 0.0
		_log_state_now("state")


func _log_state_now(kind: String) -> void:
	ActionLog.add(kind, {
		"voice": player.playing,
		"talking": idle_node.talking,
		"focus": idle_node.looking_at_user,
		"group": idle_node.current_group,
		"wandering": idle_node.looking or idle_node.holding,
		"expression": eyes_node.Expressions.keys()[eyes_node.current_expression],
		"face_override": eyes_node.face_override,
		"micro": idle_node.micro_active,
		"weary": snappedf(eyes_node.weary_amount, 0.01),
		"sleep": idle_node.Sleep.keys()[idle_node.sleep_state],
		"mood": snappedf(eyes_node.mood, 0.01),
		"tired": snappedf(eyes_node.tired, 0.01),
		"eye": [_value(idle_node.eyeX_param), _value(idle_node.eyeY_param)],
		"head": [_value(idle_node.headX_param), _value(idle_node.headY_param),
				 _value(idle_node.headZ_param)],
		"alpha": snappedf(avatar.modulate.a, 0.01) if avatar else 1.0,
	})


func _value(param) -> float:
	return snappedf(param.value, 0.01) if param else 0.0


func _apply_alpha(value: float) -> void:
	var tint = avatar.modulate
	tint.a = clamp(value, 0.0, 1.0)
	avatar.modulate = tint


# =========================================================
# AUDIO PREP
# =========================================================

func _prepare_audio():
	if audio_buffer.size() < 44:
		return

	var pcm        = audio_buffer.slice(44, audio_buffer.size())
	var stream     := AudioStreamWAV.new()
	stream.data    = pcm
	stream.format  = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = sample_rate
	stream.stereo  = false

	audio_duration = float(pcm.size()) / float(sample_rate * 2)

	player.stream = stream
	player.play()
	playing_line  = ActionLog.line_id


# =========================================================
# LIP SYNC
# =========================================================

func _update_lipsync():
	if not mouth_open:
		return

	if not player.playing:
		mouth_open.value = lerp(mouth_open.value, 0.0, 0.15)
		if mouth_form and not idle_node.mouth_flicker_active:
			mouth_form.value = lerp(mouth_form.value, 0.0, 0.1)
		return

	var amp          := 0.0
	var playback_pos  = player.get_playback_position()
	var stream        = player.stream as AudioStreamWAV

	if stream and stream.data.size() > 0:
		var sample_idx = int(playback_pos * sample_rate)
		var window     := 128
		var byte_start = clamp((sample_idx - window / 2) * 2, 0, stream.data.size() - 2)
		var byte_end   = clamp(byte_start + window * 2, 0, stream.data.size())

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
			i     += 2

		if count > 0:
			var raw_amp = (sum / count) / 32767.0
			amp = clamp(raw_amp * 25.0, 0.0, 1.0)

	mouth_open.value = lerp(mouth_open.value, amp, 0.5)

	if mouth_form:
		if not idle_node.mouth_flicker_active:
			var viseme = _current_viseme(playback_pos)
			mouth_form.value = lerp(mouth_form.value, viseme["form"], 0.25)


# =========================================================
# VISEME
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
# BREATH
# =========================================================

func breathe(delta):
	if not breath_param:
		return
	# Asleep, her chest follows the same breath as her head (idle.gd).
	if idle_node.sleep_breath >= 0.0:
		breath_param.value = idle_node.sleep_breath
		return
	breath_time       += delta * breath_speed
	breath_param.value = (cos(breath_time) * -0.5) + 0.5
