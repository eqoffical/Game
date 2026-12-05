class_name Keys
extends RefCounted

# Bitmask, so a door can require a combination ("red AND blue") with one compare.
# Values must match the choices in trenchbroom/fgd/func_door.tres and item_key.tres.
enum Card {
	NONE = 0,
	RED = 1,
	BLUE = 2,
	YELLOW = 4,
}

const ALL: Array[int] = [Card.RED, Card.BLUE, Card.YELLOW]	# listing order

const NAMES := {
	Card.RED: "red",
	Card.BLUE: "blue",
	Card.YELLOW: "yellow",
}

const SPRITES := {
	Card.RED: preload("res://assets/freedoom-0.13.0/graphics/RKEYA0.png"),
	Card.BLUE: preload("res://assets/freedoom-0.13.0/graphics/BKEYA0.png"),
	Card.YELLOW: preload("res://assets/freedoom-0.13.0/graphics/YKEYA0.png"),
}


static func has_all(held: int, required: int) -> bool:
	return held & required == required


static func missing(held: int, required: int) -> int:
	return required & ~held


# "red key" / "red and blue keys"
static func describe(mask: int) -> String:
	var names: Array[String] = []
	for card in ALL:
		if mask & card != 0:
			names.append(NAMES[card])
	if names.is_empty():
		return ""
	if names.size() == 1:
		return names[0] + " key"
	return " and ".join(names) + " keys"


# "A red key is required" / "Red and blue keys are required"
static func required_message(mask: int) -> String:
	var what := describe(mask)
	if what.ends_with("keys"):
		return what.left(1).to_upper() + what.substr(1) + " are required"
	return "A %s is required" % what
