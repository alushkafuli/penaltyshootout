extends Node2D

enum Phase {
	MODE_SELECT,
	AIM_SHOT,
	RESOLVING,
	GAME_OVER
}

const BALL_START_POS := Vector2(645.0, 665.0)
const BALL_SCALE := Vector2(0.08, 0.08)
const KEEPER_START_POS := Vector2(640.0, 440.0)
const GOAL_LINE_Y := 440.0
const GOAL_TARGETS: Array[Vector2] = [
	Vector2(520.0, GOAL_LINE_Y), # Left
	Vector2(640.0, GOAL_LINE_Y), # Center
	Vector2(760.0, GOAL_LINE_Y)  # Right
]
const MAX_ROUNDS := 5

const PLAYER1_TEXTURE: Texture2D = preload("res://player1.png")
const PLAYER2_TEXTURE: Texture2D = preload("res://player2.png")

@onready var goalarea: Area2D = $goalarea
@onready var goalkeeper: Node2D = $goalkeeper
@onready var ball: Node2D = $ball
@onready var player1: Node2D = $player1

@onready var score_label: Label = $Ui/score
@onready var status_label: Label = $Ui/Status
@onready var mode_select: Control = $Ui/Modeselect
@onready var button_1: BaseButton = $Ui/Modeselect/Button1
@onready var button_2: BaseButton = $Ui/Modeselect/Button2
@onready var restart_button: BaseButton = $Ui/RestartButton

@onready var music_player: AudioStreamPlayer = $MusicPlayer
@onready var crowd_player: AudioStreamPlayer = $CrowdPlayer
@onready var goal_player: AudioStreamPlayer = $GoalPlayer
@onready var kick_player: AudioStreamPlayer = $KickPlayer
@onready var save_player: AudioStreamPlayer = $SavePlayer
@onready var win_player: AudioStreamPlayer = $WinPlayer

var phase: Phase = Phase.MODE_SELECT
var is_two_player := false
var current_round := 1
var current_shooter := 1 # 1 = P1, 2 = P2 (or CPU in 1P)
var p1_score := 0
var p2_score := 0
var shot_resolved := false
var shot_scored := false
var active_tween: Tween

func _ready() -> void:
	ball.scale = BALL_SCALE
	ball.position = BALL_START_POS
	goalkeeper.position = KEEPER_START_POS
	_update_shooter_sprite()
	_setup_ui_layout()
	_setup_audio()

	button_1.pressed.connect(_on_mode_selected.bind(false))
	button_2.pressed.connect(_on_mode_selected.bind(true))
	restart_button.pressed.connect(_on_restart_pressed)

	if not goalarea.area_entered.is_connected(_on_goalarea_entered):
		goalarea.area_entered.connect(_on_goalarea_entered)
	if not goalarea.body_entered.is_connected(_on_goalarea_entered):
		goalarea.body_entered.connect(_on_goalarea_entered)

	_show_mode_select()

func _setup_audio() -> void:
	if music_player:
		music_player.volume_db = -14.0
	if crowd_player:
		crowd_player.volume_db = -10.0
	if goal_player:
		goal_player.volume_db = 0.0
	if kick_player:
		kick_player.volume_db = -2.0
	if save_player:
		save_player.volume_db = -2.0
	if win_player:
		win_player.volume_db = 0.0

func _play_menu_music() -> void:
	if crowd_player and crowd_player.playing:
		crowd_player.stop()
	if music_player and music_player.stream and not music_player.playing:
		music_player.play()

func _start_match_crowd() -> void:
	if music_player and music_player.playing:
		music_player.stop()
	if crowd_player and crowd_player.stream and not crowd_player.playing:
		crowd_player.play()

func _play_one_shot(player: AudioStreamPlayer) -> void:
	if player and player.stream:
		player.stop()
		player.play()

func _play_goal_sound() -> void:
	_play_one_shot(goal_player)

func _play_kick_sound() -> void:
	_play_one_shot(kick_player)

func _play_save_sound() -> void:
	_play_one_shot(save_player)

func _play_win_sound() -> void:
	_play_one_shot(win_player)

