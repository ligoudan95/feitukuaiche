extends Node

signal triggered(id: String)

# Short, non-musical mechanical effects. Generate the mono buffers once at startup.
const RATE := 22050
const DURATIONS := {"shot": 0.19, "hit": 0.09, "warning": 0.33, "loot": 0.18, "install": 0.42, "claim": 0.52}
var players := {}

func _ready() -> void:
    for id in DURATIONS:
        var player := AudioStreamPlayer.new()
        player.stream = _effect(id, DURATIONS[id])
        player.max_polyphony = 2
        player.volume_db = -7.0 if id == "warning" else -10.0
        add_child(player)
        players[id] = player

func apply_volume(settings: Dictionary) -> void:
    for id in players:
        var channel: float = settings.warning if id == "warning" else settings.interaction
        var gain: float = settings.master * channel / 10000.0
        players[id].volume_db = (-7.0 if id == "warning" else -10.0) + linear_to_db(maxf(0.00001, gain))

func play(id: String) -> void:
    players[id].play()
    triggered.emit(id)

func _effect(id: String, duration: float) -> AudioStreamWAV:
    var rng := RandomNumberGenerator.new()
    rng.seed = id.hash()
    var pcm := PackedByteArray()
    var frames := int(duration * RATE)
    pcm.resize(frames * 2)
    var low := 0.0
    for i in frames:
        var t := float(i) / RATE
        var noise := rng.randf_range(-1, 1)
        low = lerpf(low, noise, 0.22)
        var v := 0.0
        match id:
            "shot":
                v = (noise * exp(-90 * t) + low * 1.6 + sin(TAU * t * (148 - 290 * t)) * 0.55) * exp(-21 * t)
            "hit":
                v = (noise + sin(TAU * t * 1650) * 0.5) * exp(-46 * t)
            "warning":
                var pulse := fmod(t, 0.165)
                v = 0.75 * sin(TAU * pulse * (735 + 940 * pulse)) * exp(-18 * pulse)
            "loot":
                v = (noise * 0.4 + sin(TAU * t * (870 + t * 3500))) * exp(-23 * t)
            "install":
                var strike := fmod(t, 0.21)
                v = (low * 1.8 + sin(TAU * strike * 282) * 0.75 + sin(TAU * strike * 869) * 0.35) * exp(-24 * strike)
            "claim":
                v = (sin(TAU * t * 1040) + sin(TAU * t * 2731) * 0.32 + low * 0.3) * exp(-8 * t)
        v *= minf(1.0, (duration - t) * 100.0)
        pcm.encode_s16(i * 2, roundi(clampf(v, -1, 1) * 30000))
    var stream := AudioStreamWAV.new()
    stream.mix_rate = RATE
    stream.format = AudioStreamWAV.FORMAT_16_BITS
    stream.data = pcm
    return stream
