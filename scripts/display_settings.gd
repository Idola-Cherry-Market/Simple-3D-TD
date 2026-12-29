extends RefCounted
## 运行时画面设置应用（目前为 3D MSAA 抗锯齿）。
## 工程使用 GL Compatibility 渲染器：仅支持 3D MSAA，不支持 2D MSAA / FXAA / TAA / SMAA。

const SaveManager := preload("res://scripts/save_manager.gd")

const ANTIALIASING_MSAA := Viewport.MSAA_4X


static func apply(viewport: Viewport, data: Dictionary) -> void:
	## 按存档中的设置应用画面选项；各场景需在 _ready() 中调用。
	var settings: Dictionary = data.get("settings", {})
	var enabled := bool(settings.get("antialiasing", SaveManager.DEFAULT_SETTINGS["antialiasing"]))
	apply_enabled(viewport, enabled)


static func apply_enabled(viewport: Viewport, enabled: bool) -> void:
	if viewport == null:
		return
	viewport.msaa_3d = ANTIALIASING_MSAA if enabled else Viewport.MSAA_DISABLED
