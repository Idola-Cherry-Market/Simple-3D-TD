extends Node
## 全局输入修正：从 ui_accept 中移除空格，使空格不再触发获得焦点的按钮。
## Enter / 小键盘 Enter 仍保留确认功能；空格仍由玩家视角用于升高。

func _ready() -> void:
	for ev in InputMap.action_get_events("ui_accept"):
		if ev is InputEventKey and (ev.keycode == KEY_SPACE or ev.physical_keycode == KEY_SPACE):
			InputMap.action_erase_event("ui_accept", ev)
