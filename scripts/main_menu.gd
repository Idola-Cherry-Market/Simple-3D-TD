extends Control

const SaveManager := preload("res://scripts/save_manager.gd")
const DisplaySettings := preload("res://scripts/display_settings.gd")

const LEVEL_SELECT_SCENE := "res://scenes/level_select.tscn"
const CODEX_SCENE := "res://scenes/codex.tscn"
const SETTINGS_SCENE := "res://scenes/settings.tscn"
const EDITOR_SCENE := "res://scenes/level_editor.tscn"

@onready var start_button: Button = $Center/Menu/StartButton
@onready var codex_button: Button = $Center/Menu/CodexButton
@onready var settings_button: Button = $Center/Menu/SettingsButton
@onready var quit_button: Button = $Center/Menu/QuitButton
@onready var editor_button: Button = $EditorButton


func _ready() -> void:
	DisplaySettings.apply(get_viewport(), SaveManager.load_data())
	start_button.pressed.connect(_on_start_pressed)
	codex_button.pressed.connect(_on_codex_pressed)
	settings_button.pressed.connect(_on_settings_pressed)
	quit_button.pressed.connect(_on_quit_pressed)
	editor_button.pressed.connect(_on_editor_pressed)
	var last_id := SaveManager.latest_game_state()
	if last_id != "" and SaveManager.has_game_state(last_id):
		var cont := Button.new()
		cont.text = "继续游戏"
		cont.custom_minimum_size = Vector2(320, 56)
		cont.add_theme_font_size_override("font_size", 24)
		cont.pressed.connect(_on_continue_pressed)
		var menu := $Center/Menu
		menu.add_child(cont)
		menu.move_child(cont, 3)
	start_button.grab_focus()


func _on_continue_pressed() -> void:
	var level_id := SaveManager.latest_game_state()
	if level_id == "" or not SaveManager.has_game_state(level_id):
		return
	SaveManager.request_load(level_id)
	get_tree().change_scene_to_file("res://scenes/level_%s.tscn" % level_id.replace(".", "_"))


func _on_start_pressed() -> void:
	get_tree().change_scene_to_file(LEVEL_SELECT_SCENE)


func _on_codex_pressed() -> void:
	get_tree().change_scene_to_file(CODEX_SCENE)


func _on_settings_pressed() -> void:
	get_tree().change_scene_to_file(SETTINGS_SCENE)


func _on_editor_pressed() -> void:
	get_tree().change_scene_to_file(EDITOR_SCENE)


func _on_quit_pressed() -> void:
	get_tree().quit()
