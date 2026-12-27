extends RefCounted
## Port: where the profile (scripts/meta/profile.gd) is kept between sessions.

## True when the last load found a profile it could not use. The menu tells the player that progress starts again
## and that the old file was kept.
var refused := false


## Always a complete, safe profile; the empty one when there is none.
func load_profile() -> Dictionary:
	push_error("ProfileStore.load_profile not implemented by %s" % get_script().resource_path)
	assert(false)
	return {}


func save_profile(_p: Dictionary) -> void:
	push_error("ProfileStore.save_profile not implemented by %s" % get_script().resource_path)
	assert(false)
