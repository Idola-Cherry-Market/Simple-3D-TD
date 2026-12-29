extends Node
## 程序化音效：不依赖外部音频文件，使用内存中的 16-bit PCM WAV。

const SAMPLE_RATE := 22050
static var _cache: Dictionary = {}

var _players: Dictionary = {}
var enabled := true
var volume := 0.7


func configure(p_enabled: bool, p_volume: float) -> void:
	enabled = p_enabled
	volume = clampf(p_volume, 0.0, 1.0)


func play(key: String) -> void:
	if not enabled or volume <= 0.001:
		return
	if not _cache.has(key):
		_cache[key] = _generate(key)
	var stream: AudioStreamWAV = _cache[key]
	if stream == null:
		return
	if not _players.has(key):
		var player := AudioStreamPlayer.new()
		player.name = "Sound_" + key
		add_child(player)
		_players[key] = player
	var p: AudioStreamPlayer = _players[key]
	if p.playing:
		return
	p.stream = stream
	p.volume_db = linear_to_db(volume * _gain(key))
	p.play()


func _gain(key: String) -> float:
	match key:
		"shoot": return 0.18
		"hit": return 0.14
		"ui": return 0.25
		_: return 0.45


const SPECS := {
	"ui": [520.0, 660.0, 0.07, "sine"],
	"place": [330.0, 440.0, 0.13, "triangle"],
	"upgrade": [440.0, 880.0, 0.18, "triangle"],
	"sell": [520.0, 260.0, 0.14, "sine"],
	"shoot": [720.0, 480.0, 0.055, "sine"],
	"hit": [220.0, 140.0, 0.05, "square"],
	"kill": [380.0, 620.0, 0.11, "triangle"],
	"leak": [180.0, 90.0, 0.25, "saw"],
	"wave": [300.0, 600.0, 0.22, "triangle"],
	"win": [440.0, 880.0, 0.45, "sine"],
	"lose": [300.0, 110.0, 0.45, "saw"]
}


func _generate(key: String) -> AudioStreamWAV:
	var spec: Array = SPECS.get(key, [440.0, 440.0, 0.1, "sine"])
	var f0: float = spec[0]
	var f1: float = spec[1]
	var duration: float = spec[2]
	var waveform: String = spec[3]
	var count := int(SAMPLE_RATE * duration)
	var buffer := PackedByteArray()
	buffer.resize(count * 2)
	for i in count:
		var t := float(i) / float(SAMPLE_RATE)
		var progress := float(i) / float(maxi(1, count - 1))
		var freq := f0 + (f1 - f0) * progress
		var phase := 2.0 * PI * (f0 * t + 0.5 * (f1 - f0) * t * progress)
		var sample := 0.0
		match waveform:
			"square": sample = 1.0 if fmod(phase, TAU) < PI else -1.0
			"triangle": sample = 1.0 - 4.0 * absf(fmod(phase / TAU + 0.25, 1.0) - 0.5)
			"saw": sample = 2.0 * fmod(phase / TAU, 1.0) - 1.0
			_: sample = sin(phase)
		var envelope := (1.0 - progress) * minf(1.0, t / 0.006)
		var value := int(clampf(sample * envelope, -1.0, 1.0) * 24000.0)
		buffer[i * 2] = value & 0xFF
		buffer[i * 2 + 1] = (value >> 8) & 0xFF

	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.data = buffer
	return wav
