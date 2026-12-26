## battle3d 常量表 —— 唯一资产映射与定死规格处
## ⚠ 3D 场景单位制铁律（2026-09-10 确立，详见 battle-ball skill）：
##   3D 世界单位 = GD 2D 像素，1:1 零换算，坐标只做 (x,y)→(x,0,y)
##   禁止引入 ×0.01/×0.02 米制换算因子；读 Unity 数值时 ×50（角度不变）
class_name Battle3DConst
extends Object

## ==================== 球员规格（定死，禁止改动） ====================
const PROXY_SCALE: float = 70.0          ## ModelSlot 唯一缩放控制点
const PROXY_FBX_SCALE: float = 1.0       ## FBX 强制 1.0（缩放铁律）
const PROXY_MODEL_HEIGHT: float = 49.86  ## 球员模型实际高度（实测）

## ==================== 球规格（player_3d_test 一体化平台口径） ====================
## battleball.glb 原生直径实测 1.1927（2026-09-15 步骤④ headless 实测）
## 30→11.75：原 35.8px/身高45% 巨球 → 14px/身高18%（Blender 杯型手验收比例，主人拍板"球太大"）
const BALL_SCALE: float = 11.75
const BALL_CARRIED_Y: float = 55.0       ## 持球高度（手部）
const BALL_FLIGHT_Y: float = 30.0        ## 飞行高度（腰部）
const BALL_SPIN_SPEED: float = 12.0      ## 飞行自旋 rad/s

## ==================== 相机规格（player_3d_test 大相机口径） ====================
const CAM_TOP_Y: float = 1000.0
const CAM_TOP_ORTHO_SIZE: float = 870.0
const CAM_ANGLED_DIST: float = 1200.0
const CAM_FOV: float = 62.0
## UNITY 观感模式：Unity TestBattle 相机 (0,16,-10) 俯角58° ×50
const CAM_UNITY_POS := Vector3(0.0, 800.0, 500.0)  ## +Z 侧看 -Z：屏幕方向与 2D 操作一致（-Z 侧会上下镜像，2026-09-10 修）
const CAM_UNITY_PITCH_DEG: float = 58.0

## ==================== 球场规格 ====================
const FIELD_GLB_PATH := "res://scenes/blender/battle_field_3d_yup.glb"
## 恒源星火场接入开关（2026-12-24 建；默认 false = 沿用现有正式 3D 场地）：
## 主人验收后改 true，正式桥即加载 arena_venue.tscn 作为赛场视觉层（2D 规则权威不变）。
const USE_VENUE_ARENA := false
## 根偏移（battle_field_3d_test.tscn 根节点实测值，白线对齐用）
const FIELD_ROOT_OFFSET := Vector3(-1.8370361, 1.042633, 0.35451508)
## 白线判定权威值（= scripts/battle/field_zone.gd，仅作 3D 侧画框/双轨参考）
const FIELD_INNER := Rect2(-380.0, -260.0, 760.0, 520.0)
const FIELD_WALKABLE := Rect2(-510.0, -325.0, 1020.0, 650.0)
const FIELD_CENTER_CIRCLE_R: float = 60.0

## ==================== 球员资产映射（唯一映射处） ====================
## 每球员：mesh = 专属 idle 姿势 FBX（带骨骼）；动画 = 共享 Mixamo 动作库
## player6~8 无专属动作 FBX → mesh 兜底用共享 avatars/Idle.fbx（已知限制）
const ASSET_BASE := "res://assets/game_models/"
const SHARED_AVATARS := "res://assets/characters/avatars/"

## E10 角色id→模型编号映射（2026-09-12 主人标注的建模事实）
## 建模编号体系：player1=猪猪侠 player2=菲菲 player3=小呆呆 player4=波比
##              player5=超人强 player6=迷糊老师（player7/8 待主人标注，暂按数字）
## characters.json 的 id 顺序与建模编号不同，必须经本表转换，禁止按数字直配！
const CHAR_TO_MODEL: Dictionary = {
	"char_001": 1,  # 猪猪侠
	"char_002": 5,  # 超人强（建模 player5）
	"char_003": 2,  # 菲菲（建模 player2）
	"char_004": 3,  # 小呆呆（建模 player3）
	"char_005": 4,  # 波比（建模 player4）
	"char_006": 6,  # 迷糊老师
	"char_007": 7,  # 卜三（待标注，暂按数字）
	"char_008": 8,  # （待标注，暂按数字）
}

func _model_num(char_id: String) -> int:
	return int(CHAR_TO_MODEL.get(char_id, char_id.to_int())) if CHAR_TO_MODEL.has(char_id) else int(char_id.replace("char_", ""))


