class_name SpiritAIBallPredictor
extends RefCounted
## 31号工单：球路短时预测（只读、纯值快照，不读取真实节点做决策回路）。
## 直线球/墙反射/高度窗先实现；追踪/回旋/操控球等未实现类型明确 unsupported，绝不拿当前位置冒充落点。

const DT := 1.0 / 30.0
const WALL_X_MIN: float = -650.0
const WALL_X_MAX: float = 650.0
const WALL_Y_MIN: float = -390.0
const WALL_Y_MAX: float = 390.0


static func snapshot_ball(ball: Variant) -> Dictionary:
	if ball == null or not is_instance_valid(ball):
		return {"state": "none"}
	var active: bool = bool(ball.get("is_active"))
	var owner = ball.get("owner_player")
	var attacker = ball.get("attacker_player")
	var pos: Vector2 = (ball as Node2D).global_position
	var dir: Vector2 = ball.get("ball_direction") if ball.get("ball_direction") is Vector2 else Vector2.ZERO
	var speed: float = float(ball.get("ball_speed")) if ball.get("ball_speed") != null else 0.0
	var z: float = float(ball.get("ball_z")) if ball.get("ball_z") != null else 0.0
	var z_half: float = float(ball.get("BALL_HIT_HALF")) if ball.get("BALL_HIT_HALF") != null else 12.0
	var state := "free"
	if active:
		state = "flight"
	elif owner != null and is_instance_valid(owner):
		state = "held"
	var remaining: float = 0.0
	if active:
		remaining = maxf(0.0, float(ball.get("max_flight_distance")) - float(ball.get("flight_distance")))
	return {
		"state": state,
		"pos": pos,
		"vel": dir.normalized() * speed if speed > 0.001 and dir.length_squared() > 0.0001 else Vector2.ZERO,
		"speed": speed,
		"direction": dir.normalized() if dir.length_squared() > 0.0001 else Vector2.ZERO,
		"z": z,
		"half_height": z_half,
		"height_range": Vector2(z - z_half, z + z_half),
		"remaining": remaining,
		"trajectory": str(ball.get("trajectory_type")) if ball.get("trajectory_type") != null else "straight",
		"flight_seq": int(ball.get("flight_seq")) if ball.get("flight_seq") != null else 0,
		"wall_bounce": bool(ball.get("use_wall_bounce")) if ball.get("use_wall_bounce") != null else false,
		"manual": bool(ball.get("_manual_active")) if ball.get("_manual_active") != null else false,
		"owner_slot": "",
		"attacker_slot": "",
	}


## 返回 {supported: bool, reason: String, samples: Array[{t: float, pos: Vector2}], horizon_s: float, remaining_s: float}。
static func predict_flight(ball: Variant, horizon_ticks: int) -> Dictionary:
	var snap := snapshot_ball(ball)
	if str(snap.get("state", "")) != "flight":
		return {"supported": false, "reason": "not_in_flight", "samples": [], "horizon_s": 0.0, "remaining_s": 0.0}
	if str(snap.get("trajectory", "straight")) != "straight" or bool(snap.get("manual", false)):
		return {"supported": false, "reason": "trajectory_%s" % str(snap.get("trajectory", "")), "samples": [], "horizon_s": 0.0, "remaining_s": 0.0}
	if (snap["vel"] as Vector2).length() < 1.0:
		return {"supported": true, "reason": "", "samples": [{"t": 0.0, "pos": snap["pos"]}], "horizon_s": 0.0, "remaining_s": 0.0}
	var horizon: float = float(maxi(horizon_ticks, 0)) / 60.0
	var pos: Vector2 = snap["pos"]
	var vel: Vector2 = snap["vel"]
	var remaining: float = float(snap["remaining"])
	var samples: Array = [{"t": 0.0, "pos": pos}]
	var t := 0.0
	var bounce: bool = bool(snap["wall_bounce"])
	var steps: int = int(ceil(horizon / DT))
	for i in range(steps):
		var step: float = minf(DT, maxf(0.0, remaining))
		if step <= 0.0:
			break
		pos += vel * DT
		if bounce:
			if pos.x < WALL_X_MIN:
				pos.x = WALL_X_MIN
				vel.x = absf(vel.x)
			elif pos.x > WALL_X_MAX:
				pos.x = WALL_X_MAX
				vel.x = -absf(vel.x)
			if pos.y < WALL_Y_MIN:
				pos.y = WALL_Y_MIN
				vel.y = absf(vel.y)
			elif pos.y > WALL_Y_MAX:
				pos.y = WALL_Y_MAX
				vel.y = -absf(vel.y)
		remaining -= (vel.length() * DT)
		t += DT
		samples.append({"t": t, "pos": pos})
		if remaining <= 0.001:
			break
	return {
		"supported": true,
		"reason": "",
		"samples": samples,
		"horizon_s": t,
		"remaining_s": maxf(remaining, 0.0)
	}


static func sample_at(samples: Array, t: float) -> Vector2:
	if samples.is_empty():
		return Vector2.ZERO
	if t <= 0.0:
		return samples[0]["pos"]
	for i in range(1, samples.size()):
		if float(samples[i]["t"]) >= t:
			var a: Dictionary = samples[i - 1]
			var b: Dictionary = samples[i]
			var dt: float = maxf(float(b["t"]) - float(a["t"]), 0.000001)
			var u: float = clampf((t - float(a["t"])) / dt, 0.0, 1.0)
			return (a["pos"] as Vector2).lerp(b["pos"] as Vector2, u)
	return samples[samples.size() - 1]["pos"]


static func moving_point(pos: Vector2, vel: Vector2, dt: float, bounds_team: String, penalized: bool) -> Vector2:
	var dest := pos + vel * maxf(dt, 0.0)
	return SpiritAIFieldModel.clamp_legal(dest, bounds_team, penalized, 4.0)