func _show_mode_select() -> void:
	phase = Phase.MODE_SELECT
	current_shooter = 1
	_update_shooter_sprite()
	mode_select.visible = true
	restart_button.visible = false
	status_label.text = "Pick 1P or 2P to start"
	_update_score_label()
	_play_menu_music()

func _on_mode_selected(two_player: bool) -> void:
	is_two_player = two_player
	current_round = 1
	current_shooter = 1
	p1_score = 0
	p2_score = 0
	mode_select.visible = false
	restart_button.visible = false
	_start_match_crowd()
	_start_turn()

func _start_turn() -> void:
	_reset_positions()
	_update_shooter_sprite()
	phase = Phase.AIM_SHOT
	_update_score_label()

	if current_shooter == 1:
		status_label.text = "Round %d/%d — P1: Press 1, 2, or 3 (L/C/R)" % [current_round, MAX_ROUNDS]
	elif is_two_player:
		status_label.text = "Round %d/%d — P2: Press 1, 2, or 3 (L/C/R)" % [current_round, MAX_ROUNDS]
	else:
		status_label.text = "Round %d/%d — CPU shooting..." % [current_round, MAX_ROUNDS]
		await get_tree().create_timer(0.6).timeout
		if phase == Phase.AIM_SHOT:
			_take_shot(randi_range(0, 2))

func _unhandled_input(event: InputEvent) -> void:
	if phase != Phase.AIM_SHOT:
		return
	if current_shooter == 2 and not is_two_player:
		return
	if not (event is InputEventKey and event.pressed and not event.echo):
		return

	match event.keycode:
		KEY_1, KEY_LEFT:
			_take_shot(0)
		KEY_2, KEY_UP, KEY_SPACE:
			_take_shot(1)
		KEY_3, KEY_RIGHT:
			_take_shot(2)

