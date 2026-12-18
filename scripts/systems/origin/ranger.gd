extends Node3D
## 统一使用新版造型。按各自骨段的静置方向解算动作，保留原始 T/A 姿差异。
const F = preload("forms.gd")
const NAMES := ["林源","石岳","伊斯克拉","霜见","清鸢"]
const COLORS := ["ffd165","ffa462","ff592f","8de9ff","9bfe99"]
const HEIGHTS := [151,165,149,147,136]
var rig: Skeleton3D
var wrist: Node3D
var phase := 0.0
var clock := 0.0
var slots := []
var number: int
var speed := 0.0
var focus := 0.0
var recoil := 0.0
var travel := 0.0
var action := ""
var fall := 0.0
var relative_yaw := 0.0
var tilt := 0.0
var grip := Vector3.ZERO
var indices := {}
var offsets := {}

func _init(index:=1):
	number = clampi(index,1,5)
	var model: Node3D = load("res://assets/origin/ranger_%d.scn"%number).instantiate()
	add_child(model)
	rig = model.find_children("*","Skeleton3D",true,false)[0]
	for i in rig.get_bone_count():
		var id := rig.get_bone_name(i)
		indices[id] = i
		offsets[id] = rig.get_bone_rest(i).origin
	var band := BoneAttachment3D.new()
	rig.add_child(band)
	band.bone_idx = indices.LeftHand
	var axis: Vector3 = offsets.LeftHand.normalized()
	var ring := F.pivot(band,-axis*2.4)
	ring.quaternion = Quaternion(Vector3.UP,axis)
	var r: float = [3.8,5.1,3.4,4.8,3.3][number-1]
	if number!=3:
		F.part(ring,"tube",Vector3.ZERO,Vector3(r,3.1,r),"222e47")
		for s in [-1,1]:
			F.part(ring,"tube",Vector3.UP*s*2.7,Vector3(r+0.3,0.4,r+0.3),"bf9956")
		for i in 6:
			var a := i*TAU/6
			slots.append(F.part(ring,"box",Vector3(cos(a),0,-sin(a))*r,Vector3(0.46,1.96,0.75),"ffbf51",Vector3(0,i*60,0),0.5))
	else:
		# 终身能力者由手臂刻印发射，不戴恒源手环。
		for i in 4:
			slots.append(F.part(ring,"gem",Vector3(0,-1.5*i,r),Vector3(0.8,2,0.75),"ff8929",Vector3(0,0,36),1.1))
	wrist = F.pivot(ring,Vector3(0,1,r+0.5))
	pose(0,0,false,Color.WHITE)

func emitter() -> Vector3:
	# 骨骼挂件在渲染前刷新，物理步的激光直接用本步手骨姿态。
	var local: Vector3 = wrist.get_parent().transform*wrist.position
	return rig.to_global(rig.get_bone_global_pose(indices.LeftHand)*local)

func _rot(id: String, q: Quaternion):
	rig.set_bone_pose_rotation(indices[id],q.normalized())

func _x(a: float) -> Quaternion:
	return Quaternion(Vector3.RIGHT,a)

func _z(a: float) -> Quaternion:
	return Quaternion(Vector3.BACK,a)

func _y(a: float) -> Quaternion:
	return Quaternion(Vector3.UP,a)

func pose(dt: float, velocity: float, aiming: bool, tint: Color):
	clock += dt
	speed = lerpf(speed,minf(velocity,1.0),1-exp(-dt*12))
	focus = lerpf(focus,float(aiming),1-exp(-dt*15))
	recoil = maxf(0,recoil-dt*3.6)
	var stride := smoothstep(0.0,0.29,speed)
	var run := smoothstep(0.41,0.92,speed)
	var step_rate := lerpf(1.25,2.09,run)
	phase = fmod(phase+TAU*dt*step_rate*stride,TAU)
	var breath := sin(clock*2.75)
	var lift := sin(travel*PI) if action!="" else 0.0
	var climbing := action=="climb"
	var slump := smoothstep(0,0.94,fall)
	var bend := -0.04-0.23*run+0.025*breath-0.21*focus-0.58*lift+0.32*recoil-0.8*slump
	var twist := 0.14*cos(phase)*stride-0.21*focus
	var turn := sin(relative_yaw)*0.48*focus
	var hips: Vector3 = offsets.Hips
	var bounce := 1.2 + 2.2*stride + (2.6+3*run)*cos(phase*2+0.47*run)*stride
	hips.y -= bounce+focus*3.1+slump*hips.y*0.72+lift*8.0
	hips.x += 1.9*stride*sin(phase)
	rig.set_bone_pose_position(indices.Hips,hips)
	_rot("Hips",_y(turn))
	_rot("Spine",_x(bend*0.46)*_y(twist*0.5-turn*0.5))
	_rot("Spine1",_x(bend*0.36)*_y(twist*0.5-turn*0.5))
	_rot("Spine2",_x(bend*0.18)*_z(0.025*breath+0.04*stride*sin(phase)))
	_rot("Neck",_x(-bend*0.36))
	_rot("Head",_x(-bend*0.58+tilt*focus*0.5-0.37*slump)*_y(-twist*0.9+sin(clock*1.6)*0.08*(1-stride)*(1-focus)))
	for side in ["Left","Right"]:
		var sign_x := -1.0 if side=="Left" else 1.0
		var cycle := fmod(phase/TAU+(0.5 if side=="Left" else 0.0),1.0)
		var wave := cos(cycle*TAU)
		_leg(side,cycle,stride,run,lift,climbing,slump,hips.y,sign_x)
		var pitch := -wave*stride*(0.41+run*0.43)-0.21-0.38*run+0.04*sin(clock*2.7)
		var flex := 0.22+stride*0.37+run*0.68
		var spread := 0.105+0.07*run
		if number==4:
			spread += 0.135*(1-focus)
		if side=="Left":
			pitch = lerpf(pitch,1.39-bend+tilt,focus)
			flex = lerpf(flex,0.23,focus)
		else:
			pitch = lerpf(pitch,0.12,focus)
			flex = lerpf(flex,1.36,focus)
			spread += focus*0.26
		if action!="":
			var reach := smoothstep(0,0.21,travel)*(1-smoothstep(0.70,1,travel))
			if climbing:
				var pull := smoothstep(0.28,0.75,travel)
				pitch = lerpf(pitch,lerpf(2.34,0.35,pull)+sign_x*0.13,reach)
				flex = lerpf(flex,0.28+0.6*lift,reach)
				spread += 0.14*lift
			else:
				var plant := 1.0-smoothstep(0.18,0.61,travel)
				pitch = lerpf(pitch,(-0.94+plant*1.97) if sign_x<0 else (1.12-1.35*plant),reach)
				flex = lerpf(flex,0.24+0.32*lift,reach)
				spread += 0.54*lift
		pitch = lerpf(pitch,1.72,slump)
		_arm(side,pitch,flex,sign_x*spread)
		if climbing:
			_grip_ledge(side,sign_x)
	for slot in slots:
		slot.material_override = F.paint(tint if aiming else Color(COLORS[number-1]),1.7 if aiming else 0.6)

