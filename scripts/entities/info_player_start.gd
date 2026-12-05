class_name InfoPlayerStart
extends Marker3D
## Where the player spawns. Defined in trenchbroom/fgd/info_player_start.tres;
## player.gd moves itself here on _ready.

func _enter_tree() -> void:
	add_to_group("player_start")
