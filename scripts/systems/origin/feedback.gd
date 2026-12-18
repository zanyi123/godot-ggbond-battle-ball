extends Node3D
## 手环短音、反击提示和收束光屑。全部本地合成。
const F = preload("forms.gd")
var beam_sound := AudioStreamPlayer.new()
var notice := AudioStreamPlayer.new()
var impact := AudioStreamPlayer.new()
var capture := AudioStreamPlayer.new()
var was_ready := false
var sparks := []
var surge: MeshInstance3D
var burst_time := 0.0
var burst_origin := Vector3.ZERO

func _ready():
	voice(beam_sound,[147.0,149.0,147.0,149.0],0.24,-23,true)
	voice(notice,[523.25,659.25],0.10,-19)
	voice(impact,[121.0,87.0,69.0],0.07,-12)
	voice(capture,[392.0,493.88,587.33,783.99,987.77],0.137,-13)
	surge = F.part(self,"ring",Vector3.ZERO,Vector3.ONE,"ff6f39",Vector3.ZERO,1.05)
	for i in 22:
		var n := F.part(self,"gem",Vector3.ZERO,Vector3(2,5,2),"ffcea0")
		sparks.append(n)
		n.visible = false

func voice(player: AudioStreamPlayer, notes: Array, duration: float, volume: float, loop:=false):
	var wave := AudioStreamWAV.new()
	wave.format = AudioStreamWAV.FORMAT_16_BITS
	wave.mix_rate = 22050
	var samples := int(duration*wave.mix_rate)
	var data := PackedByteArray()
	data.resize(samples*2*notes.size())
	for j in notes.size():
		for i in samples:
			var t := float(i)/samples
			var angle: float = t*duration*TAU*notes[j]
			var env := smoothstep(0,0.06,t)*(1.0-smoothstep(0.42,1.0,t))
			var v := sin(angle)+0.24*sin(angle*2.0)+0.16*sin(angle*3.0)
			data.encode_s16((j*samples+i)*2,int(v*env*20000))
	wave.data = data
	if loop:
		wave.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wave.loop_end = samples*notes.size()
	player.volume_db = volume
	player.stream = wave
	add_child(player)

func burst(p: Vector3, tint: Color):
	burst_origin = p
	burst_time = 0.75
	capture.play()
	for n in sparks:
		n.material_override = F.paint(tint,1.2)

func tick(dt: float, firing: bool, charge: float, source: Vector3, wrist: Vector3):
	if firing != beam_sound.playing:
		if firing:
			beam_sound.play()
		else:
			beam_sound.stop()
	if charge>0.67 and not was_ready:
		notice.play()
	was_ready = charge>0.67
	surge.visible = charge>0.5
	surge.position = source+Vector3.UP*(99.0-89.0*charge)
	surge.scale = Vector3(1,0.33,1)*(138-87*charge)
	if burst_time <= 0:
		return
	burst_time = maxf(0,burst_time-dt)
	var t := 1-burst_time/0.75
	for i in sparks.size():
		var dir := Vector3(cos(i*2.4),sin(i*7.1)+0.72,sin(i*2.4))
		var n: MeshInstance3D = sparks[i]
		n.visible = burst_time>0
		n.position = burst_origin.lerp(wrist,t*t)+dir*96*sin(t*PI)
		n.rotation = Vector3(t*6,i,t*9)