func _take_shot(target_index: int) -> void:
	phase = Phase.RESOLVING
	shot_resolved = false
	shot_scored = false
	_play_kick_sound()

	var shot_target: Vector2 = GOAL_TARGETS[clampi(target_index, 0, GOAL_TARGETS.size() - 1)]
	var keeper_index := randi_range(0, GOAL_TARGETS.size() - 1)
	var keeper_target := Vector2(GOAL_TARGETS[keeper_index].x, KEEPER_START_POS.y)

	if active_tween and active_tween.is_valid():
		active_tween.kill()

	active_tween = create_tween()
	active_tween.set_parallel(true)
	active_tween.tween_property(ball, "position", shot_target, 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	active_tween.tween_property(ball, "scale", BALL_SCALE * 0.65, 0.45)
	active_tween.tween_property(goalkeeper, "position", keeper_target, 0.40).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

	await active_tween.finished

	if not shot_resolved:
		shot_scored = (target_index != keeper_index)
		shot_resolved = true

	_finish_shot()

func _on_goalarea_entered(_node: Node) -> void:
	if phase == Phase.RESOLVING and not shot_resolved:
		shot_scored = true
		shot_resolved = true

func _finish_shot() -> void:
	if shot_scored:
		if current_shooter == 1:
			p1_score += 1
		else:
			p2_score += 1
		status_label.text = "GOAL!"
		_play_goal_sound()
	else:
		status_label.text = "SAVED!"
		_play_save_sound()

	_update_score_label()
	await get_tree().create_timer(1.0).timeout

	if current_shooter == 1:
		current_shooter = 2
		_start_turn()
	else:
		if current_round >= MAX_ROUNDS and p1_score != p2_score:
			_end_game()
		else:
			current_round += 1
			current_shooter = 1
			_start_turn()

func _end_game() -> void:
	phase = Phase.GAME_OVER
	restart_button.visible = true
	if crowd_player and crowd_player.playing:
		crowd_player.stop()
	_play_win_sound()

	if p1_score > p2_score:
		status_label.text = "Player 1 wins (%d - %d)!" % [p1_score, p2_score]
	else:
		var p2_name := "Player 2" if is_two_player else "CPU"
		status_label.text = "%s wins (%d - %d)!" % [p2_name, p2_score, p1_score]

func _on_restart_pressed() -> void:
	_reset_positions()
	_show_mode_select()

func _reset_positions() -> void:
	if active_tween and active_tween.is_valid():
		active_tween.kill()
	ball.scale = BALL_SCALE
	ball.position = BALL_START_POS
	goalkeeper.position = KEEPER_START_POS

func _update_shooter_sprite() -> void:
	if player1 is Sprite2D:
		(player1 as Sprite2D).texture = PLAYER2_TEXTURE if current_shooter == 2 else PLAYER1_TEXTURE

func _update_score_label() -> void:
	var p2_name := "P2" if is_two_player else "CPU"
	score_label.text = "P1: %d  |  %s: %d" % [p1_score, p2_name, p2_score]

func _setup_ui_layout() -> void:
	# Score top-left
	score_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	score_label.position = Vector2(28.0, 18.0)
	score_label.size = Vector2(260.0, 48.0)
	_style_label(score_label, 28, HORIZONTAL_ALIGNMENT_LEFT)

	# Status top-center (center x = 640 in 1280x720)
	status_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	status_label.offset_left = 300.0
	status_label.offset_right = -300.0
	status_label.offset_top = 18.0
	status_label.offset_bottom = 66.0
	_style_label(status_label, 28, HORIZONTAL_ALIGNMENT_CENTER)

	# ModeSelect directly under Status
	var btn_width := 165.0
	var btn_gap := 24.0
	var total_width := btn_width * 2.0 + btn_gap
	var start_x := 640.0 - total_width * 0.5

	if mode_select is BoxContainer:
		(mode_select as BoxContainer).alignment = BoxContainer.ALIGNMENT_CENTER
		(mode_select as BoxContainer).add_theme_constant_override("separation", int(btn_gap))

	mode_select.set_anchors_preset(Control.PRESET_TOP_LEFT)
	mode_select.offset_left = start_x
	mode_select.offset_top = 74.0
	mode_select.offset_right = start_x + total_width
	mode_select.offset_bottom = 132.0

	button_1.text = "1P"
	button_1.custom_minimum_size = Vector2(btn_width, 56.0)
	_style_button(button_1, 24)

	button_2.text = "2P"
	button_2.custom_minimum_size = Vector2(btn_width, 56.0)
	_style_button(button_2, 24)

	if not (mode_select is Container):
		button_1.position = Vector2(0.0, 0.0)
		button_1.size = Vector2(btn_width, 56.0)
		button_2.position = Vector2(btn_width + btn_gap, 0.0)
		button_2.size = Vector2(btn_width, 56.0)

	# Restart bottom-center
	restart_button.text = "Restart"
	restart_button.set_anchors_preset(Control.PRESET_TOP_LEFT)
	restart_button.offset_left = 530.0
	restart_button.offset_top = 645.0
	restart_button.offset_right = 750.0
	restart_button.offset_bottom = 701.0
	restart_button.custom_minimum_size = Vector2(220.0, 56.0)
	_style_button(restart_button, 24)

func _style_label(lbl: Label, font_size: int, align: HorizontalAlignment) -> void:
	lbl.horizontal_alignment = align
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", font_size)
	lbl.add_theme_color_override("font_color", Color.WHITE)
	lbl.add_theme_color_override("font_outline_color", Color(0.05, 0.08, 0.14, 1.0))
	lbl.add_theme_constant_override("outline_size", 6)

func _style_button(btn: BaseButton, font_size: int) -> void:
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.10, 0.14, 0.22, 0.92)
	normal.border_color = Color.WHITE
	normal.set_border_width_all(2)
	normal.set_corner_radius_all(8)

	var hover := normal.duplicate()
	hover.bg_color = Color(0.18, 0.45, 0.85, 0.95)

	var pressed := normal.duplicate()
	pressed.bg_color = Color(0.12, 0.30, 0.60, 1.0)

	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", pressed)
	btn.add_theme_color_override("font_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_color", Color.WHITE)
	btn.add_theme_font_size_override("font_size", font_size)