const MODEL_MAP: Dictionary = {
	"char_001": {
		# "model_glb(FBX动作,隔离期停用)": ASSET_BASE + "player1动作/...fbx",
		"model_glb": ASSET_BASE + "player1_base.glb",  # E11 隔离：专属GLB静态
		"pbr_prefix": ASSET_BASE + "player1_base_texture_pbr_20250901",
	},
	"char_002": {
		# "model_glb(FBX动作,隔离期停用)": ASSET_BASE + "player5动作/...fbx",
		"model_glb": ASSET_BASE + "player5_base.glb",  # E11 隔离：专属GLB静态
		"pbr_prefix": ASSET_BASE + "player5_base_texture_pbr_20250901",
	},
	"char_003": {
		# 已验收版本（回退恢复）：base_cup 球贴手实证完美
		"model_glb": ASSET_BASE + "player2_base_cup.glb",
		"pbr_prefix": ASSET_BASE + "player2_base_texture_pbr_20250901",
		# low_gu_v2 实验配置（未验收，禁止启用——待 Blender 目检+独立场景验证通过后由主人拍板）
		# "mesh_fbx": ASSET_BASE + "player2_low_gu_v2.fbx",       # 战术D：FBX直载（未验证）
		# "model_glb": ASSET_BASE + "player2_low_gu_v2_cup.glb",  # 战术C：GLB（Godot端章鱼）
	},
	"char_004": {
		# "model_glb(FBX动作,隔离期停用)": ASSET_BASE + "player3动作/...fbx",
		"model_glb": ASSET_BASE + "player3_base.glb",  # E11 隔离：专属GLB静态
		"pbr_prefix": ASSET_BASE + "player3_base_texture_pbr_20250901",
	},
	"char_005": {
		# "model_glb(FBX动作,隔离期停用)": ASSET_BASE + "player4动作/...fbx",
		"model_glb": ASSET_BASE + "player4_base.glb",  # E11 隔离：专属GLB静态
		"pbr_prefix": ASSET_BASE + "player4_base_texture_pbr_20250901",
	},
	"char_006": {
		"model_glb": ASSET_BASE + "player6_base.glb",
		"pbr_prefix": ASSET_BASE + "player6_base_texture_pbr_20250901",
	},
	"char_007": {
		"model_glb": ASSET_BASE + "player7_base.glb",
		"pbr_prefix": ASSET_BASE + "player7_base_texture_pbr_20250901",
	},
	"char_008": {
		"model_glb": ASSET_BASE + "player8_base.glb",
		"pbr_prefix": ASSET_BASE + "player8_base_texture_pbr_20250901",
	},
}

## 共享动画（Mixamo 同骨架，跨球员合并到各自 AnimationPlayer）
const SHARED_ANIMS: Dictionary = {
	"run": SHARED_AVATARS + "Jog_Forward.fbx",
	"throw": SHARED_AVATARS + "Goalie_Throw.fbx",
	"catch": SHARED_AVATARS + "Goalkeeper_Catch.fbx",
}

## 手部挂点偏移（HandProxy 局部位置，球代理持球时贴此点）
## 缺省兜底 = 历史占位值；逐角色实测校准（步骤④）
## player2 校准终值：几何杯心(-31.8,39.3,2.1)在斜视角下屏幕轨迹脱离手臂线（透视漂移）
## → 改挂手臂轴线(-20,36,0)：朝向 0°/60° 双投影验算球均落在肩→指尖屏幕线内（偏差<1.5px）
const HAND_PROXY_DEFAULT := Vector3(8.0, 30.0, 0.0)
const HAND_PROXY_OFFSET: Dictionary = {
	"char_003": Vector3(-20.0, 36.0, 0.0),  # 菲菲 右臂轴线托球位（屏幕轨迹稳定解）
}

## 球模型
const BALL_GLB_PATH := "res://assets/game_models/battleball.glb"

## ==================== 坐标映射（唯一入口） ====================
## 2D 游戏坐标 → 3D 世界坐标，1:1 零换算（铁律）
static func game2d_to_3d(pos2d: Vector2) -> Vector3:
	return Vector3(pos2d.x, 0.0, pos2d.y)

## 2D 朝向 → 3D 绕 Y 旋转角（弧度）
## 2026-09-11 实测校准（-X 侧贴脸截图见正脸铁证）：模型本征面向 +Z，
## 公式 = atan2(facing.x, facing.y)，**不加 PI**（2026-09-10 的 +PI 是误诊——
## 当时看到的"反向"全是 UNITY 相机 -Z 机位镜像造成的视觉假象，相机已移 +Z 侧修复）
static func facing_to_rotation_y(facing: Vector2) -> float:
	if facing.length_squared() < 0.0001:
		return 0.0
	return atan2(facing.x, facing.y)