func _arm(side: String, pitch: float, flex: float, spread: float):
	var a: Vector3 = offsets[side+"ForeArm"]
	var b: Vector3 = offsets[side+"Hand"]
	var upper := _z(spread)*_x(pitch)*Quaternion(a.normalized(),Vector3.DOWN)
	var lower := _z(spread)*_x(pitch+flex)*Quaternion(b.normalized(),Vector3.DOWN)
	_rot(side+"Arm",upper)
	_rot(side+"ForeArm",upper.inverse()*lower)
	_rot(side+"Hand",_x(0.01))

func _grip_ledge(side: String, s: float):
	# Two-bone reach in shoulder space. Relax the grip as the chest clears the lip.
	var contact := smoothstep(0.08,0.22,travel)*(1-smoothstep(0.41,0.59,travel))
	if contact<=0.0:
		return
	var parent := rig.get_bone_global_pose(indices[side+"Shoulder"])
	var goal: Vector3 = parent.affine_inverse()*(grip+Vector3(s*18,2,0))-offsets[side+"Arm"]
	var upper: Vector3 = offsets[side+"ForeArm"]
	var lower: Vector3 = offsets[side+"Hand"]
	var a := upper.length()
	var b := lower.length()
	var dist := clampf(goal.length(),absf(a-b)+0.01,a+b-0.02)
	var axis := goal.normalized()
	var pole := Vector3(s*0.58,-1,0.33).slide(axis).normalized()
	var proj := (a*a+dist*dist-b*b)/(2*dist)
	var elbow := axis*proj+pole*sqrt(maxf(0,a*a-proj*proj))
	var arm_q := Quaternion(upper.normalized(),elbow.normalized())
	var fore_q := arm_q.inverse()*Quaternion(lower.normalized(),(axis*dist-elbow).normalized())
	var i: int = indices[side+"Arm"]
	var j: int = indices[side+"ForeArm"]
	rig.set_bone_pose_rotation(i,rig.get_bone_pose_rotation(i).slerp(arm_q,contact))
	rig.set_bone_pose_rotation(j,rig.get_bone_pose_rotation(j).slerp(fore_q,contact))

func _leg(side: String, cycle: float, stride: float, run: float, lift: float, climb: bool, slump: float, hip_y: float, sign_x: float):
	var thigh: Vector3 = offsets[side+"Leg"]
	var calf: Vector3 = offsets[side+"Foot"]
	var a := thigh.length()
	var b := calf.length()
	var support := lerpf(0.52,0.31,run)
	var swing := clampf((cycle-support)/(1-support),0,1)
	var step := (1-2*cycle/support) if cycle<support else (-cos(PI*swing))
	var reach := (29+12*run)*stride*step
	var travel_dir := relative_yaw*focus
	var side_reach := sin(travel_dir)*reach
	reach *= cos(travel_dir)
	var raise := (10+21*run)*stride*pow(sin(PI*swing),2)
	var v := hip_y-9.4-raise
	var d := clampf(Vector3(v,reach,side_reach).length(),absf(a-b)+0.01,a+b-0.02)
	var angle := atan2(reach,v)
	var knee := acos(clampf((d*d-a*a-b*b)/(2*a*b),-1,1))
	var upper := angle+acos(clampf((a*a+d*d-b*b)/(2*a*d),-1,1))
	var tuck := 1.05 if climb else 1.45
	upper = lerpf(upper,tuck+sign_x*0.48,lift)
	knee = lerpf(knee,1.75+sign_x*0.35,lift)
	knee = lerpf(knee,1.93,slump)
	upper = lerpf(upper,0.48,slump)
	var spread := (0.042+0.12*focus+lift*0.15)*sign_x-atan2(side_reach,v)
	# Bend in the sagittal plane while preserving the lateral spacing of each boot.
	var high := _z(spread)*_x(upper-atan2(-thigh.z,-thigh.y))
	var low := _z(spread)*_x(upper-knee-atan2(-calf.z,-calf.y))
	_rot(side+"UpLeg",high)
	_rot(side+"Leg",high.inverse()*low)
	_rot(side+"Foot",low.inverse()*_x(-0.74*raise/32.0-0.55*lift-0.92*slump))
